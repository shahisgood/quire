import SwiftUI
import UIKit

// A finished reply's running text, laid out by UIKit so it can be selected in place, as in Claude:
// press and hold a word and the selection starts there, handles and all, with Copy, Look Up,
// Share and Quote in Reply on its menu. SwiftUI's own text can only be copied whole. Headings,
// paragraphs and the paragraphs inside lists and quotes are drawn this way; while a reply is
// still streaming, and for paragraphs with citation pills, tables and code, the SwiftUI text
// stays (code has its own copy button).

extension EnvironmentValues {
    /// The ink of a finished reply's running text, which also says it's selectable in place.
    /// Nil everywhere else, where text is drawn by SwiftUI as before.
    @Entry var replyInk: Color? = nil
    /// Hands a passage selected in a reply to the message box, quoted.
    @Entry var quoteInReply: ((String) -> Void)? = nil
}

/// Inline Markdown as selectable text, sitting on its first baseline like the SwiftUI text it
/// replaces (so a list's bullet lines up with the first line of its item).
struct SelectableInline: View {
    let source: String
    var style: UIFont.TextStyle = .body
    var weight: UIFont.Weight = .regular
    let face: Face
    let ink: Color
    var lineSpacing: CGFloat = 5
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let font = ReplyFonts.font(face, style: style, weight: weight, traits: traits)
        ReplyTextView(source: source, font: font, traits: traits, ink: ink, lineSpacing: lineSpacing)
            .alignmentGuide(.firstTextBaseline) { _ in font.ascender }
    }
}

private struct ReplyTextView: UIViewRepresentable {
    let source: String
    let font: UIFont
    let traits: UITraitCollection
    let ink: Color
    let lineSpacing: CGFloat
    @Environment(\.openURL) private var openURL
    @Environment(\.quoteInReply) private var quoteInReply

    /// What the text is made from: it's set again only when one of these changes, since setting
    /// it clears whatever is selected (and another reply streaming redraws this one often).
    fileprivate struct Key: Equatable {
        var source: String
        var font: UIFont
        var ink: Color.Resolved
        var accent: Color.Resolved
        var strong: Color.Resolved
        var theme: AppTheme
        var code: Face
        var lineSpacing: CGFloat
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.dataDetectorTypes = []
        // A drag across selected words scrolls the chat rather than picking the words up.
        tv.textDragInteraction?.isEnabled = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.adjustsFontForContentSizeCategory = false
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let c = context.coordinator
        c.openURL = openURL
        c.quoteInReply = quoteInReply
        let env = context.environment
        let key = Key(source: source, font: font, ink: ink.resolve(in: env), accent: Color.qAccent.resolve(in: env),
                      strong: Color.qInkStrong.resolve(in: env), theme: ThemeStore.shared.theme,
                      code: ThemeStore.shared.code, lineSpacing: lineSpacing)
        guard key != c.key else { return }
        c.key = key
        let accent = UIColor(Color(key.accent))
        tv.linkTextAttributes = [
            .foregroundColor: accent,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: accent.withAlphaComponent(0.4),
        ]
        tv.tintColor = accent
        tv.attributedText = ReplyFonts.attributed(Inline.attributed(source), font: font, traits: traits,
                                                  ink: UIColor(Color(key.ink)), strong: UIColor(Color(key.strong)),
                                                  codeBackground: UIColor(Color(Color.qAccentSoft.resolve(in: env))),
                                                  lineSpacing: lineSpacing)
        c.measured = [:]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? (tv.bounds.width > 0 ? tv.bounds.width : 320)
        guard width.isFinite, width > 0 else { return nil }
        if let h = context.coordinator.measured[width] { return CGSize(width: width, height: h) }
        let h = ceil(tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        context.coordinator.measured[width] = h
        return CGSize(width: width, height: h)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        fileprivate var key: Key? = nil
        /// Heights already measured at a width, so scrolling past doesn't lay the text out again.
        var measured: [CGFloat: CGFloat] = [:]
        var openURL: OpenURLAction? = nil
        var quoteInReply: ((String) -> Void)? = nil

        /// Links open the way every other link in Quire does (in Safari inside the app).
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            if case .link(let url) = textItem.content, let openURL {
                return UIAction { _ in openURL(url) }
            }
            return defaultAction
        }

        /// The selection's menu leads with Quote in Reply.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let quoteInReply, range.length > 0 else { return nil }
            let text = textView.attributedText.string as NSString
            guard NSMaxRange(range) <= text.length else { return nil }
            let passage = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !passage.isEmpty else { return nil }
            let quote = UIAction(title: "Quote in Reply", image: UIImage(systemName: "text.quote")) { [weak textView] _ in
                textView?.selectedRange = NSRange(location: 0, length: 0)
                textView?.resignFirstResponder()
                quoteInReply(passage)
            }
            return UIMenu(children: [quote] + suggestedActions)
        }
    }
}

