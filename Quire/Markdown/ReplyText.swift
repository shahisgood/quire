import SwiftUI
import UIKit

// A finished reply's running text, laid out by UIKit so it can be selected in place, as in Claude:
// press and hold a word and the selection starts there, handles and all, with Copy, Look Up,
// Share and Quote in Reply on its menu. SwiftUI's own text can only be copied whole.
//
// Everything that reads as running text (headings, paragraphs, lists, quotes, rules) is set as
// one text, so a selection runs on from paragraph to paragraph, through lists and past headings,
// to the end of the reply. Only what isn't text breaks it: a code block (which has its own copy
// button), a table, display math. Citation pills, quote bars and rules are drawn into the text by
// its layout manager. While a reply is still streaming, the SwiftUI text stays.

extension EnvironmentValues {
    /// The chat whose message box a passage selected in a reply is quoted into. The session
    /// itself rather than a closure, so it reads as unchanged from one redraw to the next.
    @Entry var quoteInReply: ChatSession? = nil
}

// MARK: - A reply as runs of text

enum ReplyRun {
    /// Blocks set together as one selectable text.
    case text([MDBlock])
    /// A block that stands on its own (code, a table, math), or a list or quote holding one.
    case block(MDBlock)
}

/// A finished reply, drawn as runs of selectable text between the blocks that stand alone.
struct ReplyFlow: View {
    let blocks: [MDBlock]
    /// Names this stretch of the reply for the caches: the message and its length, then where in it.
    let key: String
    let design: Face
    let ink: Double
    var quoted = false
    var spacing: CGFloat = Space.l

    var body: some View {
        let runs = ReplyDocument.runs(blocks)
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(runs.enumerated()), id: \.offset) { i, run in
                switch run {
                case .text(let b):
                    ReplyText(blocks: b, key: "\(key).\(i)", face: design, ink: ink, quoted: quoted)
                case .block(let b):
                    ReplyBlock(block: b, key: "\(key).\(i)", design: design, ink: ink, quoted: quoted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A block that can't join the text around it. A list or quote that holds one keeps its shape,
/// with its own text still selectable in runs.
private struct ReplyBlock: View {
    let block: MDBlock
    let key: String
    let design: Face
    let ink: Double
    let quoted: Bool
    @Environment(\.replyColumnWidth) private var column

    var body: some View {
        switch block {
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        ListMarker(ordered: ordered, number: start + n, checked: item.checked, design: design)
                        ReplyFlow(blocks: item.blocks, key: "\(key).\(n)", design: design, ink: ink,
                                  quoted: quoted, spacing: Space.s)
                            // A table in a list item is first laid out at the item's width, not the reply's.
                            .environment(\.replyColumnWidth, ListMarker.inner(column, ordered: ordered, checked: item.checked))
                    }
                }
            }
        case .quote(let inner):
            HStack(alignment: .top, spacing: Space.m) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.qAccent.opacity(0.5)).frame(width: 3)
                ReplyFlow(blocks: inner, key: "\(key).q", design: design, ink: ink, quoted: true, spacing: Space.m)
                    .environment(\.replyColumnWidth, max(0, column - 3 - Space.m))
            }
            .fixedSize(horizontal: false, vertical: true)
        default:
            MarkdownBlockView(block: block, design: design, caret: false, ink: ink)
                .equatable()
        }
    }
}

/// One run of text, selectable as a whole.
struct ReplyText: View {
    let blocks: [MDBlock]
    let key: String
    let face: Face
    let ink: Double
    var quoted = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let category = TextMetrics.category(typeSize)
        // How many of its sites' icons have come: reading them is what redraws the pills as more
        // arrive. -1 with site icons off.
        let favicons = Favicons.shared
        var icons = -1
        if favicons.enabled {
            icons = 0
            for host in ReplyDocument.hosts(blocks, key: key) where favicons.icon(host) != nil { icons += 1 }
        }
        let first = ReplyDocument.firstBaseline(blocks, face: face, category: category)
        return ReplyTextView(blocks: blocks, key: key, face: face, ink: ink, quoted: quoted,
                             category: category, icons: icons)
            .fixedSize(horizontal: false, vertical: true)
            // The text view reaches out round its words, so that a handle beside them is drawn
            // whole and answers a finger. Its place in the reply is its words' alone.
            .padding(EdgeInsets(top: -ReplyUITextView.reach.top, leading: -ReplyUITextView.reach.left,
                                bottom: -ReplyUITextView.reach.bottom, trailing: -ReplyUITextView.reach.right))
            // Sits on its first baseline like the SwiftUI text it stands in for, so a list's
            // marker lines up with the first line of its item.
            .alignmentGuide(.firstTextBaseline) { _ in first }
    }
}

// MARK: - The text view

