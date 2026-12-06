import SwiftUI
import UIKit

extension EnvironmentValues {
    /// The width of the thread's message column, for a table to lay itself out with before it has
    /// measured itself. Zero outside the thread.
    @Entry var replyColumnWidth: CGFloat = 0
}

/// Renders parsed Markdown with native text. Inline formatting goes through `AttributedString`, so
/// links open in Safari and nothing needs a web view. While a reply streams, `caret` draws Quire's
/// accent cursor at the end of the text, the same mark as the app icon.
struct MarkdownView: View {
    let blocks: [MDBlock]
    var design: Face = .newYork
    var caret = false
    var compact = false
    /// For a whole reply: blocks are built as they scroll near, each on its own layer. A very long
    /// reply drawn as one stack could outgrow the largest layer the GPU will draw, and everything
    /// past that point rendered as a blank black area.
    var lazy = false

    var body: some View {
        Group {
            if lazy {
                LazyVStack(alignment: .leading, spacing: compact ? 8 : 12) { content }
            } else {
                VStack(alignment: .leading, spacing: compact ? 8 : 12) { content }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
            BlockView(block: block, design: design, caret: caret && i == blocks.count - 1)
        }
        if caret && !lastBlockTakesCaret {
            Caret()
        }
    }

    private var lastBlockTakesCaret: Bool { blocks.last?.takesCaret ?? false }
}

extension MDBlock {
    /// Text that the streaming caret can sit at the end of, rather than on a line of its own.
    nonisolated var takesCaret: Bool {
        switch self {
        case .paragraph, .heading: return true
        default: return false
        }
    }
}

/// One block of a reply. Equatable, so while a reply streams only the block that's still growing
/// is redrawn; the settled ones above it are skipped. Running text is the strongest ink at the
/// reader's chosen strength, so bold (always full strength) stands apart from it.
nonisolated struct MarkdownBlockView: View, Equatable {
    let block: MDBlock
    let design: Face
    let caret: Bool
    var ink: Double = UISettings.defaultTextStrength

    var body: some View {
        BlockView(block: block, design: design, caret: caret)
            .foregroundStyle(Color.qInkStrong.opacity(ink))
    }
}

/// The streaming cursor on its own line, after a block that can't hold it (code, a list, a table).
struct StreamCaret: View {
    var body: some View { Caret() }
}

/// The streaming cursor on its own line (after a code block, list or table).
private struct Caret: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Color.qAccent)
            .frame(width: 8, height: 16)
            .accessibilityHidden(true)
    }
}

private struct BlockView: View {
    let block: MDBlock
    let design: Face
    var caret = false
    @Environment(\.replyColumnWidth) private var column

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(Inline.attributed(text, caret: caret))
                .font(.system(headingStyle(level), design: design).weight(level <= 2 ? .bold : .semibold))
                .foregroundStyle(Color.qInkStrong)
                .padding(.top, level <= 2 ? 10 : 4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let text):
            ParagraphText(text: text, caret: caret)
                .font(.system(.body, design: design))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)

        case .code(let lang, let text):
            CodeBlockView(lang: lang, code: text)

        case .math(let tex):
            MathBlockView(tex: tex)

        case .quote(let inner):
            HStack(alignment: .top, spacing: Space.m) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.qAccent.opacity(0.5)).frame(width: 3)
                MarkdownView(blocks: inner, design: design)
                    .foregroundStyle(Color.qInk2)
                    .environment(\.replyColumnWidth, max(0, column - 3 - Space.m))
            }
            .fixedSize(horizontal: false, vertical: true)

        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        ListMarker(ordered: ordered, number: start + n, checked: item.checked, design: design)
                        MarkdownView(blocks: item.blocks, design: design, compact: true)
                            .environment(\.replyColumnWidth, ListMarker.inner(column, ordered: ordered, checked: item.checked))
                    }
                }
            }

        case .table(let header, let alignments, let rows):
            TableBlockView(header: header, alignments: alignments, rows: rows, design: design)

        case .rule:
            Rectangle().fill(Color.qRule).frame(height: 1).padding(.vertical, Space.s)
                .accessibilityHidden(true)
        }
    }

    private func headingStyle(_ level: Int) -> Font.TextStyle {
        switch level {
        case 1: .title2
        case 2: .title3
        case 3: .headline
        default: .subheadline
        }
    }
}

struct ListMarker: View {
    let ordered: Bool
    let number: Int
    let checked: Bool?
    let design: Face