/// The reply's faces in UIKit, matched to what SwiftUI draws: the reading face at a text style,
/// following the reply size, with bold, italic and code within it.
enum ReplyFonts {
    static func font(_ face: Face, style: UIFont.TextStyle, weight: UIFont.Weight, traits: UITraitCollection) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: style)
        if let name = face.postScript {
            let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
            if let custom = UIFont(name: name, size: size) {
                var d = custom.fontDescriptor
                if face.hasWeights, weight != .regular {
                    d = d.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
                }
                return metrics.scaledFont(for: UIFont(descriptor: d, size: size), compatibleWith: traits)
            }
        }
        let base = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        let design: UIFontDescriptor.SystemDesign
        switch face.design {
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        default: design = .default
        }
        var d = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        if weight != .regular { d = d.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]]) }
        return UIFont(descriptor: d, size: base.pointSize)
    }

    /// The face's own italic or bold where it has one; otherwise a slant, or a heavier weight.
    private static func styled(_ font: UIFont, bold: Bool, italic: Bool) -> (font: UIFont, slant: CGFloat) {
        guard bold || italic else { return (font, 0) }
        var d = font.fontDescriptor
        if bold {
            let heavier = d.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]])
            d = heavier.withSymbolicTraits(heavier.symbolicTraits.union(.traitBold)) ?? heavier
        }
        var slant: CGFloat = 0
        if italic {
            if let i = d.withSymbolicTraits(d.symbolicTraits.union(.traitItalic)) { d = i } else { slant = 0.18 }
        }
        let made = UIFont(descriptor: d, size: font.pointSize)
        // A face with no italic cut gives back an upright font: slant it instead.
        if italic, slant == 0, !made.fontDescriptor.symbolicTraits.contains(.traitItalic) { slant = 0.18 }
        return (made, slant)
    }

    private static func codeFont(_ font: UIFont, traits: UITraitCollection) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        let metrics = UIFontMetrics(forTextStyle: .callout)
        if ThemeStore.shared.code == .geistMono, let name = Face.geistMono.postScript, let f = UIFont(name: name, size: size) {
            return metrics.scaledFont(for: f, compatibleWith: traits)
        }
        return metrics.scaledFont(for: .monospacedSystemFont(ofSize: size, weight: .regular), compatibleWith: traits)
    }

    /// Inline Markdown, as read for SwiftUI, set in UIKit's terms.
    static func attributed(_ a: AttributedString, font: UIFont, traits: UITraitCollection, ink: UIColor, strong: UIColor,
                           codeBackground: UIColor, lineSpacing: CGFloat) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        let out = NSMutableAttributedString()
        for run in a.runs {
            let text = String(a[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            var attrs: [NSAttributedString.Key: Any] = [.paragraphStyle: para, .foregroundColor: ink]
            if intent.contains(.code) {
                attrs[.font] = codeFont(font, traits: traits)
                attrs[.backgroundColor] = codeBackground
            } else {
                let bold = intent.contains(.stronglyEmphasized)
                let s = styled(font, bold: bold, italic: intent.contains(.emphasized))
                attrs[.font] = s.font
                if s.slant != 0 { attrs[.obliqueness] = s.slant }
                // Bold reads by colour as well as weight, as in the SwiftUI text.
                if bold { attrs[.foregroundColor] = strong }
            }
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }
}