private struct ReplyTextView: UIViewRepresentable {
    let blocks: [MDBlock]
    let key: String
    let face: Face
    let ink: Double
    let quoted: Bool
    let category: UIContentSizeCategory
    let icons: Int
    @Environment(\.openURL) private var openURL
    @Environment(\.quoteInReply) private var quoteInReply

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ReplyUITextView {
        let tv = ReplyUITextView.make()
        tv.delegate = context.coordinator
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        // The thread answers a tap on the status bar, not each run of text in it (with more than
        // one scroll view asking, the tap goes nowhere).
        tv.scrollsToTop = false
        tv.contentInsetAdjustmentBehavior = .never
        tv.backgroundColor = .clear
        tv.textContainerInset = ReplyUITextView.reach
        tv.dataDetectorTypes = []
        // Links are coloured in the text itself (a pill's site name isn't the accent).
        tv.linkTextAttributes = [:]
        // A drag across selected words scrolls the chat rather than picking the words up.
        tv.textDragInteraction?.isEnabled = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.adjustsFontForContentSizeCategory = false
        return tv
    }

    func updateUIView(_ tv: ReplyUITextView, context: Context) {
        let c = context.coordinator
        c.openURL = openURL
        c.quoteInReply = quoteInReply
        let env = context.environment
        let style = ReplyStyle(face: face, category: category.rawValue, quoted: quoted,
                               ink: Color.qInkStrong.opacity(ink).resolve(in: env),
                               strong: Color.qInkStrong.resolve(in: env),
                               soft: Color.qInk2.resolve(in: env),
                               accent: Color.qAccent.resolve(in: env),
                               codeBackground: Color.qAccentSoft.resolve(in: env),
                               rule: Color.qRule.resolve(in: env),
                               pillFill: Color.qInk.opacity(0.075).resolve(in: env),
                               theme: ThemeStore.shared.theme, code: ThemeStore.shared.code, icons: icons)
        let cacheKey = ReplyDocument.CacheKey(key: key, style: style)
        // Set again only when something it's made from changes: setting it clears whatever is
        // selected, and another reply streaming redraws this one often.
        guard cacheKey != c.current else { return }
        let built = ReplyDocument.built(blocks, for: cacheKey)
        // The same words newly drawn (a site's icon came): what was selected stays selected.
        let kept = c.built?.text.string == built.text.string ? tv.selectedRange : nil
        c.current = cacheKey
        c.built = built
        tv.tintColor = UIColor(Color(style.accent))
        tv.attributedText = built.text
        if let kept, kept.length > 0, NSMaxRange(kept) <= built.text.length { tv.selectedRange = kept }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: ReplyUITextView, context: Context) -> CGSize? {
        // Asked before the text has been set (a row measured as it's first shown): set it now, so
        // the answer is the text's height and never the empty view's.
        if context.coordinator.built == nil { updateUIView(tv, context: context) }
        let width = proposal.width ?? (tv.bounds.width > 0 ? tv.bounds.width : 320)
        guard width.isFinite, width > 0, let built = context.coordinator.built else { return nil }
        // Heights are kept with the text, so a reply scrolled past again isn't measured again.
        if let h = built.heights[width] { return CGSize(width: width, height: h) }
        let h = ceil(tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        built.heights[width] = h
        return CGSize(width: width, height: h)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        fileprivate var current: ReplyDocument.CacheKey? = nil
        fileprivate var built: ReplyDocument.Built? = nil
        var openURL: OpenURLAction? = nil
        weak var quoteInReply: ChatSession? = nil

        /// Noted for the thread, which carries a selection on as it scrolls under a finger.
        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? ReplyUITextView)?.selectionChanged()
        }

        /// Links open the way every other link in Quire does (in Safari inside the app).
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            if case .link(let url) = textItem.content, let openURL {
                return UIAction { _ in openURL(url) }
            }
            return defaultAction
        }

        /// The selection's menu leads with Quote in Reply.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let session = quoteInReply, range.length > 0, NSMaxRange(range) <= textView.attributedText.length else { return nil }
            let passage = ReplyDocument.plain(textView.attributedText, range: range)
            guard !passage.isEmpty else { return nil }
            let quote = UIAction(title: "Quote in Reply", image: UIImage(systemName: "text.quote")) { [weak textView, weak session] _ in
                textView?.resignFirstResponder()
                Haptics.tap()
                // The quote opens the message box, in the box's own animation.
                withAnimation(ComposerView.focusAnimation(reduceMotion: UIAccessibility.isReduceMotionEnabled)) {
                    session?.quote = passage
                }
            }
            return UIMenu(children: [quote] + suggestedActions)
        }
    }
}

/// The text view: TextKit 1, with a layout manager that draws pills, quote bars and rules under
/// the text. A selection is let go of once the text view is (a tap elsewhere, another passage
/// selected), so tapping back on it later doesn't bring the old selection back.
final class ReplyUITextView: UITextView {
    /// The text's storage, which the text view doesn't keep hold of itself.
    private var storage: NSTextStorage? = nil

    static func make() -> ReplyUITextView {
        let storage = NSTextStorage()
        let layout = ReplyLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let tv = ReplyUITextView(frame: .zero, textContainer: container)
        tv.storage = storage
        return tv
    }

    /// The run of text that last took the first responder, to hold a selection: the thread's
    /// swipe down leaves it alone.
    static weak var holder: ReplyUITextView? = nil