    /// The width left for an item's own blocks beside its marker (a check box is about 20 wide),
    /// so a table in it is first laid out at nearly its real width.
    static func inner(_ column: CGFloat, ordered: Bool, checked: Bool?) -> CGFloat {
        let marker: CGFloat = checked != nil ? 20 : (ordered ? 22 : 12)
        return max(0, column - marker - Space.s)
    }

    var body: some View {
        if let checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? Color.qAccent : Color.qInk2)
                .accessibilityLabel(checked ? "Done" : "Not done")
        } else if ordered {
            Text("\(number).")
                .font(.system(.body, design: design).monospacedDigit())
                .foregroundStyle(Color.qInk2)
                .frame(minWidth: 22, alignment: .trailing)
        } else {
            Text("•")
                .font(.system(.body, design: design))
                .foregroundStyle(Color.qInk2)
                .frame(minWidth: 12)
                .accessibilityHidden(true)
        }
    }
}

/// Inline Markdown via Foundation's parser, cached by source so a streaming reply only re-parses
/// the paragraph that is still growing.
enum Inline {
    private static var cache: [String: AttributedString] = [:]
    /// Parsed strings carry the theme's colours and the code face, so a change to either starts a
    /// new cache.
    private static var cacheTheme: AppTheme = .quire
    private static var cacheCode: Face = .sfPro

    static func attributed(_ source: String, caret: Bool = false) -> AttributedString {
        // Read through the store, so whoever shows this text redraws when the theme changes.
        let theme = ThemeStore.shared.theme
        let code = ThemeStore.shared.code
        if theme != cacheTheme || code != cacheCode {
            cache.removeAll(keepingCapacity: true)
            cacheTheme = theme
            cacheCode = code
        }
        var a: AttributedString
        if let hit = cache[source] {
            a = hit
        } else {
            a = parse(source)
            if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }
            cache[source] = a
        }
        if caret {
            var c = AttributedString(" ▍")
            c[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qAccent
            a.append(c)
        }
        return a
    }

    private static func parse(_ source: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                          failurePolicy: .returnPartiallyParsedIfPossible)
        guard var a = try? AttributedString(markdown: source, options: opts) else { return AttributedString(source) }
        // Asterisks the parser couldn't pair (italics switched off and on for a stressed word,
        // bold never closed) are read again as a person would, rather than left on the page.
        // Kept only if it's better: one stray in a paragraph the parser otherwise read well
        // mustn't cost the rest.
        let strays = Emphasis.strays(a)
        if strays > 0, let mended = Emphasis.mend(source, parse: { try? AttributedString(markdown: $0, options: opts) }),
           Emphasis.strays(mended) < strays {
            a = mended
        }
        for run in a.runs {
            // Bold reads by colour as well as weight: the strongest ink against the softer body.
            if let intent = run.inlinePresentationIntent, intent.contains(.stronglyEmphasized) {
                a[run.range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qInkStrong
            }
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                a[run.range][AttributeScopes.SwiftUIAttributes.FontAttribute.self] = CodeFont.font(.callout)
                a[run.range][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Color.qAccentSoft
            }
            if run.link != nil {
                a[run.range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qAccent
                a[run.range][AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = Text.LineStyle(pattern: .solid, color: Color.qAccent.opacity(0.4))
            }
        }
        return a
    }
}

private struct CodeBlockView: View {
    let lang: String
    let code: String
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "code" : lang.lowercased())
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.qInk2)
                Spacer()
                Button(action: copy) {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "square.on.square")
                        .font(.caption.weight(.medium))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.qAccent : Color.qInk2)
                .accessibilityLabel(copied ? "Copied" : "Copy code")
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)

            Rectangle().fill(Color.qRule).frame(height: 1)

            // Drawn in 60-line pieces: one text view for a long block outgrew what the GPU will
            // draw, and the whole block came out blank. The column is as wide as the longest line,
            // measured up front, so sideways scrolling doesn't shift as pieces load.
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Array(Highlighter.chunks(code, lang: lang).enumerated()), id: \.offset) { _, piece in
                        Text(piece)
                            .fixedSize(horizontal: true, vertical: true)
                    }
                }
                .font(CodeFont.font(.footnote))
                .lineSpacing(3)
                .foregroundStyle(Color.qInk)
                .frame(minWidth: TextMetrics.monospacedWidth(code, style: .footnote, size: typeSize), alignment: .leading)
                .padding(Space.m)
            }
        }
        .card(radius: Radius.m, fill: .qSunken)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Code block, \(lang.isEmpty ? "plain text" : lang)")
    }

    private func copy() {
        UIPasteboard.general.string = code
        Haptics.tap()
        withAnimation(Motion.quick) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Motion.quick) { copied = false }
        }
    }
}

