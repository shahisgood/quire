import SwiftUI
import UIKit

/// Room to write at length: the message box opened out to the whole screen, grown from its expand
/// button. The same words as the box (whatever is typed here is there when it closes), set large
/// with wide margins, with how long it has got kept quietly underneath (words, characters, about
/// how many tokens) and a send button at the top. The box's own text field stands aside while
/// this is open. Close it with its button or a swipe down, and the box takes the keyboard back.
struct WritingSpace: View {
    @Binding var text: String
    let placeholder: String
    let face: Face
    let theme: AppTheme
    /// What's attached, said in a word under the text (it goes with the message).
    let attachments: Int
    let canSend: Bool
    /// Sends what's here. The space closes itself once the box is empty again; if the message
    /// couldn't go (offline, a reply still coming), it stays open with the words.
    let onSend: () -> Void
    var onPasteImage: (UIImage) -> Void = { _ in }
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focused = false
    @State private var shown = false

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Write at length. It all goes in one message.")
                        .font(.system(size: WritingTextView.size, design: face))
                        .foregroundStyle(Color.qInk2.opacity(0.7))
                        .padding(.horizontal, WritingTextView.margin)
                        .padding(.top, WritingTextView.top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                WritingTextView(text: $text, focused: $focused, face: face, theme: theme, hint: placeholder,
                                onPasteImage: onPasteImage)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        .background(Color.qBase.ignoresSafeArea())
        .onAppear {
            // The words settle in a beat after the space has opened; the keyboard comes with them.
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.arrival.delay(0.08)) { shown = true }
            focused = true
        }
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: Space.m) {
            Button {
                Haptics.selection()
                focused = false
                onClose()
            } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the message box")

            Spacer(minLength: 0)

            Button {
                guard canSend else { return }
                onSend()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.qOnAccent)
                    .frame(width: 44, height: 44)
                    .background(Color.qAccent.gradient, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .disabled(!canSend)
            .opacity(canSend ? 1 : 0.4)
            .animation(Motion.quick, value: canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
        .padding(.bottom, Space.s)
    }

    // MARK: Foot

    /// How long it's got, quietly: a reading of length, not a limit.
    private var foot: some View {
        let words = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        let tokens = Tokens.estimate(text)
        return HStack(spacing: Space.s) {
            Text(words == 1 ? "1 word" : "\(words.formatted()) words")
            Text("·")
            Text("\(text.count.formatted()) characters")
            Text("·")
            Text("about \(tokens.formatted()) tokens")
            if attachments > 0 {
                Text("·")
                Label("\(attachments)", systemImage: "paperclip")
                    .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: 0)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Color.qInk2)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .contentTransition(.numericText())
        .padding(.horizontal, WritingTextView.margin)
        .padding(.vertical, Space.m)
        .background {
            LinearGradient(stops: [.init(color: Color.qBase.opacity(0), location: 0),
                                   .init(color: Color.qBase, location: 0.45)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The writing space's text: a full-height text view with book-like margins, in the face you type
/// in, a size up from the message box, with a little more room between lines. It scrolls itself,
/// keeps the caret in view at once (as the box does), and lets the keyboard be swiped away.
struct WritingTextView: UIViewRepresentable {
    static let size: CGFloat = 19
    static let margin: CGFloat = 24
    static let top: CGFloat = 12

    @Binding var text: String
    @Binding var focused: Bool
    let face: Face
    let theme: AppTheme
    let hint: String
    var onPasteImage: (UIImage) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerUITextView {
        let tv = ComposerUITextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.adjustsFontForContentSizeCategory = true
        tv.textContainerInset = UIEdgeInsets(top: Self.top, left: Self.margin - 4, bottom: 120, right: Self.margin - 4)
        tv.accessibilityLabel = "Message"
        tv.accessibilityHint = hint
        tv.onPasteImage = onPasteImage
        // The words first, then their look: setting the text afterwards would keep the face but
        // lose the room between lines.
        tv.text = text
        style(tv)
        tv.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        context.coordinator.face = face
        context.coordinator.theme = theme
        return tv
    }

    func updateUIView(_ tv: ComposerUITextView, context: Context) {
        context.coordinator.parent = self
        tv.onPasteImage = onPasteImage
        tv.accessibilityHint = hint
        if context.coordinator.face != face || context.coordinator.theme != theme {
            context.coordinator.face = face
            context.coordinator.theme = theme
            style(tv)
        }
        if tv.text != text, tv.markedTextRange == nil {
            tv.text = text
            style(tv)
        }
        let coordinator = context.coordinator
        if focused, !tv.isFirstResponder {
            DispatchQueue.main.async { [weak tv, weak coordinator] in
                guard let tv, let coordinator, coordinator.parent.focused, tv.window != nil, !tv.isFirstResponder else { return }
                tv.becomeFirstResponder()
            }
        } else if !focused, tv.isFirstResponder {
            DispatchQueue.main.async { [weak tv, weak coordinator] in
                guard let tv, let coordinator, !coordinator.parent.focused, tv.isFirstResponder else { return }
                tv.resignFirstResponder()
            }
        }
    }

    /// The face, its size, its colour and the room between lines.
    fileprivate func attributes() -> [NSAttributedString.Key: Any] {
        let base: UIFont = {
            if let name = face.postScript, let f = UIFont(name: name, size: Self.size) { return f }
            return .systemFont(ofSize: Self.size)
        }()
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = font.lineHeight * 0.22
        return [.font: font, .foregroundColor: UIColor(Color.qInk), .paragraphStyle: para]
    }

    /// That look, on what's there and on what's typed next.
    private func style(_ tv: UITextView) {
        let attributes = attributes()
        tv.tintColor = UIColor(Color.qAccent)
        if let text = tv.text, !text.isEmpty {
            let selected = tv.selectedRange
            tv.attributedText = NSAttributedString(string: text, attributes: attributes)
            tv.selectedRange = selected
        }
        tv.typingAttributes = attributes
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: WritingTextView
        var face: Face = .sfPro
        var theme: AppTheme = .quire

        init(_ parent: WritingTextView) { self.parent = parent }

        func textViewDidChange(_ tv: UITextView) {
            parent.text = tv.text
            if let tv = tv as? ComposerUITextView {
                tv.followCaret = true
                tv.setNeedsLayout()
            }
        }

        // Emptied (everything deleted), a text view forgets how its text should look; the next
        // letters typed are given it back.
        func textViewDidChangeSelection(_ tv: UITextView) {
            if tv.text.isEmpty { tv.typingAttributes = parent.attributes() }
        }

        func textViewDidBeginEditing(_ tv: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}