    /// How far the view reaches past its words on each side. A selection's handles stand in that
    /// room: at the start of a line, half of one is in the margin, and the last line's hangs below
    /// it. In a view cut to the words, those were drawn cut off, and a finger on them touched
    /// nothing.
    static let reach = UIEdgeInsets(top: 22, left: 20, bottom: 26, right: 20)

    /// Where the words are, in the view's own coordinates.
    var words: CGRect { bounds.inset(by: textContainerInset) }

    /// The room round the words is the page's own (another block's words, a button) until a handle
    /// stands in it.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if words.contains(point) { return true }
        guard bounds.contains(point), isFirstResponder, selectedRange.length > 0, let range = selectedTextRange else { return false }
        return [range.start, range.end].contains { caretRect(for: $0).insetBy(dx: -22, dy: -26).contains(point) }
    }

    override func becomeFirstResponder() -> Bool {
        let done = super.becomeFirstResponder()
        if done { Self.holder = self }
        return done
    }

    override func resignFirstResponder() -> Bool {
        let done = super.resignFirstResponder()
        if done, selectedRange.length > 0 {
            selectedRange = NSRange(location: 0, length: 0)
            selectionChanged()
        }
        return done
    }

    /// Copies the words as they read: a pill as its site's name, a list item with its marker.
    override func copy(_ sender: Any?) {
        let r = selectedRange
        guard r.length > 0, NSMaxRange(r) <= attributedText.length else { return }
        UIPasteboard.general.string = ReplyDocument.plain(attributedText, range: r)
    }

    // MARK: The selection as it moves

    /// When the selection last changed, and which of its ends moved, for the thread to carry the
    /// selection on as it scrolls under a finger that holds a handle near its edge.
    private(set) var selectionChangedAt: CFTimeInterval = 0
    private(set) var movingStart = false
    private var lastSelection = NSRange(location: 0, length: 0)

    func selectionChanged() {
        let now = selectedRange
        if now.length > 0, lastSelection.length > 0 {
            if now.location != lastSelection.location, NSMaxRange(now) == NSMaxRange(lastSelection) {
                movingStart = true
            } else if now.location == lastSelection.location, NSMaxRange(now) != NSMaxRange(lastSelection) {
                movingStart = false
            }
        } else if now.length > 0 {
            movingStart = false
        }
        lastSelection = now
        selectionChangedAt = CACurrentMediaTime()
        var above = superview
        while let v = above, !(v is MessageCell) { above = v.superview }
        (above as? MessageCell)?.controller?.selectionMoved(in: self)
    }

    /// The selection a finger makes by holding a word and moving on without lifting: from that word
    /// to the one now under the finger, a word at a time, whichever way it went.
    func range(from word: UITextRange, to at: UITextPosition) -> UITextRange? {
        if compare(at, to: word.end) == .orderedDescending {
            let end = tokenizer.rangeEnclosingPosition(at, with: .word, inDirection: .storage(.backward))?.end ?? at
            return textRange(from: word.start, to: end)
        }
        if compare(at, to: word.start) == .orderedAscending {
            let start = tokenizer.rangeEnclosingPosition(at, with: .word, inDirection: .storage(.forward))?.start ?? at
            return textRange(from: start, to: word.end)
        }
        return word
    }

    // MARK: The selection as drawn

    /// The highlight, and the handles drawn from it, kept to the lines' own height. TextKit counts
    /// the gap after a paragraph into its last line, and the room above a heading into its first,
    /// so a selection ending at a paragraph's end ran its highlight and its handle's stem down
    /// into the empty space below.
    override func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        super.selectionRects(for: range).map { r in
            // (The two ends come as rects with no width of their own, one line each.)
            let tight = linesOnly(r.rect, one: r.rect.width < 1)
            return tight == r.rect ? r : TrimmedSelectionRect(r, rect: tight)
        }
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        linesOnly(super.caretRect(for: position), one: true)
    }

    /// `r` cut down to the used part of the lines at its top and bottom: never into the space a
    /// paragraph leaves after its last line, or above its first. `one`: it stands on a single line,
    /// so its foot is that line's, even where the gap below belongs to the paragraph after.
    private func linesOnly(_ r: CGRect, one: Bool = false) -> CGRect {
        guard !r.isNull, !r.isInfinite, r.height > 2, layoutManager.numberOfGlyphs > 0 else { return r }
        let inset = textContainerInset
        let x = r.midX - inset.left
        let topGlyph = layoutManager.glyphIndex(for: CGPoint(x: x, y: r.minY - inset.top + 0.5), in: textContainer)
        let bottomGlyph = one ? topGlyph : layoutManager.glyphIndex(for: CGPoint(x: x, y: r.maxY - inset.top - 0.5), in: textContainer)
        let topUsed = layoutManager.lineFragmentUsedRect(forGlyphAt: topGlyph, effectiveRange: nil)
        let bottomUsed = layoutManager.lineFragmentUsedRect(forGlyphAt: bottomGlyph, effectiveRange: nil)
        let top = max(r.minY, topUsed.minY + inset.top)
        let bottom = min(r.maxY, bottomUsed.maxY + inset.top)
        guard bottom - top > 2 else { return r }
        return CGRect(x: r.minX, y: top, width: r.width, height: bottom - top)
    }
}

