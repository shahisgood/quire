import SwiftUI
import UIKit

/// Tracks the keyboard's latest target frame in screen coordinates so a thread view created while
/// the keyboard is already up (for example, sending the first message in a new chat) starts with
/// the right overlap on its first frame.
final class KeyboardFrame: NSObject {
    static let shared = KeyboardFrame()
    private(set) var frame: CGRect = .zero

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(willChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func willChange(_ note: Notification) {
        if let rect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            frame = rect
        }
    }

    @objc private func willHide(_ note: Notification) {
        frame = .zero
    }
}

/// What the thread's rows read from the chat, and what the chat reads back from the thread.
@Observable
final class ThreadContext {
    let session: ChatSession
    /// Set before the first row is built (its closures write the chat screen's state).
    @ObservationIgnored var actions: MessageActions? = nil
    @ObservationIgnored weak var controller: ThreadViewController? = nil
    /// Told as a tap or a swipe down on the thread puts the keyboard away, for what stands in the
    /// keyboard's place (the photo grid) to go too.
    @ObservationIgnored var putAway: (() -> Void)? = nil
    /// How far the navigation bar reaches over the thread (see `takeTopInset`).
    @ObservationIgnored var topInset: CGFloat = 0
    @ObservationIgnored var hasTopInset = false
    /// Where the room below the bar starts, and where the thread itself starts, in the chat's own
    /// space: how far the bar reaches over the thread is the one less the other. The chat screen
    /// measures each on its own view, and whichever moves, the difference is taken again here.
    @ObservationIgnored private var roomTop: CGFloat? = nil
    @ObservationIgnored private var threadTop: CGFloat? = nil
    /// The message box's own layout height (including its bottom margin), measured on the box.
    @ObservationIgnored var composerHeight: CGFloat = 0
    @ObservationIgnored var hasComposerHeight = false
    var typeSize: DynamicTypeSize = .large
    var colorScheme: ColorScheme = .light
    var density: CGFloat = Space.xxxl
    /// The message column's width, for a table to lay itself out with before it has measured.
    var columnWidth: CGFloat = 0
    /// A search result, washed in accent for a moment.
    var flashId: String? = nil
    /// The "Latest" pill: shown while you're reading away from the end.
    var showsPill = false

    init(session: ChatSession) {
        self.session = session
        _ = KeyboardFrame.shared
    }

    func setRoomTop(_ y: CGFloat) {
        roomTop = y
        takeTopInset()
    }

    func setThreadTop(_ y: CGFloat) {
        threadTop = y
        takeTopInset()
    }

    /// Once both have been measured, how far the bar reaches over the thread is the distance from
    /// the thread's own top down to the room's. Measured from the thread's own frame, it's right
    /// however far up the thread really reaches.
    private func takeTopInset() {
        guard let roomTop, let threadTop else { return }
        setTopInset(max(0, (roomTop - threadTop).rounded()))
    }

    private func setTopInset(_ value: CGFloat) {
        let changed = !hasTopInset || abs(topInset - value) >= 0.5
        topInset = value
        hasTopInset = true
        if changed { controller?.layoutInsetsChanged(source: .topBar) }
    }

    func setComposerHeight(_ value: CGFloat) {
        let changed = !hasComposerHeight || abs(composerHeight - value) >= 0.5
        composerHeight = value
        hasComposerHeight = true
        if changed { controller?.layoutInsetsChanged(source: .composer) }
    }
}

/// What row heights depend on besides the words. Any change forgets every measured height, so
/// only settings that can change a row's size are here: a colour, haptics or notifications
/// leave the thread where it is.
nonisolated struct ThreadStyle: Hashable {
    var fontScale: Double
    var density: String
    var readingFace: ReadingFace
    var typeface: Typeface
    var geistStyle: GeistStyle
    /// Kept to be safe: at full strength the text may be set heavier, which can re-wrap it.
    var textStrength: Double
    var showReasoningByDefault: Bool
    var showCosts: Bool
    var siteIcons: Bool
    var typeSize: DynamicTypeSize

    init(ui: UISettings, typeSize: DynamicTypeSize) {
        fontScale = ui.fontScale
        density = ui.density
        readingFace = ui.readingFace
        typeface = ui.typeface
        geistStyle = ui.geistStyle
        textStrength = ui.textStrength
        showReasoningByDefault = ui.showReasoningByDefault
        showCosts = ui.showCosts
        siteIcons = ui.siteIcons
        self.typeSize = typeSize
    }
}