/// Display math. Native typesetting is a later pass; this shows the TeX legibly, labelled, and copyable.
private struct MathBlockView: View {
    let tex: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("TeX")
                .font(.caption2.weight(.semibold))
                .tracking(1)
                .foregroundStyle(Color.qInk2)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(tex)
                    .font(CodeFont.font(.callout))
                    .foregroundStyle(Color.qInk)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.m, fill: .qSunken)
        .contextMenu {
            Button { UIPasteboard.general.string = tex } label: { Label("Copy TeX", systemImage: "square.on.square") }
        }
    }
}

private struct TableBlockView: View {
    let header: [String]
    let alignments: [MDAlign]
    let rows: [[String]]
    let design: Face
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.replyColumnWidth) private var column
    @State private var available: CGFloat = 0

    private let spacing: CGFloat = 18
    private let inset: CGFloat = 14

    var body: some View {
        // Every column gets an exact width up front, so each row grows to its tallest wrapped cell.
        // (A Grid with capped widths measured long cells as one line and then drew them wrapped,
        // which is how rows ended up on top of each other.)
        let widths = columnWidths
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.m) {
                row(header, widths: widths, bold: true)
                Rectangle().fill(Color.qRule).frame(height: 1)
                ForEach(Array(rows.enumerated()), id: \.offset) { n, cells in
                    if n > 0 {
                        Rectangle().fill(Color.qRule.opacity(0.5)).frame(height: 1)
                    }
                    row(cells, widths: widths, bold: false)
                }
            }
            .padding(inset)
        }
        .card(radius: Radius.m)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    }

    private func row(_ cells: [String], widths: [CGFloat], bold: Bool) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<header.count, id: \.self) { i in
                Text(Inline.attributed(i < cells.count ? cells[i] : ""))
                    .font(.system(.subheadline, design: design).weight(bold ? .semibold : .regular))
                    .foregroundStyle(Color.qInk)
                    .multilineTextAlignment(textAlignment(i))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: i < widths.count ? widths[i] : 80, alignment: frameAlignment(i))
            }
        }
    }

    /// Natural single-line widths (capped), then, if the table is wider than the message column,
    /// the widest columns give way until it fits: narrow columns keep their width and the rest share
    /// what's left. Only a table that still can't fit at a readable width scrolls sideways.
    private var columnWidths: [CGFloat] {
        let natural = TableMetrics.naturalWidths(header: header, rows: rows, design: design, size: typeSize)
        // Before the table has measured itself, the message column is a close guess (a table in a
        // quote or a list is a little narrower), so it's first drawn wrapped rather than drawn
        // wide and then wrapped a moment later, which changed the reply's height under you.
        let space = available > 0 ? available : column
        guard space > 0 else { return natural }
        let target = space - inset * 2 - spacing * CGFloat(max(0, natural.count - 1))
        return TableMetrics.fit(natural, into: target, floor: 88)
    }

    private func textAlignment(_ i: Int) -> TextAlignment {
        switch columnAlignment(i) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func frameAlignment(_ i: Int) -> Alignment {
        switch columnAlignment(i) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func columnAlignment(_ i: Int) -> MDAlign {
        i < alignments.count ? alignments[i] : .leading
    }
}

/// Text measurement for tables, with UIKit's metrics at the reading size in effect.
private enum TableMetrics {
    static func naturalWidths(header: [String], rows: [[String]], design: Face, size: DynamicTypeSize) -> [CGFloat] {
        let traits = UITraitCollection(preferredContentSizeCategory: TextMetrics.category(size))
        let base = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let regular = font(base, design: design, bold: false)
        let bold = font(base, design: design, bold: true)
        return header.indices.map { i in
            var w = measure(header[i], bold)
            for r in rows where i < r.count { w = max(w, measure(r[i], regular)) }
            return min(320, max(48, ceil(w) + 2))
        }
    }

    static func fit(_ natural: [CGFloat], into target: CGFloat, floor: CGFloat) -> [CGFloat] {
        guard target > 0, natural.reduce(0, +) > target else { return natural }
        var widths = natural
        var remaining = target
        var flexible = Array(natural.indices)
        var changed = true
        while changed && !flexible.isEmpty {
            changed = false
            let share = remaining / CGFloat(flexible.count)
            for i in flexible where natural[i] <= share {
                remaining -= natural[i]
                flexible.removeAll { $0 == i }
                changed = true
            }
        }
        let share = max(floor, remaining / CGFloat(max(1, flexible.count)))
        for i in flexible { widths[i] = share }
        return widths
    }

    private static func measure(_ cell: String, _ font: UIFont) -> CGFloat {
        let plain = String(Inline.attributed(cell).characters)
        return (plain as NSString).size(withAttributes: [.font: font]).width
    }

    private static func font(_ base: UIFont, design: Face, bold: Bool) -> UIFont {
        if let name = design.postScript, let custom = UIFont(name: name, size: base.pointSize) {
            guard bold, design.hasWeights, let b = custom.fontDescriptor.withSymbolicTraits(.traitBold) else { return custom }
            return UIFont(descriptor: b, size: base.pointSize)
        }
        var d = base.fontDescriptor
        if design.design == .serif, let serif = d.withDesign(.serif) { d = serif }
        if bold, let b = d.withSymbolicTraits(.traitBold) { d = b }
        return UIFont(descriptor: d, size: base.pointSize)
    }
}

/// Text measurement shared by tables and code blocks.
enum TextMetrics {
    /// The width of the longest line of `text` in the monospaced system font (tabs as four spaces).
    /// Widths already measured, so a code block scrolled past again isn't walked line by line.
    private static var widths: [String: CGFloat] = [:]

    static func monospacedWidth(_ text: String, style: UIFont.TextStyle, size: DynamicTypeSize) -> CGFloat {
        let key = "\(style.rawValue)\u{1}\(size)\u{1}\(ThemeStore.shared.code.rawValue)\u{1}\(text)"
        if let hit = widths[key] { return hit }
        if widths.count > 500 { widths.removeAll(keepingCapacity: true) }
        let w = measureMonospaced(text, style: style, size: size)
        widths[key] = w
        return w
    }

    private static func measureMonospaced(_ text: String, style: UIFont.TextStyle, size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: category(size))
        let point = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
        let geist = ThemeStore.shared.code.postScript.flatMap { UIFont(name: $0, size: point) }
        let font = geist ?? UIFont.monospacedSystemFont(ofSize: point, weight: .regular)
        let advance = ("M" as NSString).size(withAttributes: [.font: font]).width
        var longest = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var n = 0
            for ch in line { n += ch == "\t" ? 4 : 1 }
            longest = max(longest, n)
        }
        return ceil(CGFloat(longest) * advance) + 2
    }

    static func category(_ size: DynamicTypeSize) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }
}