/// A selection rect with its height cut to the lines (see `ReplyUITextView.linesOnly`), and
/// otherwise just as UIKit gave it.
private final class TrimmedSelectionRect: UITextSelectionRect {
    private let base: UITextSelectionRect
    private let trimmed: CGRect

    init(_ base: UITextSelectionRect, rect: CGRect) {
        self.base = base
        self.trimmed = rect
        super.init()
    }

    override var rect: CGRect { trimmed }
    override var writingDirection: NSWritingDirection { base.writingDirection }
    override var containsStart: Bool { base.containsStart }
    override var containsEnd: Bool { base.containsEnd }
    override var isVertical: Bool { base.isVertical }
}

// MARK: - Drawn into the text

extension NSAttributedString.Key {
    /// A citation pill: its capsule and site icon are drawn under its text.
    nonisolated static let replyPill = NSAttributedString.Key("QuireReplyPill")
    /// Quoted text: the bars down its left.
    nonisolated static let replyQuote = NSAttributedString.Key("QuireReplyQuote")
    /// A horizontal rule, across the whole width.
    nonisolated static let replyRule = NSAttributedString.Key("QuireReplyRule")
    /// A task's box, ticked or not (copied as [x] or [ ]).
    nonisolated static let replyTask = NSAttributedString.Key("QuireReplyTask")
}

nonisolated final class PillMark: NSObject {
    let icon: UIImage?
    let fill: UIColor

    init(icon: UIImage?, fill: UIColor) {
        self.icon = icon
        self.fill = fill
    }
}

/// One per quote, shared by its paragraphs, so its bar runs unbroken from first line to last.
nonisolated final class QuoteMark: NSObject {
    /// Where each bar sits, outermost first.
    let bars: [CGFloat]
    let color: UIColor

    init(bars: [CGFloat], color: UIColor) {
        self.bars = bars
        self.color = color
    }
}

nonisolated final class ReplyLayoutManager: NSLayoutManager {
    /// A rectangle with its ends fully rounded (a capsule, or a bar), never more than it can take.
    private static func rounded(_ r: CGRect) -> CGPath {
        let radius = max(0, min(r.width, r.height) / 2 - 0.01)
        return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first,
              let ctx = UIGraphicsGetCurrentContext() else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard chars.length > 0 else { return }

        storage.enumerateAttribute(.replyQuote, in: chars) { value, range, _ in
            guard let mark = value as? QuoteMark else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var top = CGFloat.greatestFiniteMagnitude
            var bottom: CGFloat = 0
            enumerateLineFragments(forGlyphRange: glyphs) { rect, used, _, _, _ in
                top = min(top, rect.minY)
                bottom = max(bottom, used.maxY)
            }
            guard bottom > top else { return }
            ctx.setFillColor(mark.color.cgColor)
            for x in mark.bars {
                let r = CGRect(x: origin.x + x, y: origin.y + top, width: 3, height: bottom - top)
                ctx.addPath(Self.rounded(r))
                ctx.fillPath()
            }
        }

        storage.enumerateAttribute(.replyRule, in: chars) { value, range, _ in
            guard let color = value as? UIColor else { return }
            let glyph = glyphRange(forCharacterRange: range, actualCharacterRange: nil).location
            let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: origin.x + line.minX, y: origin.y + used.midY - 0.5, width: line.width, height: 1))
        }

        storage.enumerateAttribute(.replyPill, in: chars) { value, range, _ in
            guard let pill = value as? PillMark else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
            let ascender = font?.ascender ?? 10
            let descender = font?.descender ?? -3
            let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let baseline = line.minY + location(forGlyphAt: glyphs.location).y
            let box = boundingRect(forGlyphRange: glyphs, in: container)
            let capsule = CGRect(x: origin.x + box.minX, y: origin.y + baseline - ascender - 1.5,
                                 width: box.width, height: ascender - descender + 3)
            ctx.setFillColor(pill.fill.cgColor)
            ctx.addPath(Self.rounded(capsule))
            ctx.fillPath()
            // The two figure spaces after the opening space are the icon's room.
            if let icon = pill.icon, range.length > 3 {
                let slotGlyphs = glyphRange(forCharacterRange: NSRange(location: range.location + 1, length: 2), actualCharacterRange: nil)
                let slot = boundingRect(forGlyphRange: slotGlyphs, in: container)
                let side = min(slot.width, capsule.height - 5)
                guard side > 0 else { return }
                icon.draw(in: CGRect(x: origin.x + slot.midX - side / 2, y: capsule.midY - side / 2, width: side, height: side))
            }
        }
    }
}

// MARK: - Making the text

/// What a run of text is drawn with: the face at the reading size, and the theme's inks.
struct ReplyStyle: Hashable {
    var face: Face
    var category: String
    var quoted: Bool
    var ink: Color.Resolved
    var strong: Color.Resolved
    var soft: Color.Resolved
    var accent: Color.Resolved
    var codeBackground: Color.Resolved
    var rule: Color.Resolved
    var pillFill: Color.Resolved
    var theme: AppTheme
    var code: Face
    /// How many site icons had come (-1: icons off).
    var icons: Int
}