/// A chat's measured row heights, kept with its session, so a chat opened again (or a row scrolled
/// back to) is laid out from what it measured, not from a guess.
final class RowHeights {
    nonisolated struct Entry {
        var width: CGFloat
        var height: CGFloat
        /// From the row's own report (rather than a measure taken as its cell was shown).
        var reported: Bool
        /// The words it was measured for (`signature`).
        var signature: Int
    }

    var entries: [String: Entry] = [:]
    var style: ThreadStyle? = nil

    /// What a message's height depends on, in one number: a reply that finished, failed or was
    /// retried since it was measured is measured again.
    nonisolated static func signature(_ m: Message) -> Int {
        var h = Hasher()
        h.combine(m.content.utf8.count)
        h.combine(m.reasoning?.utf8.count ?? 0)
        h.combine(m.status)
        h.combine(m.attachments?.count ?? 0)
        h.combine(m.error?.code)
        h.combine(m.usage == nil)
        h.combine(m.citations?.count ?? 0)
        return h.finalize()
    }
}

/// The thread, as UIKit: one collection view whose rows are the SwiftUI messages.
struct ChatThread: UIViewControllerRepresentable {
    let thread: ThreadContext
    /// Read here so a change of path reaches the controller, which reads the session itself.
    let path: [String]
    let actions: MessageActions
    let style: ThreadStyle
    let colorScheme: ColorScheme
    let density: CGFloat
    let reduceMotion: Bool

    func makeUIViewController(context: Context) -> ThreadViewController {
        ThreadViewController(thread: thread)
    }

    func updateUIViewController(_ vc: ThreadViewController, context: Context) {
        thread.actions = actions
        if thread.typeSize != style.typeSize { thread.typeSize = style.typeSize }
        if thread.colorScheme != colorScheme { thread.colorScheme = colorScheme }
        if thread.density != density { thread.density = density }
        vc.update(style: style, reduceMotion: reduceMotion)
    }
}

/// One message in its cell. A cell isn't under the chat's SwiftUI views, so everything a message
/// reads from around it is handed in here (InAppLinks reads AppModel, so it sits inside it).
struct MessageCellRoot: View {
    let id: String
    let thread: ThreadContext
    let report: (String, CGSize) -> Void

    var body: some View {
        let session = thread.session
        RowFrame {
            if let m = session.messages[id], let actions = thread.actions {
                MessageView(session: session, message: m, highlighted: thread.flashId == id, actions: actions)
                    .equatable()
                    .padding(.horizontal, Space.xl)
                    // Half the gap above and below, inside the cell, so the search wash (-8) and a
                    // card's shadow are never clipped.
                    .padding(.vertical, thread.density / 2)
                    // As wide as the cell whatever the row's own width, so its report is never
                    // taken for one made at another width.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { report(id, $0) }
            }
        }
        .opensLinksInApp()
        .tint(Color.qTint)
        .environment(\.replyColumnWidth, thread.columnWidth)
        .environment(\.dynamicTypeSize, thread.typeSize)
        .environment(\.colorScheme, thread.colorScheme)
        .environment(\.displayFace, session.app.settings.ui.titleFace)
        .environment(session.app)
        .ignoresSafeArea()
        .id(id)
    }
}

/// Lays its row out at the row's own height, from the top, whatever height the cell has for the
/// moment: a cell still at a guessed height shows the top of its message, clipped, never a message
/// squeezed or centred. Asked with no height (or none worth having) it answers the row's own.
nonisolated struct RowFrame: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return CGSize(width: proposal.width ?? 0, height: 0) }
        let natural = row.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let width = proposal.width ?? natural.width
        if let h = proposal.height, h > 0, h < 100_000 { return CGSize(width: width, height: h) }
        return CGSize(width: width, height: natural.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