/// Long text as a column of shorter text views. One text view taller than the largest layer the
/// GPU will draw comes out blank (all of it, not just the overflow), so anything long is split at
/// line breaks into pieces that each stay well inside that limit.
enum TextChunks {
    static func split(_ s: String, maxChars: Int = 2000) -> [String] {
        guard s.count > maxChars else { return [s] }
        var chunks: [String] = []
        var lines: [Substring] = []
        var size = 0
        func flush() {
            guard !lines.isEmpty else { return }
            chunks.append(lines.joined(separator: "\n"))
            lines = []
            size = 0
        }
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.count > maxChars {
                flush()
                chunks.append(contentsOf: wrap(line, maxChars))
                continue
            }
            if size + line.count > maxChars { flush() }
            lines.append(line)
            size += line.count + 1
        }
        flush()
        return chunks
    }

    /// One very long line, broken at spaces.
    private static func wrap(_ line: Substring, _ maxChars: Int) -> [String] {
        var out: [String] = []
        var rest = line
        while rest.count > maxChars {
            let limit = rest.index(rest.startIndex, offsetBy: maxChars)
            var cut = rest[..<limit].lastIndex(of: " ") ?? limit
            if cut == rest.startIndex { cut = limit }
            out.append(String(rest[..<cut]))
            rest = rest[cut...].drop(while: { $0 == " " })
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }
}

/// Plain text that may be long (a reasoning trace, a pasted message): one text view when short,
/// a column of pieces when not. Each piece is its own text view, so none outgrows what the GPU will
/// draw, and the column is laid out exactly (a lazy one guesses at the height of pieces it hasn't
/// built yet, which made the thread's scroll bar jump). Font and colour come from the caller.
struct ChunkedText: View {
    let text: String
    /// Read its emphasis, bold, code and links as Markdown (your own messages), rather than
    /// showing the text exactly as typed (a reasoning trace).
    var markdown = false