enum ReplyDocument {
    struct CacheKey: Hashable {
        var key: String
        var style: ReplyStyle
    }

    /// A run's text, with its heights at the widths it's been measured at.
    final class Built {
        let text: NSAttributedString
        var heights: [CGFloat: CGFloat] = [:]
        init(text: NSAttributedString) { self.text = text }
    }

    private static var cache: [CacheKey: Built] = [:]
    private static var hostCache: [String: [String]] = [:]

    // MARK: Runs

    /// How much text one run holds before the next block starts another. One text view taller
    /// than the largest layer the GPU will draw can come out blank, so a very long reply is set as
    /// a few runs, each ending at a block's end.
    private static let runLimit = 12_000

    static func runs(_ blocks: [MDBlock]) -> [ReplyRun] {
        var out: [ReplyRun] = []
        var text: [MDBlock] = []
        var size = 0
        for b in blocks {
            if flows(b) {
                let n = length(b)
                if !text.isEmpty, size + n > runLimit {
                    out.append(.text(text))
                    text = []
                    size = 0
                }
                text.append(b)
                size += n
            } else {
                if !text.isEmpty { out.append(.text(text)) }
                text = []
                size = 0
                out.append(.block(b))
            }
        }
        if !text.isEmpty { out.append(.text(text)) }
        return out
    }

    nonisolated private static func length(_ b: MDBlock) -> Int {
        switch b {
        case .heading(_, let t), .paragraph(let t): return t.utf8.count
        case .quote(let inner): return inner.reduce(0) { $0 + length($1) }
        case .list(_, _, let items): return items.reduce(0) { sum, item in item.blocks.reduce(sum) { $0 + length($1) } }
        default: return 1
        }
    }

    /// Whether a block reads as running text, all the way down.
    nonisolated static func flows(_ b: MDBlock) -> Bool {
        switch b {
        case .heading, .paragraph, .rule: return true
        case .quote(let inner): return inner.allSatisfy(flows)
        case .list(_, _, let items): return items.allSatisfy { $0.blocks.allSatisfy(flows) }
        case .code, .math, .table: return false
        }
    }

    static func built(_ blocks: [MDBlock], for key: CacheKey) -> Built {
        if let hit = cache[key] { return hit }
        if cache.count > 400 { cache.removeAll(keepingCapacity: true) }
        let made = Built(text: ReplyBuilder(style: key.style).build(blocks))
        cache[key] = made
        return made
    }

    /// The sites a run cites, for their icons.
    static func hosts(_ blocks: [MDBlock], key: String) -> [String] {
        if let hit = hostCache[key] { return hit }
        if hostCache.count > 1000 { hostCache.removeAll(keepingCapacity: true) }
        var out: [String] = []
        func scan(_ source: String) {
            let a = Inline.attributed(source)
            for run in a.runs {
                guard let url = run.link, let host = Site.host(url), !out.contains(host) else { continue }
                if Site.isCitation(String(a[run.range].characters), host: host) { out.append(host) }
            }
        }
        func walk(_ blocks: [MDBlock]) {
            for b in blocks {
                switch b {
                case .heading(_, let t), .paragraph(let t): scan(t)
                case .quote(let inner): walk(inner)
                case .list(_, _, let items): items.forEach { walk($0.blocks) }
                default: break
                }
            }
        }
        walk(blocks)
        hostCache[key] = out
        return out
    }

    /// Where the first line's baseline sits, from the top of the run.
    static func firstBaseline(_ blocks: [MDBlock], face: Face, category: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        var style: UIFont.TextStyle = .body
        if case .heading(let level, _)? = blocks.first { style = ReplyBuilder.headingStyle(level) }
        return ReplyFonts.font(face, style: style, traits: traits).ascender
    }

