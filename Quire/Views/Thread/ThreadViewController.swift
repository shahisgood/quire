import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The collection view, with a wrapper around its layout pass: heights the rows reported are taken
/// just before it, the end of the thread is held just after it, and any offset callback UIKit fires
/// mid-pass is recognized as internal layout rather than an external scroll.
final class ThreadCollectionView: UICollectionView {
    var performLayout: (() -> Void) -> Void = { $0() }
    /// The reader scrolling it without a finger: a key (a hardware keyboard, Full Keyboard Access)
    /// or an accessibility scroll command (Voice Control, VoiceOver).
    var readerInput: () -> Void = {}

    override func layoutSubviews() {
        performLayout { super.layoutSubviews() }
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        readerInput()
        return super.accessibilityScroll(direction)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        readerInput()
        super.pressesBegan(presses, with: event)
    }
}

/// Says whether a finger is on the thread, and when the last one comes off, whatever it did
/// there (a drag, a selection handle, the scroll bar). It never recognizes, and never delays,
/// cancels or stands in the way of anything else.
final class LiftRecognizer: UIGestureRecognizer {
    var onLift: () -> Void = {}
    /// The first finger of a touch has just come down, there.
    var onDown: (CGPoint) -> Void = { _ in }
    /// A finger came down or moved: where it is now, in this recognizer's view's superview, which
    /// doesn't scroll.
    var onMove: (CGPoint) -> Void = { _ in }
    /// A finger is down on the thread (or on anything in it).
    private(set) var touching = false
    /// When the first finger of the current touch came down.
    private(set) var touchedAt: CFTimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        let first = !touching
        if first { touchedAt = CACurrentMediaTime() }
        touching = true
        guard let t = touches.first else { return }
        let point = t.location(in: view?.superview)
        if first { onDown(point) }
        onMove(point)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if let t = touches.first { onMove(t.location(in: view?.superview)) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lifted(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lifted(event) }

    private func lifted(_ event: UIEvent) {
        let left = (event.touches(for: self) ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
        guard left.isEmpty else { return }
        touching = false
        onLift()
        state = .failed
    }

    override func reset() {
        super.reset()
        touching = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

/// A message's cell. It clips to its frame, and measures its row when the row is first shown.
final class MessageCell: UICollectionViewCell {
    var id: String? = nil
    weak var controller: ThreadViewController? = nil

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        contentView.clipsToBounds = true
        insetsLayoutMarginsFromSafeArea = false
        contentView.insetsLayoutMarginsFromSafeArea = false
        backgroundConfiguration = .clear()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // A row that has told the thread its height at this width, for these words, isn't measured
        // again: its own report wins, and the work isn't repeated every pass.
        if let id, let controller, controller.knowsHeight(of: id, width: attributes.size.width) { return attributes }
        guard let out = attributes.copy() as? UICollectionViewLayoutAttributes else { return attributes }
        let fit = contentView.systemLayoutSizeFitting(
            CGSize(width: attributes.size.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        guard fit.height.isFinite, fit.height > 0, fit.height < 1_000_000 else { return attributes }
        let scale = max(traitCollection.displayScale, 1)
        out.size = CGSize(width: attributes.size.width, height: (fit.height * scale).rounded(.up) / scale)
        return out
    }
}

/// The whole thread: one collection view of SwiftUI messages. It decides where the view stands:
/// at the end while following, and still under the reader otherwise.
final class ThreadViewController: UIViewController, UICollectionViewDelegate {
    let thread: ThreadContext
    private var session: ChatSession { thread.session }
    private var heights: RowHeights { session.rowHeights }

    private let layout = ThreadLayout()
    private var cv: ThreadCollectionView!
    /// Sees every finger on the thread: only a reader stops the thread following the end.
    private var lift: LiftRecognizer!
    /// Until when a key or an accessibility scroll command counts as the reader moving the thread.
    private var readerInputUntil: CFTimeInterval = 0
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!

    private var ids: [String] = []
    private var loaded = false
    /// When the thread first loaded, so initial bar/composer inset settling never animates on open.
    private var loadedAt: CFTimeInterval = 0
    /// How far the collection view reaches above the screen, out of sight. Rows there stay built:
    /// when the keyboard moves the thread up (an animated change of offset, which UIKit lays out
    /// only for where it ends), the rows leaving at the top are still there to be drawn on the way.
    private let over: CGFloat = 600
    /// The collection view's insets: the bar above (with `over`), the message box and keyboard below.
    private var insets = UIEdgeInsets.zero
    /// The insets without `over` (top bar, bottom composer + keyboard/home indicator).
    private var given = UIEdgeInsets.zero
    private var haveInsets = false
    /// How far the keyboard currently overlaps the bottom of the thread view.
    private var keyboardOverlap: CGFloat = 0
    /// Last window bottom safe-area inset seen, so a change to it (none in portrait) is applied.
    private var lastHomeInset: CGFloat = -1
    /// Whether the initial keyboard overlap has been synced once attached to a window.
    private var syncedWindow = false
    /// The on-screen contentOffset.y captured at the start of the current run-loop turn so
    /// keyboard and composer updates arriving in the same frame merge into one continuous motion.
    private var frameStartY: CGFloat? = nil
    private var style: ThreadStyle? = nil
    private var reduceMotion = false

    /// Following the end: new text moves the view only while this is on.
    private(set) var isFollowing = true { didSet { if isFollowing != oldValue { updatePill() } } }
    /// The offset is being set here, not by a finger, a text selection or UIKit.
    private var applyingOffset = false
    /// Rows are being put back under the reader (a width, style or branch change).
    private var adjusting = false
    /// Re-entrant guard for internal UIKit layout, inset and frame passes: any `scrollViewDidScroll`
    /// UIKit fires during one is internal and must never turn off following.
    private var internalLayoutDepth = 0
    /// A width change is under way between `widthWillChange()` and `afterLayout()`.
    private var rotatingWidth = false
    /// An animated move to the end is under way: cleared when it ends, and over 0.6 s after it
    /// began whatever UIKit says, so a glide stopped without word never holds anything up for longer.
    private var gliding: Bool {
        get { CACurrentMediaTime() < glideUntil }
        set { glideUntil = newValue ? CACurrentMediaTime() + 0.6 : 0 }
    }
    private var glideUntil: CFTimeInterval = 0
    /// Where the glide under way is headed: only its own end ends it (one it replaced may say so too).
    private var glideTarget: CGFloat? = nil
    /// The last drag was let go at the end, past it, or close enough to land on it.
    private var releasedAtEnd = false
    /// Where the end was when it was let go.
    private var endAtRelease: CGFloat = 0
    /// A fling was caught by a finger at the end: following picks up when the finger lifts.
    private var caughtAtEnd = false
    private var movedDown = false
    private var lastY: CGFloat = 0
    private var lastWidth: CGFloat = 0
    private var widthAnchor: Anchor? = nil
    /// What you were reading before a width or style change, put back after every pass for a
    /// moment, so rows measured afterwards (the one you're reading among them) can't move it.
    private var held: (anchor: Anchor, until: CFTimeInterval)? = nil
    /// Heights the rows reported (SwiftUI's onGeometryChange) since the last pass.
    private var pending: [String: CGFloat] = [:]
    /// What the offset owes for reported rows taken so far in this flush.
    private var owedShift: CGFloat = 0
    private var shownAt: [String: CFTimeInterval] = [:]
    private var guesses: [String: (width: CGFloat, height: CGFloat)] = [:]
    private var keyboard: (until: CFTimeInterval, curve: UIView.AnimationOptions)? = nil
    /// What the pill should show; handed to SwiftUI after the current update, never during it.
    private var pillWanted = false
    /// The finger on the thread, in the thread view's own coordinates (which don't scroll), while
    /// one is down.
    private var finger: CGPoint? = nil
    /// Scrolls the thread while a finger adjusting a selection rests near its top or foot.
    private var selectionLink: CADisplayLink? = nil
    private var selectionTickAt: CFTimeInterval = 0
    private var selectionScrollBegan: CFTimeInterval = 0
    /// How the finger that's down holds the selection (see `Grip`).
    private var grip: Grip? = nil
    /// The thread was following its end when a passage was selected, which stopped it.
    private var followAfterSelection = false
    /// How near the top or the foot of what shows a finger adjusting a selection starts to scroll.
    private static let selectionEdgeZone: CGFloat = 56
    /// When the reader last moved the thread with a finger or a fling.
    private var lastScrolledAt: CFTimeInterval = 0

    init(thread: ThreadContext) {
        self.thread = thread
        super.init(nibName: nil, bundle: nil)
        thread.controller = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func withoutUnfollowing<T>(_ body: () -> T) -> T {
        internalLayoutDepth += 1
        defer { internalLayoutDepth -= 1 }
        return body()
    }

    override func loadView() {
        let root = UIView()
        root.backgroundColor = .clear
        root.clipsToBounds = true
        layout.controller = self
        let cv = ThreadCollectionView(frame: root.bounds, collectionViewLayout: layout)
        self.cv = cv
        cv.backgroundColor = .clear
        cv.contentInsetAdjustmentBehavior = .never
        cv.automaticallyAdjustsScrollIndicatorInsets = false
        cv.insetsLayoutMarginsFromSafeArea = false
        cv.keyboardDismissMode = .interactive
        // The chat keeps the soft fade iOS draws under the bar, whatever the bar holds: a hard band
        // with a line under it sat across the top of the chat like a block (2.0.5).
        cv.topEdgeEffect.style = .soft
        // Sizes are taken here by hand: UIKit never resizes a row by itself, animated or not.
        cv.selfSizingInvalidation = .disabled
        cv.allowsSelection = false
        cv.alwaysBounceVertical = true
        cv.delegate = self
        cv.readerInput = { [weak self] in self?.readerInputUntil = CACurrentMediaTime() + 1 }
        cv.performLayout = { [weak self] superLayout in
            guard let self else { superLayout(); return }
            self.withoutUnfollowing {
                self.beforeLayout()
                superLayout()
                self.afterLayout()
            }
        }

        let rows = UICollectionView.CellRegistration<MessageCell, String> { [weak self] cell, _, id in
            guard let self else { return }
            cell.id = id
            cell.controller = self
            let thread = self.thread
            cell.contentConfiguration = UIHostingConfiguration {
                MessageCellRoot(id: id, thread: thread) { [weak self] id, size in self?.reported(id, size) }
            }
            .margins(.all, 0)
            .minSize(width: 0, height: 0)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: cv) { cv, indexPath, id in
            cv.dequeueConfiguredReusableCell(using: rows, for: indexPath, item: id)
        }

        // A swipe down or a tap on the thread puts the keyboard away. SwiftUI's gestures don't
        // reach into a UIKit view, so the same recognizers are put on it directly.
        let swipe = KeyboardSwipe.makeRecognizer()
        swipe.addTarget(self, action: #selector(keyboardSwipe(_:)))
        cv.addGestureRecognizer(swipe)
        let tap = KeyboardTap.makeRecognizer()
        tap.addTarget(self, action: #selector(keyboardTap(_:)))
        cv.addGestureRecognizer(tap)
        let lift = LiftRecognizer()
        self.lift = lift
        lift.cancelsTouchesInView = false
        lift.delaysTouchesBegan = false
        lift.delaysTouchesEnded = false
        lift.onLift = { [weak self] in self?.lifted() }
        lift.onDown = { [weak self] point in self?.fingerDown(at: point) }
        lift.onMove = { [weak self] point in self?.fingerMoved(to: point) }
        cv.addGestureRecognizer(lift)

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
        root.addSubview(cv)
        view = root
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard loaded else { return }
        let before = keyboardOverlap
        syncInitialKeyboardOverlap()
        if abs(keyboardOverlap - before) >= 0.5 {
            applyCurrentInsets(source: .immediate)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // As wide and as low as the screen, and `over` taller, above it.
        let frame = CGRect(x: 0, y: -over, width: view.bounds.width, height: view.bounds.height + over)
        if cv.frame != frame {
            withoutUnfollowing { cv.frame = frame }
        }
        let home = view.window?.safeAreaInsets.bottom ?? HomeIndicator.inset
        let homeChanged = lastHomeInset >= 0 && home != lastHomeInset
        lastHomeInset = home
        if view.window != nil, !syncedWindow {
            syncedWindow = true
            syncInitialKeyboardOverlap()
            if loaded { applyCurrentInsets(source: .immediate) }
        } else if loaded, homeChanged {
            applyCurrentInsets(source: .immediate)
        }
        if !loaded { loadIfReady() }
    }

    /// The height of the collection view on screen.
    private var screenHeight: CGFloat { max(0, cv.bounds.height - over) }

    // MARK: From SwiftUI (ChatThread.updateUIViewController)

    func update(style newStyle: ThreadStyle, reduceMotion: Bool) {
        loadViewIfNeeded()
        self.reduceMotion = reduceMotion
        if newStyle != style {
            let first = style == nil
            style = newStyle
            guesses.removeAll()
            layout.edge = max(0, Space.l - thread.density / 2)
            if heights.style != newStyle {
                heights.entries.removeAll()
                heights.style = newStyle
            }
            if !first, loaded { relayout(keeping: isFollowing ? nil : anchor()) }
        }
        if loaded { applyPath(animated: !reduceMotion) } else { loadIfReady() }
    }

    /// A search hit picked while this chat is open.
    func showHit(_ id: String) {
        guard loaded else { return }   // not open yet: loadIfReady takes it from session.highlightId
        session.highlightId = nil
        session.reveal(id)
        applyPath(animated: false)
        if layout.index(of: id) != nil { center(on: id) }
    }

    /// The "Latest" pill, and a turn begun. The last screens are laid out and measured first, out
    /// of sight (nothing is drawn in between), so the end is known exactly; then the view glides
    /// there from no more than a screen and a half away, however far up it was.
    func jumpToEnd(animated: Bool) {
        isFollowing = true
        held = nil
        guard loaded else { return }
        let h = screenHeight
        let start = cv.contentOffset.y
        gliding = true   // keeps the end from being held mid-measure
        UIView.performWithoutAnimation {
            for back in [2 * h, h, 0] where bottomOffset - back > start + 0.5 {
                setOffset(max(-insets.top, bottomOffset - back))
                cv.layoutIfNeeded()
            }
            if animated {
                setOffset(min(bottomOffset, max(start, bottomOffset - 1.5 * h)))
                cv.layoutIfNeeded()
            }
        }
        gliding = false
        guard animated else {
            settleAtEnd()
            return
        }
        let target = bottomOffset
        guard abs(target - cv.contentOffset.y) > 0.5 else {
            keepPinned()
            return
        }
        glide(to: target)
    }

    /// UIKit's own animated scroll, which lays rows out every frame (it can go further than the
    /// band above the screen). The end isn't held while it runs.
    private func glide(to y: CGFloat) {
        gliding = true
        glideTarget = y
        setOffset(y, animated: true)
    }

    /// Following, and short of the end by what came while the view was moving: the rest is covered
    /// in a short animation of the offset, never one step. The end keeps being held under it.
    private func easeToEnd() {
        guard loaded, isFollowing else { return }
        let target = bottomOffset
        let distance = abs(target - cv.contentOffset.y)
        guard distance > 0.5 else { return }
        if reduceMotion {
            setOffset(target)
        } else if distance > over / 2 {
            // Further than the band above the screen safely covers: UIKit's own scroll instead.
            glide(to: target)
        } else {
            UIView.animate(withDuration: 0.25, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) { [self] in
                setOffset(target)
            }
        }
    }

    // MARK: Opening

    private func loadIfReady() {
        guard !loaded, thread.hasTopInset, thread.hasComposerHeight,
              style != nil, thread.actions != nil, cv.bounds.width > 0, screenHeight > 0 else { return }
        loaded = true
        loadedAt = CACurrentMediaTime()
        adjusting = true
        defer { adjusting = false }
        if view.window != nil {
            syncedWindow = true
            syncInitialKeyboardOverlap()
        }
        let initial = currentTargetInsets
        haveInsets = true
        given = initial
        insets = UIEdgeInsets(top: initial.top + over, left: 0, bottom: initial.bottom, right: 0)
        withoutUnfollowing {
            cv.contentInset = insets
            cv.verticalScrollIndicatorInsets = insets
        }
        // A search hit: its version of the conversation is brought up first, and the thread opens
        // on it rather than at the end.
        var hit: String? = nil
        if let h = session.highlightId {
            session.highlightId = nil
            session.reveal(h)
            hit = h
        }
        ids = currentIds()
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(ids)
        dataSource.applySnapshotUsingReloadData(snap)
        lastWidth = cv.bounds.width
        thread.columnWidth = max(0, lastWidth - 2 * Space.xl)
        // The whole thread placed from known or guessed heights before any row is built, so the
        // first rows built are the last ones, where it opens.
        layout.prepare()
        if layout.count != ids.count { cv.layoutIfNeeded() }
        if let hit, layout.index(of: hit) != nil {
            center(on: hit)
        } else {
            isFollowing = true
            settleAtEnd()
        }
        updatePill()
    }

    /// At the end, for real: each pass measures the rows it shows, which can move the end, so it
    /// is asked for again until the thread's height holds. All before anything is drawn.
    private func settleAtEnd() {
        UIView.performWithoutAnimation {
            for _ in 0..<6 {
                let before = layout.height
                setOffset(bottomOffset)
                cv.layoutIfNeeded()
                if abs(layout.height - before) < 0.5, abs(cv.contentOffset.y - bottomOffset) < 0.5, pending.isEmpty { break }
            }
        }
    }

    private func center(on id: String) {
        isFollowing = false
        held = nil
        UIView.performWithoutAnimation {
            for _ in 0..<3 {
                guard let i = layout.index(of: id), let f = layout.frame(at: i) else { return }
                let visible = screenHeight - given.top - given.bottom
                // A message taller than the screen shows its start.
                let y = f.height > visible ? f.minY - insets.top - Space.s : f.midY - insets.top - visible / 2
                setOffset(min(max(-insets.top, y), bottomOffset))
                cv.layoutIfNeeded()
            }
        }
        updatePill()
        flash(id)
    }

    private func flash(_ id: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(Motion.quick) { self?.thread.flashId = id }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(Motion.standard) { self?.thread.flashId = nil }
        }
    }

    // MARK: Path changes

    private func currentIds() -> [String] {
        var seen = Set<String>()
        return session.path.filter { id in
            guard let role = session.messages[id]?.role, role == .user || role == .assistant else { return false }
            return seen.insert(id).inserted
        }
    }

    private func applyPath(animated: Bool) {
        let new = currentIds()
        guard new != ids else { return }
        let old = ids
        // A turn begins (sent, regenerated, edited and sent again): the new end is brought into
        // view. Anything else (a version switched, a message deleted) keeps what you're reading
        // still. (`generating` is set as a turn begins; `streamingId` only later, in its task.)
        let appended = new.starts(with: old)
        let lastIsNew = new.last.map { !old.contains($0) } ?? false
        let newTurn = lastIsNew && (session.generating || appended)
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(new)
        held = nil
        if newTurn {
            ids = new
            // Following is turned on by jumpToEnd once the rows are in. On before the update, the
            // layout would take the update itself to the end: from far up, an animated jump over
            // everything in between, where jumpToEnd glides from a screen and a half away.
            // Only a message added at the end while you're there rises in; a reply replaced
            // (regenerated, edited) is swapped where it stands, so the old one never shows
            // through the new.
            if animated && appended && isFollowing {
                dataSource.apply(snap, animatingDifferences: true)
            } else {
                UIView.performWithoutAnimation { dataSource.apply(snap, animatingDifferences: false) }
            }
            jumpToEnd(animated: animated)
        } else {
            let keep = isFollowing ? nil : anchor(among: Set(new))
            ids = new
            adjusting = true
            UIView.performWithoutAnimation {
                dataSource.apply(snap, animatingDifferences: false)
                cv.layoutIfNeeded()
                if let keep { restore(keep) }
                cv.layoutIfNeeded()
            }
            adjusting = false
            updatePill()
        }
    }

    // MARK: Heights (asked by ThreadLayout and MessageCell)

    func itemId(at i: Int) -> String? {
        dataSource.itemIdentifier(for: IndexPath(item: i, section: 0))
    }

    func height(for id: String, width: CGFloat) -> CGFloat {
        if let e = heights.entries[id] {
            if abs(e.width - width) < 0.5 { return e.height }
            if e.width > 0 { return pixel(e.height * e.width / width) }   // re-wrapped, roughly
        }
        return guess(id, width: width)
    }

    /// The row has reported its height at this width, for the words it has now.
    func knowsHeight(of id: String, width: CGFloat) -> Bool {
        guard let e = heights.entries[id], e.reported, abs(e.width - width) < 0.5,
              let m = session.messages[id] else { return false }
        return e.signature == RowHeights.signature(m)
    }

    /// The one place a row's height is taken, from either path (the cell measuring itself as it's
    /// shown, or the row reporting a change). The same height twice changes nothing. Returns how
    /// far the offset must move to keep what you're reading still, or nil if nothing changed.
    func record(_ id: String, height raw: CGFloat, at i: Int, reported: Bool) -> CGFloat? {
        let w = layout.width
        guard w > 0, raw.isFinite, raw > 0, let old = layout.frame(at: i) else { return nil }
        let h = pixel(raw)
        let before = heights.entries[id]
        let first = before.map { abs($0.width - w) >= 0.5 } ?? true
        // A report is the row's own word on its height; a measure taken as the cell is shown never
        // overrules one for the same words at the same width.
        if !reported, let before, before.reported, !first,
           let m = session.messages[id], before.signature == RowHeights.signature(m) {
            return nil
        }
        var signature = 0
        if let m = session.messages[id] { signature = RowHeights.signature(m) }
        heights.entries[id] = RowHeights.Entry(width: w, height: h, reported: reported, signature: signature)
        let delta = h - old.height
        guard abs(delta) >= 0.5 else { return nil }
        layout.setHeight(h, at: i)
        return shift(id, old: old, delta: delta, first: first)
    }

    /// How far the offset moves for a row that changed height. Nothing moves while following (the
    /// end is held instead). Otherwise what you're reading stays still:
    /// - a row wholly above the top edge grows upward, out of sight;
    /// - a row just come into view (measured for the first time, or shown under 0.3 s ago) grows
    ///   away from the middle of the screen: upward if it came in at the top, as it does when you
    ///   scroll up, downward if it came in at the bottom. The reply being written never moves up;
    /// - anything else on screen grows downward from where it starts, like anything tapped open.
    private func shift(_ id: String, old f: CGRect, delta: CGFloat, first: Bool) -> CGFloat {
        guard loaded, !isFollowing else { return 0 }
        let top = cv.contentOffset.y + owedShift + insets.top
        if f.maxY <= top + 0.5 { return delta }
        let settling = first || CACurrentMediaTime() - (shownAt[id] ?? 0) < 0.3
        if settling, id != session.streamingId {
            let middle = top + max(0, screenHeight - given.top - given.bottom) / 2
            if f.midY < middle { return delta }
        }
        return 0
    }

    private func reported(_ id: String, _ size: CGSize) {
        // Measured at another width (mid-rotation): the right one follows.
        guard loaded, size.height > 0, abs(size.width - layout.width) < 0.5 else { return }
        pending[id] = size.height
        cv.setNeedsLayout()
    }

    /// Reported heights, taken in order down the thread, and the offset they owe paid at once.
    private func flush() {
        guard !pending.isEmpty else { return }
        let batch = pending.compactMap { id, h in layout.index(of: id).map { (i: $0, id: id, h: h) } }
            .sorted { $0.i < $1.i }
        pending.removeAll()
        var changed = false
        for r in batch {
            guard let s = record(r.id, height: r.h, at: r.i, reported: true) else { continue }
            changed = true
            owedShift += s
        }
        if changed { layout.invalidateLayout() }
        if owedShift != 0 {
            let s = owedShift
            owedShift = 0
            setOffset(cv.contentOffset.y + s)
        } else if changed, isFollowing, !gliding, !cv.isTracking, !cv.isDecelerating {
            // Following: advance to the new end before UIKit lays cells out, so there is never an
            // extra frame where a newly measured row sits behind the composer bar.
            let target = bottomOffset
            if abs(cv.contentOffset.y - target) > 0.5 { setOffset(target) }
        }
    }

    /// A first guess from the words alone, close enough that the scroll bar barely moves when the
    /// row is measured. Kept per width; forgotten when the style changes.
    private func guess(_ id: String, width: CGFloat) -> CGFloat {
        if let g = guesses[id], abs(g.width - width) < 0.5 { return g.height }
        guard let m = session.messages[id] else { return 60 }
        let traits = UITraitCollection(preferredContentSizeCategory: TextMetrics.category(thread.typeSize))
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        let perLine = max(12, (width - 2 * Space.xl) / (body * 0.52))
        let paragraphs = m.content.utf8.split(separator: UInt8(ascii: "\n"))
        var lines: CGFloat = 0
        for p in paragraphs {
            lines += max(1, (CGFloat(p.count) / perLine).rounded(.up))
        }
        let gaps: CGFloat = paragraphs.count > 1 ? CGFloat(paragraphs.count - 1) * Space.m : 0
        let images: CGFloat = (m.attachments ?? []).isEmpty ? 0 : 140
        let h = m.role == .user
            ? thread.density + 2 * Space.m + max(1, lines) * body * 1.3 + gaps * 0.5 + images
            : thread.density + 76 + lines * body * 1.55 + gaps + images
        let out = pixel(h)
        guesses[id] = (width, out)
        return out
    }

    private func pixel(_ v: CGFloat) -> CGFloat {
        let s = max(traitCollection.displayScale, 1)
        return (v * s).rounded(.up) / s
    }

    // MARK: Layout hooks

    /// The width is about to change (asked by the layout, before anything is laid out at the new
    /// one): what you're reading is noted from the frames at the old width.
    func widthWillChange() {
        guard loaded, !rotatingWidth else { return }
        rotatingWidth = true
        widthAnchor = isFollowing ? nil : anchor()
    }

    private func beforeLayout() {
        guard loaded else { return }
        if cv.bounds.width != lastWidth { widthWillChange() }
        flush()
    }

    private func afterLayout() {
        guard loaded else { return }
        if cv.bounds.width != lastWidth {
            lastWidth = cv.bounds.width
            thread.columnWidth = max(0, lastWidth - 2 * Space.xl)
            if let a = widthAnchor { hold(a) }
            widthAnchor = nil
            rotatingWidth = false
        } else if rotatingWidth {
            widthAnchor = nil
            rotatingWidth = false
        }
        flush()
        if let h = held {
            if isFollowing || cv.isTracking || cv.isDecelerating || CACurrentMediaTime() > h.until {
                held = nil
            } else {
                restore(h.anchor)
                // The reply still being written: once it has reported its height at this width, the
                // share has done its work (the re-wrap), and from then on it's held by its distance
                // into the row, so what's written below the bar doesn't move the view. Any other
                // row keeps its share (a table in it can settle in two steps).
                if h.anchor.fraction != nil, h.anchor.id == session.streamingId,
                   let e = heights.entries[h.anchor.id], e.reported,
                   abs(e.width - layout.width) < 0.5,
                   let i = layout.index(of: h.anchor.id), let f = layout.frame(at: i) {
                    let top = cv.contentOffset.y + insets.top
                    held = (Anchor(id: h.anchor.id, gap: f.minY - top, fraction: nil), h.until)
                }
            }
        }
        keepPinned()
        // The end moves with a reply being written even when the view doesn't: the pill is asked
        // again after every pass, not only when something scrolls.
        updatePill()
    }

    /// While following, the end is held after every pass: a reply growing, a row measured, the
    /// keyboard, a rotation. Otherwise the view is only kept inside the thread, never past its end.
    private func keepPinned() {
        // (Nor while a finger rests on it or a passage is selected: what's under the finger, and
        // the selection with its menu, stay where they are.)
        guard loaded, !gliding, !cv.isTracking, !cv.isDecelerating, !lift.touching, !selectionHeld else { return }
        let target = bottomOffset
        if isFollowing {
            if abs(cv.contentOffset.y - target) > 0.5 { setOffset(target) }
        } else if cv.contentOffset.y > target + 0.5 {
            // The thread got shorter under you (a message deleted, the keyboard gone).
            setOffset(target)
        }
    }

    var bottomOffset: CGFloat {
        guard cv != nil else { return 0 }
        return max(-insets.top, layout.height + insets.bottom - cv.bounds.height)
    }

    private func setOffset(_ y: CGFloat, animated: Bool = false) {
        let wasApplying = applyingOffset
        applyingOffset = true
        defer { applyingOffset = wasApplying }
        if animated {
            cv.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        } else {
            cv.contentOffset = CGPoint(x: 0, y: y)   // the plain setter: a fling in progress carries on
        }
    }

    private func relayout(keeping a: Anchor?) {
        adjusting = true
        UIView.performWithoutAnimation {
            layout.invalidateLayout()
            cv.layoutIfNeeded()
            if let a { hold(a) }
            cv.layoutIfNeeded()
        }
        adjusting = false
        updatePill()
    }

    // MARK: Anchors

    private struct Anchor {
        let id: String
        /// How far below the bar's edge the row starts (for a row that starts below it).
        let gap: CGFloat
        /// Where the bar's edge falls inside the row, as a share of its height: it holds through
        /// a re-wrap, where a distance from the row's top would not.
        let fraction: CGFloat?
    }

    /// The row being read (the first whose bottom is below the bar) and where the bar's edge is on it.
    private func anchor(among keep: Set<String>? = nil) -> Anchor? {
        let top = cv.contentOffset.y + insets.top
        for ip in cv.indexPathsForVisibleItems.sorted() {
            guard let f = layout.frame(at: ip.item), f.maxY > top,
                  let id = dataSource.itemIdentifier(for: ip), keep?.contains(id) ?? true else { continue }
            let fraction: CGFloat? = top > f.minY && f.height > 0 ? (top - f.minY) / f.height : nil
            return Anchor(id: id, gap: f.minY - top, fraction: fraction)
        }
        return nil
    }

    private func restore(_ a: Anchor) {
        guard let i = layout.index(of: a.id), let f = layout.frame(at: i) else { return }
        let edge = a.fraction.map { f.minY + $0 * f.height } ?? (f.minY - a.gap)
        let y = min(max(-insets.top, edge - insets.top), bottomOffset)
        if abs(y - cv.contentOffset.y) > 0.01 { setOffset(y) }
    }

    /// Put back now, and after every pass for a moment (until you take hold of the thread).
    private func hold(_ a: Anchor) {
        held = (a, CACurrentMediaTime() + 0.6)
        restore(a)
    }

    // MARK: Insets and keyboard

    enum InsetSource {
        case topBar
        case composer
        case keyboard(duration: Double, curve: UIView.AnimationOptions)
        case immediate
    }

    /// Called by `ThreadContext` when the top bar or message box changes height.
    func layoutInsetsChanged(source: InsetSource) {
        guard isViewLoaded else { return }
        if !loaded {
            loadIfReady()
            return
        }
        applyCurrentInsets(source: source)
    }

    private var currentTargetInsets: UIEdgeInsets {
        let home = view.window?.safeAreaInsets.bottom ?? HomeIndicator.inset
        let top = max(0, thread.topInset.rounded())
        let bottom = max(0, (max(home, keyboardOverlap) + thread.composerHeight).rounded())
        return UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
    }

    private var hasBoundsAnimation: Bool {
        cv.layer.animationKeys()?.contains(where: { $0.hasPrefix("bounds") }) ?? false
    }

    private func removeBoundsAnimations() {
        for key in cv.layer.animationKeys() ?? [] where key.hasPrefix("bounds") {
            cv.layer.removeAnimation(forKey: key)
        }
    }

    private func overlap(forScreenFrame endScreen: CGRect, in window: UIWindow) -> CGFloat {
        guard !endScreen.isEmpty else { return 0 }
        let endInWindow = window.convert(endScreen, from: nil)
        let endInView = view.convert(endInWindow, from: window)
        guard endInView.height > 0, endInView.minY < view.bounds.maxY,
              endInView.maxY >= view.bounds.maxY - 1 else { return 0 }
        return max(0, (view.bounds.maxY - endInView.minY).rounded())
    }

    private func syncInitialKeyboardOverlap() {
        guard let window = view.window else { return }
        if ComposerUITextView.active?.chatId == session.chat.id {
            keyboardOverlap = overlap(forScreenFrame: KeyboardFrame.shared.frame, in: window)
        } else {
            keyboardOverlap = 0
        }
    }

    private func applyCurrentInsets(source: InsetSource) {
        guard isViewLoaded else { return }
        let new = currentTargetInsets
        if haveInsets, new == given { return }

        let wasZero = !haveInsets || given == .zero
        haveInsets = true
        let barGrew = new.top - given.top
        let bottomDelta = new.bottom - given.bottom
        given = new
        let inset = UIEdgeInsets(top: new.top + over, left: 0, bottom: new.bottom, right: 0)

        // Capture the live on-screen offset before touching `contentInset`. When the keyboard
        // notification and the composer's height change arrive in the same run-loop turn, both
        // share `frameStartY` so they merge into one continuous motion from where the view stands.
        let liveY: CGFloat
        if let pending = frameStartY {
            liveY = pending
        } else if hasBoundsAnimation, let pres = cv.layer.presentation() {
            liveY = pres.bounds.origin.y
        } else {
            liveY = cv.contentOffset.y
        }

        // A finger on the thread, or a passage selected in it, holds the page still: holding a word
        // puts the keyboard away, and the words have to stay under the finger as it goes.
        let holding = lift.touching || selectionHeld
        let targetY: CGFloat?
        if loaded, !cv.isTracking, !holding {
            let newBottom = max(-inset.top, layout.height + inset.bottom - cv.bounds.height)
            if isFollowing {
                targetY = gliding ? nil : newBottom
            } else if abs(barGrew) >= 0.5 {
                // The bar grew or shrank (a rotation): the same line stays at its edge, so what
                // you're reading is still under it when the width changes after.
                let shifted = liveY - barGrew
                targetY = shifted < -inset.top - 0.5 ? -inset.top : shifted
            } else if liveY > newBottom + 0.5 {
                targetY = newBottom
            } else if liveY < -inset.top - 0.5 {
                targetY = -inset.top
            } else {
                targetY = nil
            }
        } else {
            targetY = nil
        }

        let now = CACurrentMediaTime()
        let keyboardActive = (keyboard?.until ?? 0) > now
        let settlingOpen = wasZero || (!keyboardActive && now - loadedAt < 0.12)
        let needsOffsetMove = targetY.map { abs($0 - liveY) > 0.5 } ?? false

        enum MoveCurve {
            case none
            case keyboard(duration: Double, curve: UIView.AnimationOptions)
            case spring(duration: Double)
        }

        let curve: MoveCurve
        if !loaded || settlingOpen || !needsOffsetMove {
            curve = .none
        } else {
            // The keyboard slides whatever Reduce Motion says, and the box rides it, so the chat
            // rides it too either way. Only the box's own changes move the chat at once with it on.
            switch source {
            case .immediate, .topBar:
                curve = .none
            case .keyboard(let duration, let options):
                curve = duration > 0 ? .keyboard(duration: duration, curve: options) : .none
            case .composer:
                if let k = keyboard, k.until > now {
                    // The composer changed height alongside an active keyboard transition: ride
                    // the exact same keyboard curve as one unified motion.
                    curve = .keyboard(duration: max(0.05, k.until - now), curve: k.curve)
                } else if reduceMotion {
                    curve = .none
                } else if abs(bottomDelta) > 40 {
                    // Opening out or folding the box without the keyboard (an attachment coming
                    // into a folded box): the box's own springs, `Motion.morph` and `morphOut`.
                    curve = .spring(duration: bottomDelta > 0 ? 0.34 : 0.26)
                } else {
                    // A line gained or lost while typing: the box's short spring, `Motion.quick`.
                    curve = .spring(duration: 0.2)
                }
            }
        }

        // `contentInset` is not layer-animatable, and shrinking it clamps `contentOffset` on the
        // spot. Apply the new inset outside animation while holding `liveY`, then animate only
        // `contentOffset` through native UIKit animations so it never collides with SwiftUI's
        // bridged `UIView.animate(Animation)` on `bounds.origin`.
        UIView.performWithoutAnimation {
            withoutUnfollowing {
                if targetY != nil { removeBoundsAnimations() }
                insets = inset
                cv.contentInset = inset
                cv.verticalScrollIndicatorInsets = inset
                if let dest = targetY {
                    if case .none = curve {
                        setOffset(dest)
                    } else {
                        setOffset(liveY)
                    }
                } else if holding, loaded, !cv.isTracking, abs(cv.contentOffset.y - liveY) > 0.5 {
                    setOffset(liveY)
                }
            }
        }

        if let dest = targetY {
            if case .none = curve {
                frameStartY = nil
            } else {
                if frameStartY == nil {
                    frameStartY = liveY
                    DispatchQueue.main.async { [weak self] in self?.frameStartY = nil }
                }
                let move = { [self] in
                    withoutUnfollowing { setOffset(dest) }
                }
                switch curve {
                case .none:
                    break
                case .keyboard(let duration, let options):
                    UIView.animate(withDuration: duration, delay: 0,
                                   options: [options, .allowUserInteraction],
                                   animations: move)
                case .spring(let duration):
                    // The same spring as SwiftUI's `.spring(duration:bounce:)` with no bounce,
                    // which the box's own animations are, so its edge and the chat's end keep step.
                    UIView.animate(springDuration: duration, bounce: 0,
                                   options: [.allowUserInteraction],
                                   animations: move)
                }
            }
        }

        if loaded, isFollowing, gliding, !cv.isTracking, abs(bottomOffset - cv.contentOffset.y) > 0.5 {
            // The glide goes on to the new end (the box opened, the keyboard came) instead of
            // landing where the end was and jumping the rest.
            glide(to: bottomOffset)
        }
        updatePill()
    }

    @objc private func keyboardWillChange(_ note: Notification) {
        guard let info = note.userInfo,
              let endScreen = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int) ?? 7
        let options = UIView.AnimationOptions(rawValue: UInt(curve) << 16)

        guard isViewLoaded, let window = view.window else {
            if keyboardOverlap != 0 {
                keyboardOverlap = 0
                keyboard = nil
                syncedWindow = false
            }
            return
        }

        let newOverlap = overlap(forScreenFrame: endScreen, in: window)
        // Ignore keyboards summoned by another surface (a sheet, search, another pushed chat).
        // Dismissal (`newOverlap == 0`) is always honoured so a stale overlap can never linger.
        if newOverlap > 0, ComposerUITextView.active?.chatId != session.chat.id { return }

        let now = CACurrentMediaTime()
        keyboard = duration > 0 ? (until: now + duration, curve: options) : nil
        guard abs(newOverlap - keyboardOverlap) >= 0.5 else { return }
        keyboardOverlap = newOverlap
        if loaded {
            applyCurrentInsets(source: .keyboard(duration: duration, curve: options))
        }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int) ?? 7
        let options = UIView.AnimationOptions(rawValue: UInt(curve) << 16)
        let now = CACurrentMediaTime()
        keyboard = duration > 0 ? (until: now + duration, curve: options) : nil
        guard keyboardOverlap != 0 else { return }
        keyboardOverlap = 0
        if loaded {
            applyCurrentInsets(source: .keyboard(duration: duration, curve: options))
        }
    }

    @objc private func keyboardSwipe(_ pan: DownSwipeRecognizer) {
        // A passage selected in a reply holds the first responder (the keyboard went away when it
        // took it): dragging its handle down, or scrolling back up, leaves it selected.
        if let held = ReplyUITextView.holder, held.isFirstResponder { return }
        if KeyboardSwipe.handle(pan) { thread.putAway?() }
    }

    @objc private func keyboardTap(_ tap: TapAwayRecognizer) {
        // A passage selected in a reply stays selected through a tap on its own words or near
        // enough to be on one of its handles (the text answers those itself, moving or letting go
        // of the selection as it would anywhere), and through a tap that only stops the thread
        // scrolling. A quick touch on a handle, or catching a scroll, used to let it go.
        if tap.state == .ended, let held = ReplyUITextView.holder, held.isFirstResponder, held.selectedRange.length > 0 {
            if tap.began - lastScrolledAt < 0.15 { return }
            if held.words.insetBy(dx: -24, dy: -24).contains(tap.location(in: held)) { return }
        }
        if KeyboardTap.handle(tap) { thread.putAway?() }
    }

    // MARK: Selection

    /// How a finger holds a selection, from the moment it came down.
    private struct Grip {
        let down: CGPoint
        /// From the finger to each end of what was selected as it landed (the middle of the line
        /// there). A handle hangs clear of its line, so the words it picks aren't the ones under
        /// the finger: UIKit keeps that distance while the finger moves, and Quire has to keep the
        /// same one while the thread does, or the two pull the selection back and forth between
        /// them, a line apart.
        var toStart: CGVector? = nil
        var toEnd: CGVector? = nil
        /// The word a hold picked under this same finger, with nothing selected before.
        var word: UITextRange? = nil
    }

    /// A passage is selected in one of this thread's replies.
    private var selectionHeld: Bool {
        guard let held = ReplyUITextView.holder, held.isFirstResponder, held.selectedRange.length > 0 else { return false }
        return held.isDescendant(of: cv)
    }

    private func fingerDown(at point: CGPoint) {
        var g = Grip(down: point)
        if selectionHeld, let held = ReplyUITextView.holder, let range = held.selectedTextRange {
            func away(_ at: UITextPosition) -> CGVector {
                let line = held.convert(held.caretRect(for: at), to: view)
                return CGVector(dx: line.midX - point.x, dy: line.midY - point.y)
            }
            g.toStart = away(range.start)
            g.toEnd = away(range.end)
        }
        grip = g
    }

    /// The selection in one of the thread's replies has changed, or gone. While there is one it's
    /// what you're reading: nothing written meanwhile moves the page, and letting it go picks the
    /// end up again if that's where you are.
    func selectionMoved(in text: ReplyUITextView) {
        if text.selectedRange.length > 0 {
            if lift.touching, grip != nil, grip?.toStart == nil, grip?.word == nil { grip?.word = text.selectedTextRange }
            if lift.touching, isFollowing {
                isFollowing = false
                followAfterSelection = true
            }
        } else if !lift.touching {
            comeToRest()
        }
    }

    /// Nothing holds the page any more. Following when the passage was selected, and still at the
    /// end, it follows again; left past the end by a keyboard that went meanwhile, it comes back to
    /// it; anywhere else it stays.
    private func comeToRest() {
        guard loaded, !isFollowing, !selectionHeld, !lift.touching, !cv.isTracking, !cv.isDecelerating else { return }
        let gap = bottomOffset - cv.contentOffset.y
        let follow = followAfterSelection && gap <= 48
        followAfterSelection = false
        if follow {
            isFollowing = true
            easeToEnd()
        } else if gap < -0.5 {
            UIView.animate(withDuration: reduceMotion ? 0 : 0.25, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) { [self] in
                setOffset(bottomOffset)
            }
        }
    }

    /// A finger adjusting a passage selected in a reply, near the top or the foot of what shows,
    /// scrolls the thread on and the selection with it, faster the further in it goes, as Notes
    /// does. UIKit does this only for text that scrolls itself; a reply's text sits still in the
    /// thread, so a handle taken to the edge used to stop there.
    private func fingerMoved(to point: CGPoint) {
        finger = point
        // A finger that holds a selection drags it rather than putting a keyboard away (there is
        // none while a reply's text holds the first responder).
        let holding = ReplyUITextView.holder?.isFirstResponder == true
        let mode: UIScrollView.KeyboardDismissMode = holding ? .none : .interactive
        if cv.keyboardDismissMode != mode { cv.keyboardDismissMode = mode }
        if selectionLink == nil, selectionEdge() != nil { startSelectionScroll() }
    }

    /// Which way, and how far into the edge, a finger adjusting a selection wants the thread to
    /// go: down near the foot of what shows, up near the top, while the selected text runs on past
    /// that edge and the thread can still move that way. Nil for neither.
    private func selectionEdge() -> (direction: CGFloat, depth: CGFloat)? {
        guard let finger, lift.touching, !cv.isDragging, !cv.isDecelerating,
              let held = ReplyUITextView.holder, held.isFirstResponder, held.selectedRange.length > 0,
              held.isDescendant(of: cv), held.selectionChangedAt >= lift.touchedAt else { return nil }
        let zone = Self.selectionEdgeZone
        let top = given.top
        let bottom = view.bounds.height - given.bottom
        guard bottom - top > zone * 3 else { return nil }
        #if DEBUG
        if TestRig.plainSelection { return nil }
        #endif
        let text = held.convert(held.words, to: view)
        // Only once the finger has set off that way: a word held near the edge, or a handle taken
        // hold of there, isn't asking the thread to move.
        let gone = finger.y - (grip?.down.y ?? finger.y)
        if finger.y > bottom - zone, gone > 6, text.maxY > bottom + 1, cv.contentOffset.y < bottomOffset - 0.5 {
            return (1, (finger.y - (bottom - zone)) / zone)
        }
        if finger.y < top + zone, gone < -6, text.minY < top - 1, cv.contentOffset.y > -insets.top + 0.5 {
            return (-1, (top + zone - finger.y) / zone)
        }
        return nil
    }

    private func startSelectionScroll() {
        guard selectionLink == nil else { return }
        let link = CADisplayLink(target: SelectionTicker(self), selector: #selector(SelectionTicker.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        selectionLink = link
        selectionTickAt = 0
        selectionScrollBegan = CACurrentMediaTime()
    }

    private func stopSelectionScroll() {
        selectionLink?.invalidate()
        selectionLink = nil
        selectionTickAt = 0
    }

    fileprivate func selectionTick(_ link: CADisplayLink) {
        guard let edge = selectionEdge() else {
            stopSelectionScroll()
            return
        }
        let now = link.timestamp
        let dt = selectionTickAt > 0 ? min(1.0 / 30.0, max(0, now - selectionTickAt)) : 1.0 / 60.0
        selectionTickAt = now
        // Faster the further in, and gathering pace over the first moments rather than setting off
        // at full speed.
        let depth = min(1.5, max(0, edge.depth))
        let pace = min(1, 0.25 + (now - selectionScrollBegan) / 0.4)
        let speed = (70 + 700 * depth * depth) * pace
        let y = min(max(-insets.top, cv.contentOffset.y + edge.direction * speed * CGFloat(dt)), bottomOffset)
        guard abs(y - cv.contentOffset.y) > 0.01 else { return }
        // The plain setter, as a finger's own scroll: the reader has the thread.
        cv.contentOffset = CGPoint(x: 0, y: y)
        carrySelection()
    }

    /// The moving end of the selection to the words now under the finger, as if the finger had
    /// moved there over the text rather than the text under the finger.
    private func carrySelection() {
        guard let finger, let held = ReplyUITextView.holder, let range = held.selectedTextRange else { return }
        var p = view.convert(finger, to: held)
        // The end a handle moves keeps its distance from the finger. An end taken hold of from
        // nowhere near it isn't being held by its handle.
        if let away = held.movingStart ? grip?.toStart : grip?.toEnd, hypot(away.dx, away.dy) < 70 {
            p.x += away.dx
            p.y += away.dy
        }
        let words = held.words
        p.x = min(max(p.x, words.minX), words.maxX)
        p.y = min(max(p.y, words.minY + 1), words.maxY - 1)
        guard let at = held.closestPosition(to: p) else { return }
        let next: UITextRange?
        if let word = grip?.word {
            next = held.range(from: word, to: at)
        } else if held.movingStart {
            next = held.compare(at, to: range.end) == .orderedAscending ? held.textRange(from: at, to: range.end) : nil
        } else {
            next = held.compare(at, to: range.start) == .orderedDescending ? held.textRange(from: range.start, to: at) : nil
        }
        guard let next, held.compare(next.start, to: range.start) != .orderedSame
                || held.compare(next.end, to: range.end) != .orderedSame else { return }
        held.selectedTextRange = next
    }

    // MARK: Scrolling

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if let id = dataSource.itemIdentifier(for: indexPath) { shownAt[id] = CACurrentMediaTime() }
    }

    func scrollViewDidScroll(_ sv: UIScrollView) {
        let prevY = lastY
        let y = sv.contentOffset.y
        if !applyingOffset, sv.isTracking || sv.isDecelerating, abs(y - prevY) > 0.5 {
            // Springing back from past the end moves up, but you did arrive at the end.
            movedDown = y > prevY || prevY > bottomOffset + 0.5
            lastScrolledAt = CACurrentMediaTime()
        }
        lastY = y
        // Moved up off the end by the reader without a drag (a selection handle taken past the
        // top, the scroll bar, VoiceOver): the reader has the thread. Anything else that moves it
        // (a pass of the layout, the insets settling as a chat opens, whatever UIKit does on its
        // own) is never taken for the reader: the end is put back after the next pass.
        if loaded, isFollowing, readerHasThread, !applyingOffset, !adjusting, internalLayoutDepth == 0,
           !gliding, y < prevY - 0.01, y < bottomOffset - 1 {
            isFollowing = false
        }
        updatePill()
    }

    /// A finger is on the thread, a key or an accessibility scroll command has just moved it, or
    /// it's being read by VoiceOver or Switch Control (which move it without either). Nothing else
    /// stops it following the end.
    private var readerHasThread: Bool {
        lift.touching || cv.isTracking || cv.isDragging || CACurrentMediaTime() < readerInputUntil
            || UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    func scrollViewWillBeginDragging(_ sv: UIScrollView) {
        rigNote("thread taken at \(Int(sv.contentOffset.y)) of \(Int(bottomOffset))")
        // The finger is scrolling the thread itself now, not carrying a selection.
        stopSelectionScroll()
        followAfterSelection = false
        // Catching the thread mid-inset-animation holds it right where the finger landed.
        if hasBoundsAnimation, let pres = cv.layer.presentation() {
            let y = min(max(-insets.top, pres.bounds.origin.y), bottomOffset)
            removeBoundsAnimations()
            withoutUnfollowing { setOffset(y) }
        }
        frameStartY = nil
        // Taking hold of the thread stops following outright: a reply still being written never
        // pulls the page out from under you.
        isFollowing = false
        gliding = false
        glideTarget = nil
        movedDown = false
        releasedAtEnd = false
        caughtAtEnd = false
        held = nil
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        // A fling down that would come to rest just short of the end lands on it instead.
        let end = bottomOffset
        let target = targetContentOffset.pointee.y
        if velocity.y > 0, target < end, end - target <= 32 { targetContentOffset.pointee.y = end }
        // Let go at the end: judged here, by where the scroll will come to rest (UIKit's own
        // target, the end itself for a release past it), not by which way the last frame moved.
        // A line written while it springs back or slows down can't undo it.
        releasedAtEnd = targetContentOffset.pointee.y >= end - 0.5
        endAtRelease = end
        rigNote("thread let go at \(Int(scrollView.contentOffset.y)) of \(Int(end)), speed \(String(format: "%.2f", velocity.y)), for \(Int(target))")
    }

    func scrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settled() }
    }

    func scrollViewDidEndDecelerating(_ sv: UIScrollView) {
        // A finger that stops a fling isn't letting go: the view stays where it was caught.
        settled(caught: sv.isTracking)
    }

    /// A finger came off the thread. While one rests on it nothing is pinned (a long press picks
    /// the words under it); whatever was written meanwhile is caught up now, in a short animation.
    /// Looked at once any glide under way is over (a touch may have stopped it short), so the view
    /// is taken the rest of the way from wherever it stands.
    private func lifted() {
        finger = nil
        grip = nil
        stopSelectionScroll()
        let wait = max(0, glideUntil - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            let caught = self.caughtAtEnd
            self.caughtAtEnd = false
            guard !self.gliding, !self.cv.isDragging, !self.cv.isDecelerating, !self.lift.touching else { return }
            self.comeToRest()
            // Caught at the end (judged as it was caught): it follows again however much was
            // written while the finger rested, and easeToEnd covers that.
            if caught, !self.isFollowing {
                self.isFollowing = true
            }
            self.easeToEnd()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ sv: UIScrollView) {
        // Only the glide under way ends it: one it replaced may say it ended too.
        guard gliding, let t = glideTarget, abs(sv.contentOffset.y - t) <= 1 else { return }
        gliding = false
        glideTarget = nil
        // Anything written while it moved is covered in a short animation, not one step.
        easeToEnd()
    }

    func scrollViewShouldScrollToTop(_ sv: UIScrollView) -> Bool {
        // The status bar tapped: the reader has the thread. Nothing held, followed or gliding
        // undoes the scroll to the top.
        held = nil
        releasedAtEnd = false
        movedDown = false
        caughtAtEnd = false
        // (A thread that already fits isn't going anywhere, and goes on following.)
        if cv.contentOffset.y > -insets.top + 0.5 {
            isFollowing = false
            gliding = false
            glideTarget = nil
        }
        return true
    }

    /// Following picks up again only if you scrolled down to the end and let go there.
    private func settled(caught: Bool = false) {
        let gap = bottomOffset - cv.contentOffset.y
        // Let go at the end counts once the scroll got there: a fling stopped halfway doesn't.
        let arrived = releasedAtEnd && cv.contentOffset.y >= endAtRelease - 32
        if !isFollowing, arrived || (movedDown && gap <= 32) {
            if caught {
                // Caught by a finger at the end: it follows once the finger lifts (lifted()),
                // not under it.
                caughtAtEnd = true
            } else {
                isFollowing = true
                // What's left (a few points short, or what was written while it slowed) is
                // covered in a short animation, never in one step after the scroll stopped.
                easeToEnd()
            }
        }
        releasedAtEnd = false
        updatePill()
    }

    private func updatePill() {
        guard isViewLoaded, cv != nil else { return }
        let show = loaded && !isFollowing && !ids.isEmpty && bottomOffset - cv.contentOffset.y > 48
        guard show != pillWanted else { return }
        pillWanted = show
        // Handed over after whatever SwiftUI is in the middle of: the chat screen reads it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.thread.showsPill != self.pillWanted else { return }
            self.thread.showsPill = self.pillWanted
        }
    }
}

/// Weak trampoline for the selection's display link, which holds its target strongly until it's
/// invalidated.
private final class SelectionTicker: NSObject {
    weak var owner: ThreadViewController?

    init(_ owner: ThreadViewController) {
        self.owner = owner
        super.init()
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.selectionTick(link)
    }
}