    var body: some View {
        // Your own messages split less often: a split inside a run of emphasis would leave its
        // asterisks on either side of the cut.
        let pieces = TextChunks.split(text, maxChars: markdown ? 6000 : 2000)
        if pieces.count == 1 {
            piece(text)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, p in
                    piece(p).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func piece(_ s: String) -> Text {
        markdown ? Text(Inline.attributed(s)) : Text(s)
    }
}

/// A paragraph, split the same way only when it's enormous; the caret goes on the last piece.
private struct ParagraphText: View {
    let text: String
    var caret = false

    var body: some View {
        let pieces = TextChunks.split(text, maxChars: 3000)
        if pieces.count == 1 {
            line(Inline.attributed(text, caret: caret))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { i, piece in
                    line(Inline.attributed(piece, caret: caret && i == pieces.count - 1))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Plain text, or text with its citations as pills.
    @ViewBuilder
    private func line(_ a: AttributedString) -> some View {
        if let composed = LinkPills.compose(a, icons: Favicons.shared.enabled) {
            PilledText(composed: composed)
        } else {
            Text(a)
        }
    }
}

/// Parsed Markdown, so scrolling a long chat doesn't re-parse every row. A streaming reply keeps its
/// settled part (everything before the last paragraph break outside a fence) parsed once and parses
/// only the paragraph still being written, so a long reply costs the same per frame as a short one.
enum MarkdownCache {
    private static var store: [String: [MDBlock]] = [:]
    private static var live: [String: (prefix: String, blocks: [MDBlock])] = [:]

    static func blocks(_ text: String, live isLive: Bool, key: String = "") -> [MDBlock] {
        if isLive { return liveBlocks(text, key: key) }
        if !key.isEmpty, live[key] != nil { live[key] = nil }
        // A finished message is looked up by its id and length rather than by hashing all of its
        // text, which would happen for every message on every frame of a reply.
        let storeKey = key.isEmpty ? text : "\(key)#\(text.utf8.count)"
        if let hit = store[storeKey] { return hit }
        let parsed = MarkdownParser.parse(text)
        if store.count > 1500 { store.removeAll(keepingCapacity: true) }
        store[storeKey] = parsed
        return parsed
    }

    private static func liveBlocks(_ text: String, key: String) -> [MDBlock] {
        let cut = StreamSplit.settled(text)
        let head = text[..<cut]
        let settled: [MDBlock]
        if let c = live[key], c.prefix.utf8.count == head.utf8.count, c.prefix == head {
            settled = c.blocks
        } else {
            settled = head.isEmpty ? [] : MarkdownParser.parse(String(head))
            if live.count > 8 { live.removeAll() }
            live[key] = (String(head), settled)
        }
        let tail = text[cut...]
        return tail.isEmpty ? settled : settled + MarkdownParser.parse(String(tail))
    }
}

/// Finds where a streaming reply can be cut so that parsing the two halves apart gives the same
/// blocks as parsing it whole: the start of a line after a blank line, outside any code or math
/// fence, that nothing above could continue into (not indented, not a list item or a quote).
nonisolated enum StreamSplit {
    static func settled(_ text: String) -> String.Index {
        var boundary = text.startIndex
        var fence: String? = nil
        var prevBlank = false
        var start = text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[start..<end]
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if let f = fence {
                let closes = f == "$$" ? line.contains("$$") : trimmed.hasPrefix(f)
                if closes { fence = nil }
                prevBlank = false
            } else if trimmed.isEmpty {
                prevBlank = true
            } else {
                let indented = line.first == " " || line.first == "\t"
                if prevBlank && !indented && MarkdownParser.listMarker(line) == nil && !MarkdownParser.isQuote(line) {
                    boundary = start
                }
                if trimmed.hasPrefix("```") { fence = "```" }
                else if trimmed.hasPrefix("~~~") { fence = "~~~" }
                else if trimmed.hasPrefix("$$") && !trimmed.dropFirst(2).contains("$$") { fence = "$$" }
                prevBlank = false
            }
            start = end == text.endIndex ? text.endIndex : text.index(after: end)
        }
        return boundary
    }
}

/// Markdown to plain text for "Copy as plain text": code fences keep their code, headings and
/// emphasis lose their marks.
enum PlainText {
    static func from(markdown s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "```[^\\n]*\\n([\\s\\S]*?)```", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^#{1,6}\\s+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: "`([^`]+)`", with: "$1", options: .regularExpression)
        return t
    }
}