    /// A stretch of the text as plain words: a pill is its site's name, a task its box.
    static func plain(_ text: NSAttributedString, range: NSRange) -> String {
        let sub = text.attributedSubstring(from: range)
        var raw = ""
        sub.enumerateAttribute(.replyTask, in: NSRange(location: 0, length: sub.length)) { value, r, _ in
            if let done = value as? Bool {
                raw += done ? "[x]" : "[ ]"
            } else {
                raw += (sub.string as NSString).substring(with: r)
            }
        }
        let cleaned = raw
            .replacingOccurrences(of: "\u{2007}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
        let lines = cleaned.components(separatedBy: "\n").map { line -> String in
            var l = Substring(line)
            while l.first == " " { l = l.dropFirst() }
            return String(l)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Sets a run of blocks as one attributed text: each block a paragraph (a list item, its marker
/// on a tab), with the room between them that the SwiftUI layout gives.
private struct ReplyBuilder {
    let style: ReplyStyle
    let traits: UITraitCollection
    let body: UIFont
    let ink: UIColor
    let strong: UIColor
    let soft: UIColor
    let accent: UIColor
    let codeBackground: UIColor
    let pillFill: UIColor

    init(style: ReplyStyle) {
        self.style = style
        traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(rawValue: style.category))
        body = ReplyFonts.font(style.face, style: .body, traits: traits)
        ink = UIColor(Color(style.quoted ? style.soft : style.ink))
        strong = UIColor(Color(style.strong))
        soft = UIColor(Color(style.soft))
        accent = UIColor(Color(style.accent))
        codeBackground = UIColor(Color(style.codeBackground))
        pillFill = UIColor(Color(style.pillFill))
    }

    static func headingStyle(_ level: Int) -> UIFont.TextStyle {
        switch level {
        case 1: .title2
        case 2: .title3
        case 3: .headline
        default: .subheadline
        }
    }

    private final class Para {
        let text: NSMutableAttributedString
        let style: NSMutableParagraphStyle
        let gapBefore: CGFloat
        let quote: QuoteMark?
        init(text: NSMutableAttributedString, style: NSMutableParagraphStyle, gapBefore: CGFloat, quote: QuoteMark?) {
            self.text = text
            self.style = style
            self.gapBefore = gapBefore
            self.quote = quote
        }
    }

    /// Where a list item's marker goes, handed to the first paragraph of the item.
    private struct Marker {
        let text: NSAttributedString
        let tabs: [NSTextTab]
        let listIndent: CGFloat
    }

    func build(_ blocks: [MDBlock]) -> NSAttributedString {
        var paras: [Para] = []
        emit(blocks, into: &paras, indent: 0, quote: nil, ink: ink, firstGap: 0, gap: Space.l, marker: nil)
        let out = NSMutableAttributedString()
        for (i, p) in paras.enumerated() {
            p.style.paragraphSpacing = i + 1 < paras.count ? paras[i + 1].gapBefore : 0
            let piece = NSMutableAttributedString(attributedString: p.text)
            if i + 1 < paras.count {
                let lastAttrs = piece.length > 0 ? piece.attributes(at: piece.length - 1, effectiveRange: nil) : [.font: body]
                var nl = lastAttrs
                nl[.link] = nil
                nl[.replyPill] = nil
                nl[.replyRule] = nil
                nl[.replyTask] = nil
                nl[.attachment] = nil
                nl[.backgroundColor] = nil
                piece.append(NSAttributedString(string: "\n", attributes: nl))
            }
            let whole = NSRange(location: 0, length: piece.length)
            piece.addAttribute(.paragraphStyle, value: p.style.copy(), range: whole)
            if let q = p.quote { piece.addAttribute(.replyQuote, value: q, range: whole) }
            out.append(piece)
        }
        return out
    }

    private func emit(_ blocks: [MDBlock], into paras: inout [Para], indent: CGFloat, quote: QuoteMark?, ink: UIColor,
                      firstGap: CGFloat, gap: CGFloat, marker: Marker?) {
        var marker = marker
        for (i, block) in blocks.enumerated() {
            let gapBefore = i == 0 ? firstGap : gap
            switch block {
            case .heading(let level, let text):
                let font = ReplyFonts.font(style.face, style: Self.headingStyle(level), traits: traits)
                let s = paragraphStyle(indent: indent, lineSpacing: 0, marker: marker)
                s.paragraphSpacingBefore = level <= 2 ? 10 : 4
                let t = withMarker(&marker, inline(text, font: font, weight: level <= 2 ? .bold : .semibold, ink: strong))
                paras.append(Para(text: t, style: s, gapBefore: gapBefore, quote: quote))

            case .paragraph(let text):
                let s = paragraphStyle(indent: indent, lineSpacing: 5, marker: marker)
                let t = withMarker(&marker, inline(text, font: body, weight: .regular, ink: ink))
                paras.append(Para(text: t, style: s, gapBefore: gapBefore, quote: quote))

            case .rule:
                let s = paragraphStyle(indent: indent, lineSpacing: 0, marker: nil)
                s.paragraphSpacingBefore = Space.xs
                let font = UIFont.systemFont(ofSize: 9)
                let t = NSMutableAttributedString(string: "\u{00A0}", attributes: [
                    .font: font, .foregroundColor: ink, .replyRule: UIColor(Color(style.rule)),
                ])
                paras.append(Para(text: t, style: s, gapBefore: gapBefore + Space.xs, quote: quote))

            case .quote(let inner):
                let mark = QuoteMark(bars: (quote?.bars ?? []) + [indent], color: accent.withAlphaComponent(0.5))
                emit(inner, into: &paras, indent: indent + 3 + Space.m, quote: mark, ink: soft,
                     firstGap: gapBefore, gap: Space.m, marker: marker)
                marker = nil

            case .list(let ordered, let start, let items):
                let column = markerColumn(ordered: ordered, last: start + items.count - 1, tasks: items.contains { $0.checked != nil })
                let textIndent = indent + column + Space.s
                // A list that opens an item: the item's own marker gets a line of its own.
                var listGap = gapBefore
                if marker != nil {
                    let s = paragraphStyle(indent: indent, lineSpacing: 5, marker: marker)
                    paras.append(Para(text: withMarker(&marker, NSMutableAttributedString()), style: s, gapBefore: gapBefore, quote: quote))
                    listGap = Space.s
                }
                for (n, item) in items.enumerated() {
                    let m = makeMarker(ordered: ordered, number: start + n, checked: item.checked,
                                       indent: indent, column: column, textIndent: textIndent)
                    let itemGap = n == 0 ? listGap : Space.s
                    if item.blocks.isEmpty {
                        let s = paragraphStyle(indent: textIndent, lineSpacing: 5, marker: m)
                        var held: Marker? = m
                        paras.append(Para(text: withMarker(&held, NSMutableAttributedString()), style: s, gapBefore: itemGap, quote: quote))
                    } else {
                        emit(item.blocks, into: &paras, indent: textIndent, quote: quote, ink: ink,
                             firstGap: itemGap, gap: Space.s, marker: m)
                    }
                }

            case .code, .math, .table:
                // Never in a run (see `ReplyDocument.flows`).
                break
            }
        }
    }

    private func paragraphStyle(indent: CGFloat, lineSpacing: CGFloat, marker: Marker?) -> NSMutableParagraphStyle {
        let s = NSMutableParagraphStyle()
        s.lineSpacing = lineSpacing
        s.headIndent = indent
        s.firstLineHeadIndent = marker?.listIndent ?? indent
        if let marker { s.tabStops = marker.tabs }
        s.defaultTabInterval = 0
        return s
    }

    /// The marker goes at the start of the item's first paragraph only.
    private func withMarker(_ marker: inout Marker?, _ text: NSMutableAttributedString) -> NSMutableAttributedString {
        guard let m = marker else { return text }
        marker = nil
        let out = NSMutableAttributedString(attributedString: m.text)
        out.append(text)
        return out
    }

    /// The marker's column, as wide as SwiftUI gives it: numbers right-aligned in at least 22
    /// points, bullets and boxes centred in 12 (a box takes the width of its symbol).
    private func markerColumn(ordered: Bool, last: Int, tasks: Bool) -> CGFloat {
        if tasks { return max(12, ceil(body.pointSize * 1.05)) }
        guard ordered else { return 12 }
        let width = ("\(last)." as NSString).size(withAttributes: [.font: body]).width
        return max(22, ceil(width))
    }

    private func makeMarker(ordered: Bool, number: Int, checked: Bool?, indent: CGFloat, column: CGFloat, textIndent: CGFloat) -> Marker {
        let attrs: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: soft]
        let text = NSMutableAttributedString(string: "\t", attributes: attrs)
        var tabs: [NSTextTab]
        if let checked {
            let symbol = UIImage(systemName: checked ? "checkmark.square.fill" : "square",
                                 withConfiguration: UIImage.SymbolConfiguration(font: body))?
                .withTintColor(checked ? accent : soft, renderingMode: .alwaysOriginal)
            let attachment = NSTextAttachment()
            attachment.image = symbol
            if let size = symbol?.size {
                attachment.bounds = CGRect(x: 0, y: body.descender * 0.6, width: size.width, height: size.height)
            }
            let box = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
            box.addAttributes([.replyTask: checked, .font: body], range: NSRange(location: 0, length: box.length))
            text.append(box)
            tabs = [NSTextTab(textAlignment: .center, location: indent + column / 2)]
        } else if ordered {
            text.append(NSAttributedString(string: "\(number).", attributes: attrs))
            tabs = [NSTextTab(textAlignment: .right, location: indent + column)]
        } else {
            text.append(NSAttributedString(string: "•", attributes: attrs))
            tabs = [NSTextTab(textAlignment: .center, location: indent + column / 2)]
        }
        text.append(NSAttributedString(string: "\t", attributes: attrs))
        tabs.append(NSTextTab(textAlignment: .left, location: textIndent))
        return Marker(text: text, tabs: tabs, listIndent: indent)
    }

    // MARK: Inline

    /// Inline Markdown, as read for SwiftUI, set in UIKit's terms: bold in the strongest ink,
    /// code in the code face on its tint, links in the accent, citations as pills.
    private func inline(_ source: String, font: UIFont, weight: UIFont.Weight, ink: UIColor) -> NSMutableAttributedString {
        let a = Inline.attributed(source)
        let runs = Array(a.runs)
        let out = NSMutableAttributedString()
        var k = 0
        while k < runs.count {
            let run = runs[k]
            if let url = run.link {
                // The whole link: bold or code inside it splits it into several runs.
                var end = k
                var label = String(a[run.range].characters)
                while end + 1 < runs.count, runs[end + 1].link == url {
                    end += 1
                    label += String(a[runs[end].range].characters)
                }
                if let host = Site.host(url), Site.isCitation(label, host: host) {
                    out.append(pill(host: host, url: url))
                    k = end + 1
                    continue
                }
            }
            out.append(styledRun(String(a[run.range].characters), intent: run.inlinePresentationIntent ?? [],
                                 link: run.link, font: font, weight: weight, ink: ink))
            k += 1
        }
        return out
    }

    private func styledRun(_ text: String, intent: InlinePresentationIntent, link: URL?, font: UIFont,
                           weight: UIFont.Weight, ink: UIColor) -> NSAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: ink]
        // A line break inside a paragraph stays a line break, not a new paragraph (which would
        // take a paragraph's gap, and in a list item start again at the marker).
        let text = text.contains("\n") ? text.replacingOccurrences(of: "\n", with: "\u{2028}") : text
        if intent.contains(.code) {
            attrs[.font] = ReplyFonts.codeFont(traits: traits)
            attrs[.backgroundColor] = codeBackground
        } else {
            let bold = intent.contains(.stronglyEmphasized)
            let s = ReplyFonts.styled(font, weight: bold ? .bold : weight, italic: intent.contains(.emphasized))
            attrs[.font] = s.font
            if s.slant != 0 { attrs[.obliqueness] = s.slant }
            // Bold reads by colour as well as weight, as in the SwiftUI text.
            if bold { attrs[.foregroundColor] = strong }
            if s.fakeBold {
                attrs[.strokeWidth] = -2.5
                attrs[.strokeColor] = bold ? strong : ink
            }
        }
        if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link {
            attrs[.link] = link
            attrs[.foregroundColor] = accent
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.underlineColor] = accent.withAlphaComponent(0.4)
        }
        return NSAttributedString(string: text, attributes: attrs)
    }

