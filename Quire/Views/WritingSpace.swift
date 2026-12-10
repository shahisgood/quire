import SwiftUI
import UIKit

/// Room to write at length: the message box opened out to the whole screen, grown from its expand
/// button. The same words as the box (whatever is typed here is there when it closes), set large
/// with wide margins, with how long it has got kept quietly underneath (words, characters, about
/// how many tokens) and a send button at the top. The box's own text field stands aside while
/// this is open. Close it with its button, and the box takes the keyboard back.
///
/// The text is UIKit's own text view, left to behave as the system's do: holding the space bar
/// moves the caret and the text follows it, a selection can be pulled across as many lines as you
/// like while the text scrolls under it, and the edit menu, Writing Tools, dictation, Find and the
/// three-finger gestures are the system's. The space can't be swiped or pinched shut, since that
/// gesture can take drags and pinches meant for the text (see where `ComposerView` presents it).
struct WritingSpace: View {
    @Binding var text: String
    let placeholder: String
    let face: Face
    let theme: AppTheme
    /// Where the caret was in the box, so writing carries on from there.
    var selection: NSRange? = nil
    /// What's attached, said in a word under the text (it goes with the message).
    let attachments: Int
    let canSend: Bool
    /// Sends what's here, and says whether it went. Gone, the box is empty again and the space
    /// closes; if the message couldn't go (offline, a reply still coming), it stays open with the
    /// words.
    let onSend: () -> Bool
    var onPasteImage: (UIImage) -> Void = { _ in }
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focused = false
    @State private var shown = false
    @State private var handle = WritingTextHandle()
    /// The figures under the text, counted again once typing pauses rather than on every key.
    @State private var tally = WritingTally()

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
                                selection: selection, handle: handle,
                                onPasteImage: onPasteImage, onSend: send)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        .background(Color.qBase.ignoresSafeArea())
        .task(id: text) {
            // Counted once typing has paused, so the figures settle rather than flicker with every
            // key, and a long text isn't counted over and over as it's typed. The first count, as
            // the space opens, is simply there rather than rolled up to from nothing.
            if tally.counted {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
                tally = WritingTally(text)
            } else {
                var quiet = Transaction()
                quiet.disablesAnimations = true
                withTransaction(quiet) { tally = WritingTally(text) }
            }
        }
        .onAppear {
            // The words settle in a beat after the space has opened; the keyboard comes with them.
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.arrival.delay(0.08)) { shown = true }
            focused = true
        }
        // VoiceOver's two-finger scrub goes back to the box, as the close button does.
        .accessibilityAction(.escape) { close() }
    }

    /// Sends, with the text view's latest words handed to the box first, in case something changed
    /// them without saying so (Writing Tools rewriting a passage, say): those are the words meant.
    private func send() {
        handle.commit()
        guard canSend else { return }
        // Gone, and the space closing: nothing the text view does as it lets go (a composition
        // committed, Writing Tools winding down) may put the words back in the box.
        if onSend() { handle.finish() }
    }

    private func close() {
        Haptics.selection()
        handle.commit()
        focused = false
        onClose()
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: Space.m) {
            Button {
                close()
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
                send()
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
        HStack(spacing: Space.s) {
            Text(tally.words == 1 ? "1 word" : "\(tally.words.formatted()) words")
            Text("·")
            Text(tally.characters == 1 ? "1 character" : "\(tally.characters.formatted()) characters")
            Text("·")
            Text(tally.tokens == 1 ? "about 1 token" : "about \(tally.tokens.formatted()) tokens")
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
        // Nothing until the first count, a moment after the space opens, rather than noughts.
        .opacity(tally.counted ? 1 : 0)
        // The figures roll to their new values as they settle.
        .animation(reduceMotion ? nil : Motion.quick, value: tally)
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

/// How long the writing has got: words, characters and about how many tokens.
nonisolated struct WritingTally: Equatable {
    var words = 0
    var characters = 0
    var tokens = 0
    /// Counted at least once.
    var counted = false

    init() {}

    init(_ text: String) {
        var words = 0
        var inWord = false
        for u in text.unicodeScalars {
            let space = u.value < 128 ? (u == " " || u == "\n" || u == "\t" || u == "\r") : u.properties.isWhitespace
            if space { inWord = false } else if !inWord { inWord = true; words += 1 }
        }
        self.words = words
        characters = text.count
        tokens = Tokens.estimate(text)
        counted = true
    }
}

/// Lets the writing space hand the text view's latest words to the binding before it sends or
/// closes.
final class WritingTextHandle {
    weak var coordinator: WritingTextView.Coordinator? = nil

    func commit() { coordinator?.commit() }

    /// The message has been sent: the text view's words are no longer to be handed over.
    func finish() { coordinator?.finished = true }
}

/// The writing space's text: a full-height text view with book-like margins, in the face you type
/// in, a size up from the message box, with a little more room between lines.
///
/// Unlike the box's, it scrolls as UIKit's own text views do, so the caret, a selection being
/// pulled and the space bar's trackpad all carry the text with them. While the space is open its
/// words are the text view's: they go to the binding as they change, and are only set back from it
/// when they were changed from outside (the message sent), never over a keyboard's composition or
/// Writing Tools at work.
struct WritingTextView: UIViewRepresentable {
    static let size: CGFloat = 19
    static let margin: CGFloat = 24
    static let top: CGFloat = 12

    @Binding var text: String
    @Binding var focused: Bool
    let face: Face
    let theme: AppTheme
    let hint: String
    var selection: NSRange? = nil
    var handle: WritingTextHandle? = nil
    var onPasteImage: (UIImage) -> Void = { _ in }
    var onSend: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WritingUITextView {
        let tv = WritingUITextView()
        let coordinator = context.coordinator
        tv.delegate = coordinator
        tv.backgroundColor = .clear
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.adjustsFontForContentSizeCategory = true
        // Find and Replace, from the edit menu or Command-F on a keyboard.
        tv.isFindInteractionEnabled = true
        tv.textContainerInset = UIEdgeInsets(top: Self.top, left: Self.margin - 4, bottom: 120, right: Self.margin - 4)
        tv.accessibilityLabel = "Message"
        tv.accessibilityHint = hint
        tv.onPasteImage = onPasteImage
        tv.onSend = onSend
        tv.tintColor = UIColor(Color.qAccent)
        // The words go in with their look: plain text set over a styled view keeps the face but
        // loses the room between lines.
        let look = attributes()
        tv.attributedText = NSAttributedString(string: text, attributes: look)
        tv.typingAttributes = look
        let length = (text as NSString).length
        if let selection, selection.location <= length {
            tv.selectedRange = NSRange(location: selection.location,
                                       length: min(max(0, selection.length), length - selection.location))
        } else {
            tv.selectedRange = NSRange(location: length, length: 0)
        }
        coordinator.face = face
        coordinator.theme = theme
        coordinator.sent = text
        coordinator.view = tv
        handle?.coordinator = coordinator
        return tv
    }

    func updateUIView(_ tv: WritingUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        handle?.coordinator = coordinator
        tv.onPasteImage = onPasteImage
        tv.onSend = onSend
        tv.accessibilityHint = hint
        if coordinator.face != face || coordinator.theme != theme {
            coordinator.face = face
            coordinator.theme = theme
            restyle(tv)
        }
        // Words changed from outside (the message sent, which empties the box). Whatever the text
        // view changed itself has come back as `sent`, so its own editing is never set back over.
        if text != coordinator.sent, tv.markedTextRange == nil, !tv.isWritingToolsActive {
            coordinator.sent = text
            let look = attributes()
            tv.attributedText = NSAttributedString(string: text, attributes: look)
            tv.typingAttributes = look
        }
        // Focus changes go through the run loop: taking or giving up the keyboard calls back into
        // the binding, which mustn't happen in the middle of a view update.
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

    /// A new face or colour over what's written, given to the text where it lies rather than by
    /// setting the words again, which would lose what Undo can take back.
    private func restyle(_ tv: UITextView) {
        let look = attributes()
        tv.tintColor = UIColor(Color.qAccent)
        tv.typingAttributes = look
        let storage = tv.textStorage
        guard storage.length > 0, tv.markedTextRange == nil, !tv.isWritingToolsActive else { return }
        let selected = tv.selectedRange
        storage.setAttributes(look, range: NSRange(location: 0, length: storage.length))
        tv.selectedRange = selected
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: WritingTextView
        var face: Face = .sfPro
        var theme: AppTheme = .quire
        /// The words as the binding was last given them, so a change made from outside can be
        /// told from one of the text view's own coming back.
        var sent = ""
        /// Sent: whatever the text view does from now on stays in it.
        var finished = false
        weak var view: UITextView? = nil

        init(_ parent: WritingTextView) { self.parent = parent }

        /// Gives the binding the text view's words, if they've changed since it was last given them.
        func commit() {
            guard !finished, let tv = view else { return }
            let words: String = tv.text ?? ""
            guard words != sent else { return }
            sent = words
            parent.text = words
        }

        func textViewDidChange(_ tv: UITextView) { commit() }

        // Emptied (everything deleted), a text view forgets how its text should look; the next
        // letters typed are given it back.
        func textViewDidChangeSelection(_ tv: UITextView) {
            if !tv.hasText { tv.typingAttributes = parent.attributes() }
        }

        func textViewDidBeginEditing(_ tv: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            commit()
            if parent.focused { parent.focused = false }
        }

        // Writing Tools rewrites the text where it lies and may not report each change as it
        // goes, so what it leaves is taken once it's done.
        func textViewWritingToolsDidEnd(_ tv: UITextView) { commit() }
    }
}

/// The writing space's text view: UIKit's own, scrolling as it does, with a pasted image taken as
/// an attachment and Command-Return to send. The box's `ComposerUITextView`, made for a box that
/// grows around its text, makes every scroll at once while you edit and adds one of its own after
/// each change: a full-height editor needs neither, and UIKit's own scrolling after the caret or a
/// selection shouldn't have to work around them.
final class WritingUITextView: UITextView {
    var onPasteImage: ((UIImage) -> Void)?
    var onSend: (() -> Void)?

    /// Command-Return sends from a hardware keyboard; Return alone starts a new line, as it should
    /// when writing at length. While an input method is composing, the keys are left to it.
    override var keyCommands: [UIKeyCommand]? {
        guard markedTextRange == nil else { return super.keyCommands }
        let send = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(sendFromKeyboard))
        return [send] + (super.keyCommands ?? [])
    }

    @objc private func sendFromKeyboard() { onSend?() }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) && UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let pb = UIPasteboard.general
        if pb.hasImages, !pb.hasStrings, let image = pb.image {
            onPasteImage?(image)
            return
        }
        super.paste(sender)
    }
}
