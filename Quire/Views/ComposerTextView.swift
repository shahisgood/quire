import SwiftUI
import UIKit

/// The message box's text. SwiftUI's growing text field jumps up and down once its text passes the
/// line limit and it starts scrolling inside itself; this one measures its own height, grows a line
/// at a time up to `maxLines`, then scrolls inside with the caret kept in view.
///
/// It also sends on a hardware keyboard's Return (when that's on in settings; Shift-Return still
/// starts a new line), and takes a pasted image as an attachment instead of refusing it.
///
/// Once it scrolls, the caret is kept in view at once, never by a glide: a glide for each new line
/// is fine one line at a time, but Return pressed in quick succession queues them up, and the text
/// crawls down after the caret. Here it keeps pace, as a native text field does.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var chatId: String = ""
    var handle: ComposerTextHandle? = nil
    var maxLines = 8
    var sendOnHardwareReturn = false
    var hint: String = ""
    /// The face typed text is set in: SF Pro, or Allo when that's the typeface, so what you write
    /// matches the replies it's answered in.
    var face: Face = .sfPro
    /// The colour theme, so the text and caret re-colour when it changes.
    var theme: AppTheme = .quire
    var onSend: () -> Void = {}
    var onPasteImage: (UIImage) -> Void = { _ in }
    /// How many lines the text runs to, told as it changes (the expand button comes in past a few).
    var onLines: (CGFloat) -> Void = { _ in }
    /// Another editor has the text for now (the writing space): this one leaves it alone, neither
    /// taking the keyboard nor re-setting itself on every keystroke made over there.
    var paused = false
    /// Room kept clear at the right of the text, inside the view. The view itself reaches out
    /// toward the box's edge, so its scroll bar runs down that edge, as a native one does, while
    /// the words keep their margin (and clear the expand button).
    var trailingRoom: CGFloat = 0
    /// How far down the scroll bar starts, clear of the expand button above it.
    var indicatorTop: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerUITextView {
        let tv = ComposerUITextView()
        tv.delegate = context.coordinator
        tv.face = face
        tv.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ComposerUITextView, _: UITraitCollection) in
            view.applyFont()
        }
        tv.textColor = UIColor(Color.qInk)
        tv.tintColor = UIColor(Color.qAccent)
        context.coordinator.theme = theme
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: trailingRoom)
        tv.verticalScrollIndicatorInsets = UIEdgeInsets(top: indicatorTop, left: 0, bottom: 0, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.isScrollEnabled = false
        tv.scrollsToTop = false
        tv.alwaysBounceVertical = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.accessibilityLabel = "Message"
        tv.chatId = chatId
        tv.text = text
        handle?.view = tv
        return tv
    }

    func updateUIView(_ tv: ComposerUITextView, context: Context) {
        context.coordinator.parent = self
        tv.chatId = chatId
        handle?.view = tv
        guard !paused else { return }
        tv.sendOnReturn = sendOnHardwareReturn
        tv.onReturn = onSend
        tv.onPasteImage = onPasteImage
        tv.accessibilityHint = hint
        if tv.textContainerInset.right != trailingRoom {
            tv.textContainerInset.right = trailingRoom
            tv.invalidateIntrinsicContentSize()
        }
        if tv.verticalScrollIndicatorInsets.top != indicatorTop {
            tv.verticalScrollIndicatorInsets.top = indicatorTop
        }
        if context.coordinator.theme != theme {
            context.coordinator.theme = theme
            tv.textColor = UIColor(Color.qInk)
            tv.tintColor = UIColor(Color.qAccent)
        }
        if tv.face != face { tv.face = face }
        // Text set from outside (sending, a restored draft). Never while the keyboard is
        // composing (Japanese, Chinese, …), which would throw that composition away.
        if tv.text != text, tv.markedTextRange == nil {
            tv.text = text
            tv.followCaret = true
            tv.setNeedsLayout()
        }
        // Focus changes go through the run loop: taking or giving up the keyboard calls back into
        // the binding, which mustn't happen in the middle of a view update. Re-check the current
        // desired state when the block runs so a quick toggle never applies a stale change.
        let coordinator = context.coordinator
        if focused, !tv.isFirstResponder {
            DispatchQueue.main.async { [weak tv, weak coordinator] in
                guard let tv, let coordinator, coordinator.parent.focused, !coordinator.parent.paused,
                      tv.window != nil, !tv.isFirstResponder else { return }
                tv.becomeFirstResponder()
            }
        } else if !focused, tv.isFirstResponder {
            DispatchQueue.main.async { [weak tv, weak coordinator] in
                guard let tv, let coordinator, !coordinator.parent.focused, tv.isFirstResponder else { return }
                tv.resignFirstResponder()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: ComposerUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? (tv.bounds.width > 0 ? tv.bounds.width : 300)
        guard width.isFinite, width > 0 else { return nil }
        let (height, fitted, line) = Self.fit(tv, width: width, maxLines: maxLines)
        let limit = ceil(line * CGFloat(maxLines))
        let scrolls = fitted > limit + 0.5
        if tv.isScrollEnabled != scrolls {
            tv.isScrollEnabled = scrolls
            // Starting to scroll: straight to the caret, which is at the end of what's typed.
            if scrolls {
                tv.followCaret = true
                tv.setNeedsLayout()
            }
        }
        // Told after this pass, never during it: a view's state mustn't change mid-layout.
        let lines = (fitted / line).rounded()
        if lines != context.coordinator.lines {
            context.coordinator.lines = lines
            let report = onLines
            DispatchQueue.main.async { report(lines) }
        }
        return CGSize(width: width, height: height)
    }

    /// The height the text asks for at this width: a line at least, `maxLines` at most. Also what
    /// it runs to unclamped, and the height of a line.
    static func fit(_ tv: UITextView, width: CGFloat, maxLines: Int) -> (height: CGFloat, fitted: CGFloat, line: CGFloat) {
        let line = (tv.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let fitted = ceil(tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let limit = ceil(line * CGFloat(maxLines))
        return (min(max(fitted, ceil(line)), limit), fitted, line)
    }

    /// Body text at the size asked for in Settings, in the system face or a bundled one.
    static func font(_ face: Face, for traits: UITraitCollection) -> UIFont {
        // A view not on screen yet has no size of its own to go by, and takes the phone's.
        let traits = traits.preferredContentSizeCategory == .unspecified
            ? UITraitCollection(preferredContentSizeCategory: UIApplication.shared.preferredContentSizeCategory) : traits
        guard let name = face.postScript, let custom = UIFont(name: name, size: Face.size(of: .body)) else {
            return UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        }
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: custom, compatibleWith: traits)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        var theme: AppTheme = .quire
        var lines: CGFloat = 1

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textViewDidChange(_ tv: UITextView) {
            // A line gained or lost as you type: the box grows or shrinks in a short animation,
            // and the chat above follows on a matching ease of its own (see the thread's
            // `applyCurrentInsets`), rather than both jumping a line in one frame. Not from an
            // empty box (the prompt would fade out over what was pasted) and not with Reduce Motion.
            // Judged against the height it has on screen now, at the width it has now.
            let size = tv.bounds.size
            var resizes = false
            if !parent.text.isEmpty, size.width > 0, size.height > 0, !UIAccessibility.isReduceMotionEnabled {
                resizes = abs(ComposerTextView.fit(tv, width: size.width, maxLines: parent.maxLines).height - size.height) >= 0.5
            }
            if resizes {
                withAnimation(Motion.quick) { parent.text = tv.text }
            } else {
                parent.text = tv.text
            }
            // The caret is brought into view after the new line has been laid out (and after the
            // box has grown, or started to scroll), not before, when where it will be isn't known.
            if let tv = tv as? ComposerUITextView {
                tv.followCaret = true
                tv.setNeedsLayout()
            }
        }

        func textViewDidBeginEditing(_ tv: UITextView) {
            if !parent.focused { setFocused(true) }
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            if parent.focused { setFocused(false) }
        }

        /// The keyboard came or went from the text view's side (a tap on the words, a tap on the
        /// chat that puts the keyboard away): made in the box's own animation, as the box's own
        /// changes of focus are.
        private func setFocused(_ on: Bool) {
            withAnimation(ComposerView.focusAnimation(opening: on, reduceMotion: UIAccessibility.isReduceMotionEnabled)) {
                parent.focused = on
            }
        }
    }
}

/// A light handle to the message box's text view so a tap on the collapsed bar can ask for the
/// keyboard on the same frame the box starts to open, rather than a run-loop turn later.
final class ComposerTextHandle {
    weak var view: ComposerUITextView? = nil

    func focus() {
        guard let tv = view, tv.window != nil, !tv.isFirstResponder else { return }
        tv.becomeFirstResponder()
    }
}

final class ComposerUITextView: UITextView {
    /// The message box text view currently taking or holding the keyboard, so the thread under a
    /// chat knows whether a keyboard notification belongs to it rather than to a sheet, search or
    /// another pushed chat.
    static weak var active: ComposerUITextView? = nil
    var chatId: String = ""
    var sendOnReturn = false
    var onReturn: (() -> Void)?
    var onPasteImage: ((UIImage) -> Void)?
    /// The text has just changed: the next layout brings the caret into view.
    var followCaret = false
    var face: Face = .sfPro { didSet { applyFont() } }

    /// The font is set here as the text size changes, rather than left to UITextView's own
    /// adjusting: that missed a change made while the box was empty, and left the box as tall, with
    /// a caret to match, as the size before.
    func applyFont() {
        let wanted = ComposerTextView.font(face, for: traitCollection)
        guard font != wanted else { return }
        font = wanted
        invalidateIntrinsicContentSize()
    }

    // Discardable, as UIKit's own are: an override doesn't inherit the attribute, and the box
    // calls these for their effect alone.
    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let previous = Self.active
        Self.active = self
        let accepted = super.becomeFirstResponder()
        if !accepted, Self.active === self { Self.active = previous }
        return accepted
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, Self.active === self { Self.active = nil }
        return resigned
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard followCaret else { return }
        followCaret = false
        revealCaret()
    }

    /// Scrolls just far enough that the caret's line shows, with a little room, and at once.
    func revealCaret() {
        guard isScrollEnabled, let range = selectedTextRange else { return }
        let caret = caretRect(for: range.end)
        guard !caret.isNull, !caret.isInfinite, caret.height > 0 else { return }
        let inset = adjustedContentInset
        let room: CGFloat = 4
        var y = contentOffset.y
        if caret.maxY + room > y + bounds.height - inset.bottom { y = caret.maxY + room - bounds.height + inset.bottom }
        if caret.minY - room < y + inset.top { y = caret.minY - room - inset.top }
        let top = -inset.top
        let bottom = max(top, contentSize.height + inset.bottom - bounds.height)
        y = min(max(y, top), bottom)
        if abs(y - contentOffset.y) > 0.5 { super.setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false) }
    }

    // While you type, any scroll the text view makes for itself (keeping the caret in view) is
    // made at once rather than glided, for the reason above. A finger's own scrolling and its
    // momentum don't come through here and are left as they are.
    //
    // Until it scrolls, though, it makes none. While the box still grows with the text, a new line
    // is laid out before the box has grown to show it, and UITextView would scroll that line into
    // view at once: the words would jump up a line, then back down as the box caught up. So while
    // scrolling is off the text stays at its first line, and the new line is uncovered as the box
    // grows (see `Coordinator.textViewDidChange`).
    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set { super.contentOffset = isScrollEnabled ? newValue : CGPoint(x: newValue.x, y: top) }
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        let offset = isScrollEnabled ? contentOffset : CGPoint(x: contentOffset.x, y: top)
        super.setContentOffset(offset, animated: animated && !isFirstResponder)
    }

    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        guard isScrollEnabled else { return }
        super.scrollRectToVisible(rect, animated: animated && !isFirstResponder)
    }

    /// Lines taken out until the text fits again: it stops scrolling and is shown from its first
    /// line, as it was before it began to scroll.
    override var isScrollEnabled: Bool {
        didSet {
            if oldValue, !isScrollEnabled { super.contentOffset = CGPoint(x: super.contentOffset.x, y: top) }
        }
    }

    /// Where the text rests when it isn't scrolled: its first line at the top.
    private var top: CGFloat { -adjustedContentInset.top }

    /// Return on a hardware keyboard sends. Key commands only come from hardware keyboards, so the
    /// on-screen Return still makes a new line; and while an input method is composing, Return is
    /// left to it.
    override var keyCommands: [UIKeyCommand]? {
        guard sendOnReturn, markedTextRange == nil else { return super.keyCommands }
        let send = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(hardwareReturn))
        send.wantsPriorityOverSystemBehavior = true
        return [send] + (super.keyCommands ?? [])
    }

    @objc private func hardwareReturn() { onReturn?() }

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