    /// The site's name between narrow no-break spaces, with room at the start for its icon, so a
    /// pill never breaks across a line. Tapping anywhere on it opens the source.
    private func pill(host: String, url: URL) -> NSAttributedString {
        let icons = style.icons >= 0
        let name = Site.name(host).replacingOccurrences(of: " ", with: "\u{00A0}")
        let open = icons ? "\u{202F}\u{2007}\u{2007}\u{202F}" : "\u{202F}\u{202F}"
        let font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13, weight: .medium), compatibleWith: traits)
        var icon: UIImage? = nil
        if icons {
            icon = Favicons.shared.icon(host)
                ?? UIImage(systemName: "globe")?.withTintColor(soft, renderingMode: .alwaysOriginal)
        }
        return NSAttributedString(string: open + name + "\u{202F}\u{202F}", attributes: [
            .font: font,
            .foregroundColor: soft,
            .link: url,
            .replyPill: PillMark(icon: icon, fill: pillFill),
        ])
    }
}

/// The reply's faces in UIKit, matched to what SwiftUI draws: the reading face at a text style,
/// following the reply size, with bold, italic and code within it.
enum ReplyFonts {
    private static var styledCache: [String: (font: UIFont, fakeBold: Bool, slant: CGFloat)] = [:]
    private static var codeCache: [String: UIFont] = [:]

