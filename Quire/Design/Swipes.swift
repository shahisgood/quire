import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import ObjectiveC

extension Route {
    /// Screens where a swipe from anywhere, not just the edge, goes back. Settings pages hold
    /// sliders and a scrubbable chart, so they keep the edge swipe alone.
    nonisolated var swipesBackAnywhere: Bool {
        switch self {
        case .project, .archived, .memory: true
        case .settings, .section, .spending: false
        }
    }
}

// MARK: - Stack swipes

/// Sideways swipes that start anywhere on a screen rather than at its edge: going back, and pulling
/// a chat back to the place under it. They're UIKit gesture recognizers
/// on the navigation controller around the view this sits behind, so they can go first ahead of
/// a list's scrolling and its rows' swipe actions, while still giving way to things that move
/// sideways themselves: sliders, switches, code that scrolls, text being selected.
struct StackSwipes: UIViewRepresentable {
    struct Pull {
        /// 1 for a left-to-right swipe, -1 for right-to-left.
        var direction: CGFloat
        var allowed: () -> Bool
        var changed: (_ translation: CGFloat) -> Void
        var ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void
        /// The swipe has just been recognised, before its first `changed`.
        var began: (() -> Void)? = nil
    }

    /// A pull that works on the stack's first screen.
    var pull: Pull? = nil
    /// Whether a swipe from anywhere goes back from the screen on top. Nil keeps the edge only.
    var backAllowed: (() -> Bool)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(goesBack: backAllowed != nil) }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        let coordinator = context.coordinator
        probe.onAttach = { [weak coordinator] nav in coordinator?.attach(to: nav) }
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        context.coordinator.pull = pull
        context.coordinator.backAllowed = backAllowed
    }

    static func dismantleUIView(_ probe: Probe, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// Finds the navigation controller once it's on screen.
    final class Probe: UIView {
        var onAttach: (UINavigationController) -> Void = { _ in }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var responder: UIResponder? = next
            while let r = responder {
                if let vc = r as? UIViewController, let nav = vc as? UINavigationController ?? vc.navigationController {
                    onAttach(nav)
                    return
                }
                responder = r.next
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pull: Pull?
        var backAllowed: (() -> Bool)?
        private let goesBack: Bool
        private weak var nav: UINavigationController?
        private let pullPan = UIPanGestureRecognizer()
        private let backPan = UIPanGestureRecognizer()
        private weak var touched: UIView?
        /// The pop under way has been asked to say how it ends.
        private var heard = false

        init(goesBack: Bool) {
            self.goesBack = goesBack
            super.init()
            pullPan.addTarget(self, action: #selector(pulled(_:)))
            for pan in [pullPan, backPan] {
                pan.delegate = self
                pan.maximumNumberOfTouches = 1
            }
        }

        func attach(to nav: UINavigationController) {
            guard self.nav !== nav else { return }
            detach()
            self.nav = nav
            nav.view.addGestureRecognizer(pullPan)
            // Both ways back (the edge, and anywhere) are felt when they go through.
            nav.interactivePopGestureRecognizer?.addTarget(self, action: #selector(wentBack(_:)))
            // Going back drives the navigation controller's own interactive pop, so it tracks the
            // finger, can be abandoned midway, and keeps the path in step, exactly like the edge
            // swipe. If that can't be found, nothing changes and the edge swipe still works.
            if goesBack, let handler = Self.popHandler(of: nav) {
                backPan.addTarget(handler.target, action: handler.action)
                backPan.addTarget(self, action: #selector(wentBack(_:)))
                nav.view.addGestureRecognizer(backPan)
                // The system's own content swipe would compete for the same pop.
                Self.contentPop(of: nav)?.isEnabled = false
            }
        }

        func detach() {
            // A pull still under way ends here, so what it was moving isn't left where the finger
            // last had it.
            if pullPan.state == .began || pullPan.state == .changed { pull?.ended(0, 0) }
            nav?.interactivePopGestureRecognizer?.removeTarget(self, action: #selector(wentBack(_:)))
            pullPan.view?.removeGestureRecognizer(pullPan)
            backPan.view?.removeGestureRecognizer(backPan)
            backPan.removeTarget(nil, action: nil)
            if goesBack, let nav { Self.contentPop(of: nav)?.isEnabled = true }
            nav = nil
        }

        /// A swipe back, as it goes: once the pop it drives is under way, asks to hear how it ends,
        /// so a swipe that goes through is felt the moment the finger lets go, and one abandoned
        /// midway isn't. Asked from whichever call first finds the pop, whatever order this
        /// target and the pop's own run in.
        @objc private func wentBack(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                heard = false
                Haptics.prepare()
                fallthrough
            case .changed:
                guard !heard, let coordinator = nav?.transitionCoordinator, coordinator.isInteractive else { return }
                heard = true
                coordinator.notifyWhenInteractionChanges { context in
                    let through = !context.isCancelled
                    MainActor.assumeIsolated { if through { Haptics.tap() } }
                }
            default:
                break
            }
        }

        /// Measured in the window: the screen under the finger moves with it, so its own
        /// coordinates would understate how far the finger has gone.
        @objc private func pulled(_ pan: UIPanGestureRecognizer) {
            guard let pull else { return }
            switch pan.state {
            case .began:
                pull.began?()
                pull.changed(pan.translation(in: nil).x)
            case .changed:
                pull.changed(pan.translation(in: nil).x)
            case .ended:
                pull.ended(pan.translation(in: nil).x, pan.velocity(in: nil).x)
            case .cancelled, .failed:
                pull.ended(0, 0)
            default:
                break
            }
        }

        // MARK: Delegate

        /// Whether this swipe means anything right now: pulls on the stack's first screen, going
        /// back on a screen above it that wants it.
        private func allowed(_ g: UIGestureRecognizer) -> Bool {
            guard let nav, nav.transitionCoordinator == nil else { return false }
            if g === pullPan { return nav.viewControllers.count == 1 && (pull?.allowed() ?? false) }
            return nav.viewControllers.count > 1 && (backAllowed?() ?? false)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard allowed(g), let view = touch.view, !Self.claims(view) else {
                if g === pullPan { rigNote("pull turned away: allowed \(allowed(g)), on \(touch.view.map { "\(type(of: $0))" } ?? "nothing")") }
                return false
            }
            touched = view
            return true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            // Asked again, since things move between a finger landing and its swipe: a page on its way
            // in when a pop is begun over it leaves UIKit's own transition with no end, and a chat
            // that has already gone has nothing to be pulled.
            guard allowed(g), let pan = g as? UIPanGestureRecognizer, let view = nav?.view else { return false }
            let direction: CGFloat = g === pullPan ? (pull?.direction ?? 1) : 1
            let v = pan.velocity(in: view)
            let d = hypot(v.x, v.y) > 80 ? v : pan.translation(in: view)
            rigNote("swipe asks to begin, \(Int(v.x)),\(Int(v.y)) a second, gone \(Int(pan.translation(in: view).x)),\(Int(pan.translation(in: view).y))")
            // Clearly sideways and the right way; anything steeper is scrolling.
            guard d.x * direction > 0, abs(d.x) > abs(d.y) * 1.4 else { return false }
            if let touched, Self.scrollsSideways(from: touched, direction: direction) {
                rigNote("swipe left to what scrolls sideways under it")
                return false
            }
            // A row showing its swipe actions closes on a swipe back, as it always has.
            if let screen = nav?.topViewController?.view, Self.rowActionsOpen(in: screen) {
                rigNote("swipe left to a row's actions")
                return false
            }
            return true
        }

        /// Scrolling and row swipes on the screen wait to see whether a touch is one of these.
        /// Each of these fails at once when it isn't, so nothing waits long.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard other !== pullPan, other !== backPan, other is UIPanGestureRecognizer, allowed(g),
                  let nav, let host = other.view, host is UIScrollView else { return false }
            return host.isDescendant(of: nav.view)
        }

        /// The edge swipe keeps the edge.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            g === backPan && other === nav?.interactivePopGestureRecognizer
        }

        // MARK: Hit rules

        /// Controls that move sideways under the finger, and text that's being edited or selected.
        private static func claims(_ view: UIView) -> Bool {
            var v: UIView? = view
            while let u = v {
                if u is UISlider || u is UISwitch || u is UISegmentedControl { return true }
                if let t = u as? UITextView, t.isFirstResponder || t.selectedRange.length > 0 { return true }
                if let t = u as? UITextField, t.isFirstResponder { return true }
                v = u.superview
            }
            return false
        }

        /// Something under the finger (a code block, a table, a strip of attachments) that can still
        /// scroll the way the swipe goes. At its end, the swipe is ours again.
        private static func scrollsSideways(from view: UIView, direction: CGFloat) -> Bool {
            var v: UIView? = view
            while let u = v {
                if let s = u as? UIScrollView, s.contentSize.width > s.bounds.width + 1 {
                    let inset = s.adjustedContentInset
                    let canScroll = direction > 0
                        ? s.contentOffset.x > -inset.left + 1
                        : s.contentOffset.x < s.contentSize.width - s.bounds.width + inset.right - 1
                    if canScroll { return true }
                }
                v = u.superview
            }
            return false
        }

        /// Whether a row in a list on screen has its swipe actions showing. A swipe right then
        /// belongs to the list, which closes them, as it always has. A row showing its actions has
        /// been slid sideways, which is what this looks for; the private names of the views behind
        /// the buttons are only a second opinion, since they change between releases.
        private static func rowActionsOpen(in screen: UIView) -> Bool {
            lists(in: screen).contains { list in
                let cells: [UIView] = (list as? UICollectionView)?.visibleCells ?? (list as? UITableView)?.visibleCells ?? []
                for cell in cells {
                    var parts: [UIView] = [cell] + cell.subviews
                    if let content = (cell as? UICollectionViewCell)?.contentView ?? (cell as? UITableViewCell)?.contentView {
                        parts += content.subviews
                    }
                    for part in parts where !part.isHidden && part.alpha > 0.01 && part.bounds.width > 40 {
                        let frame = part.convert(part.bounds, to: list)
                        if frame.minX < -8 || frame.maxX > list.bounds.width + 8 { return true }
                    }
                }
                return showsSwipeActions(list, depth: 0)
            }
        }

        /// The lists in a screen, found breadth first without looking inside them.
        private static func lists(in root: UIView) -> [UIScrollView] {
            var found: [UIScrollView] = []
            var queue: [UIView] = [root]
            var seen = 0
            while !queue.isEmpty, seen < 2000 {
                let v = queue.removeFirst()
                seen += 1
                if let list = v as? UIScrollView, list is UICollectionView || list is UITableView {
                    found.append(list)
                } else {
                    queue += v.subviews
                }
            }
            return found
        }

        private static func showsSwipeActions(_ view: UIView, depth: Int) -> Bool {
            if depth > 0, !view.isHidden, view.bounds.width > 1 {
                let name = String(describing: type(of: view))
                if name.contains("SwipeActionPullView") || name.contains("SwipeActionStandardButton") { return true }
            }
            guard depth < 6 else { return false }
            return view.subviews.contains { showsSwipeActions($0, depth: depth + 1) }
        }

        // MARK: Navigation internals

        /// iOS 26's swipe-from-anywhere recognizer, where there is one.
        private static func contentPop(of nav: UINavigationController) -> UIGestureRecognizer? {
            let key = "interactiveContentPopGestureRecognizer"
            guard nav.responds(to: NSSelectorFromString(key)) else { return nil }
            return nav.value(forKey: key) as? UIGestureRecognizer
        }

        /// The object behind the navigation controller's interactive pop, and the message it takes
        /// from a pan. This reads UIKit's own bookkeeping, which Apple may change in any release, so
        /// every step is checked first (that the list exists, that it holds an object and not some
        /// other kind of value, that the object answers the message): on a system that differs
        /// this returns nil, and going back falls to the system's own swipe.
        private static func popHandler(of nav: UINavigationController) -> (target: NSObject, action: Selector)? {
            let action = NSSelectorFromString("handleNavigationTransition:")
            guard let ivar = class_getInstanceVariable(UIGestureRecognizer.self, "_targets"),
                  let encoding = ivar_getTypeEncoding(ivar), String(cString: encoding).hasPrefix("@") else { return nil }
            let sources = [contentPop(of: nav), nav.interactivePopGestureRecognizer].compactMap { $0 }
            for source in sources {
                guard let targets = object_getIvar(source, ivar) as? NSArray else { continue }
                for case let entry as NSObject in targets {
                    guard class_getInstanceVariable(type(of: entry), "_target") != nil,
                          let target = entry.value(forKey: "target") as? NSObject,
                          target.responds(to: action) else { continue }
                    return (target, action)
                }
            }
            return nil
        }
    }
}

// MARK: - Keyboard

/// A swipe down anywhere on a chat puts the keyboard away. It only ever watches: the thread still
/// scrolls under the same finger, and buttons, menus and text selection work as before. A pull
/// that starts upward or sideways is ignored, and each swipe acts once.
struct KeyboardSwipe: UIGestureRecognizerRepresentable {
    /// Whatever else stands in the keyboard's place (the photo grid) goes the same way.
    var also: () -> Void = {}

    func makeUIGestureRecognizer(context: Context) -> DownSwipeRecognizer { Self.makeRecognizer() }

    func handleUIGestureRecognizerAction(_ pan: DownSwipeRecognizer, context: Context) {
        if Self.handle(pan) { also() }
    }

    /// The recognizer itself, for SwiftUI views (above) and for UIKit views such as the thread.
    static func makeRecognizer() -> DownSwipeRecognizer {
        let pan = DownSwipeRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        return pan
    }

    /// Puts the keyboard away once the finger has pulled far enough, and says when it has.
    @discardableResult
    static func handle(_ pan: DownSwipeRecognizer) -> Bool {
        guard pan.state == .changed || pan.state == .ended, !pan.fired else { return false }
        // Measured in the window: on a view that scrolls under the finger (the thread), its own
        // coordinates move with the finger and the pull would read as nothing.
        let t = pan.translation(in: nil)
        let v = pan.velocity(in: nil)
        // A decided pull, or a quick flick.
        guard t.y > 44 || (t.y > 16 && v.y > 650) else { return false }
        pan.fired = true
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        return true
    }
}

/// A tap on the conversation puts the keyboard away too, as in Messages: the box folds back down
/// and the chat is yours to read again. Like the swipe, it only watches, so the same tap still
/// opens a link, presses a button or stops a scroll. A press held long enough to become a menu,
/// or a finger that moves, isn't a tap.
struct KeyboardTap: UIGestureRecognizerRepresentable {
    /// Whatever else stands in the keyboard's place (the photo grid) goes the same way.
    var also: () -> Void = {}

    func makeUIGestureRecognizer(context: Context) -> TapAwayRecognizer { Self.makeRecognizer() }

    func handleUIGestureRecognizerAction(_ tap: TapAwayRecognizer, context: Context) {
        if Self.handle(tap) { also() }
    }

    /// The recognizer itself, for SwiftUI views (above) and for UIKit views such as the thread.
    static func makeRecognizer() -> TapAwayRecognizer {
        let tap = TapAwayRecognizer()
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        return tap
    }

    /// Puts the keyboard away as the finger lifts, and says when it has.
    @discardableResult
    static func handle(_ tap: TapAwayRecognizer) -> Bool {
        guard tap.state == .ended else { return false }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        return true
    }
}

/// A quick tap that never stands in anything else's way.
final class TapAwayRecognizer: UITapGestureRecognizer {
    /// When the finger came down, on the same clock as `CACurrentMediaTime`.
    private(set) var began: TimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        began = event.timestamp
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // Held past a tap's length: that was a press (a message's menu), not a tap.
        if event.timestamp - began > 0.35 {
            state = .failed
            return
        }
        super.touchesEnded(touches, with: event)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

/// Recognises only a finger that sets off downward, and never stands in anything else's way.
final class DownSwipeRecognizer: UIPanGestureRecognizer {
    var fired = false
    private var origin: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if origin == nil { origin = touches.first?.location(in: view?.window) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let origin, let point = touches.first?.location(in: view?.window) {
            let dx = point.x - origin.x, dy = point.y - origin.y
            if max(abs(dx), abs(dy)) > 6 && (dy <= 0 || abs(dx) > dy) {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        origin = nil
        fired = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