    /// The face, upright and regular, at a text style's size for the reply size.
    static func font(_ face: Face, style: UIFont.TextStyle, traits: UITraitCollection) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: style)
        if let name = face.postScript {
            let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
            if let custom = UIFont(name: name, size: size) {
                return metrics.scaledFont(for: custom, compatibleWith: traits)
            }
        }
        let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        let design: UIFontDescriptor.SystemDesign
        switch face.design {
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        default: design = .default
        }
        let d = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        return UIFont(descriptor: d, size: base.pointSize)
    }

    /// The face at a weight, upright or italic: the family's own cut where it has one (Geist and
    /// Allo come in several), otherwise drawn heavier or slanted, as SwiftUI would show it.
    static func styled(_ font: UIFont, weight: UIFont.Weight, italic: Bool) -> (font: UIFont, fakeBold: Bool, slant: CGFloat) {
        guard weight != .regular || italic else { return (font, false, 0) }
        let key = "\(font.fontName)|\(font.pointSize)|\(weight.rawValue)|\(italic)"
        if let hit = styledCache[key] { return hit }
        let system = font.familyName.hasPrefix(".")
        var d: UIFontDescriptor = system
            ? font.fontDescriptor
            : UIFontDescriptor(fontAttributes: [.family: font.familyName])
        if weight != .regular {
            d = d.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        }
        if italic, let i = d.withSymbolicTraits(d.symbolicTraits.union(.traitItalic)) { d = i }
        let made = UIFont(descriptor: d, size: font.pointSize)
        let gotItalic = made.fontDescriptor.symbolicTraits.contains(.traitItalic)
        let traitsDict = made.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let gotWeight = (traitsDict?[.weight] as? CGFloat) ?? (made.fontDescriptor.symbolicTraits.contains(.traitBold) ? UIFont.Weight.bold.rawValue : 0)
        let fakeBold = weight.rawValue >= UIFont.Weight.semibold.rawValue && gotWeight < weight.rawValue - 0.15
        let result = (font: made, fakeBold: fakeBold, slant: italic && !gotItalic ? CGFloat(0.18) : 0)
        if styledCache.count > 200 { styledCache.removeAll(keepingCapacity: true) }
        styledCache[key] = result
        return result
    }

    static func codeFont(traits: UITraitCollection) -> UIFont {
        let key = "\(traits.preferredContentSizeCategory.rawValue)|\(ThemeStore.shared.code.rawValue)"
        if let hit = codeCache[key] { return hit }
        let size = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        let metrics = UIFontMetrics(forTextStyle: .callout)
        let font: UIFont
        if ThemeStore.shared.code == .geistMono, let name = Face.geistMono.postScript, let f = UIFont(name: name, size: size) {
            font = metrics.scaledFont(for: f, compatibleWith: traits)
        } else {
            font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: size, weight: .regular), compatibleWith: traits)
        }
        codeCache[key] = font
        return font
    }
}
