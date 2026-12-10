import SwiftUI
import UIKit

// Quire's own small windows: the ones a chat opens from its controls (attach and the model from the
// message box, the context from the ring in the bar), drawn in the app's glass rather than as a
// system menu. Each grows out of the control that opened it and goes back into it; a tap outside,
// a swipe back the way it came, or VoiceOver's escape closes it. They open many times a day, so
// they're quick, never bounce on a tap, and their contents arrive with them rather than after.

// MARK: - State

/// The windows a chat can open.
nonisolated enum ChatPanel: Hashable, Sendable {
    case attach, model, context

    /// Where it opens from: the message box's corner, or the bar's.
    var fromTop: Bool { self == .context }

    /// The corner it grows out of, nearest the control that opened it.
    var anchor: UnitPoint { fromTop ? .topTrailing : .bottomLeading }

    var title: String {
        switch self {
        case .attach: "Attach"
        case .model: "Model"
        case .context: "Context"
        }
    }
}

/// What the attach window asks the message box to do, once it has closed.
nonisolated enum AttachRequest: Equatable, Sendable {
    case photos, camera, files, paste
    /// One of the recent photos, by its library identifier.
    case asset(String)
}

/// Shared by the chat screen, which draws the windows, and the message box, which opens them and
/// carries out what they ask.
@Observable
final class ChatPanels {
    var open: ChatPanel? = nil
    /// Where each window's button is on screen, in global coordinates, for the window to grow out
    /// of. Kept out of observation: it changes as the message box moves, and nothing redraws for it.
    @ObservationIgnored var origins: [ChatPanel: CGRect] = [:]
    /// Where the message box runs across the chat (its left edge and width, in the chat's own
    /// coordinates, `space`). Its windows take the same span, folded or open, so a window reads as
    /// the box grown upward. Observed, but only told when the span itself changes: not as the box
    /// rises with the keyboard, nor as the whole chat slides aside for the menu.
    var composer: CGRect = .zero
    /// The chat screen's coordinate space, which the box and the windows both measure in.
    nonisolated static let space = "chat.panels"
    /// Set by the attach window; the message box takes it and clears it.
    var request: AttachRequest? = nil

    /// The window a tap in the bar has just closed, and when: the tap may land on that window's own
    /// button too, whose toggle must then not open it straight back up.
    @ObservationIgnored private var barClosed: (panel: ChatPanel, at: Date)? = nil

    /// Closes the window from a tap in the bar.
    func closeFromBar() {
        if let open { barClosed = (open, Date()) }
        open = nil
    }

    func toggle(_ panel: ChatPanel) {
        if open == nil, let closed = barClosed, closed.panel == panel, Date().timeIntervalSince(closed.at) < 0.4 {
            barClosed = nil
            return
        }
        barClosed = nil
        open = open == panel ? nil : panel
    }

    func close() { open = nil }

    /// Closes the window and hands the message box something to do.
    func ask(_ r: AttachRequest) {
        open = nil
        request = r
    }
}

// MARK: - Layer

/// The chat-wide layer the windows live in: a light veil over the conversation (tap it to close),
/// and the windows themselves, each in the corner its control is in. Sits inside the chat's safe
/// area, so a window from the message box rests just above it and one from the bar just below that.
///
/// A window doesn't fade in over the chat: it grows out of the button that opened it. The glass
/// starts the button's own size, where the button is, and unfurls to the window on a spring with a
/// breath of give at the end, its contents rising out of that corner as it goes, so the button
/// reads as having opened into it. Closing, it folds straight back into the button, quicker and
/// without the give. Each window has one value, its `progress`, which drives its glass and its
/// contents, so the two can never drift apart, and a window caught on its way turns round from
/// wherever it is. Opened while another is up, the new window grows out of its button as the old
/// one folds back into its own, both at once; the veil has a value of its own, so it stays up
/// between them rather than dipping.
struct PanelLayer<Content: View>: View {
    let panels: ChatPanels
    @ViewBuilder let content: (ChatPanel) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The windows on screen, oldest first: the open one, and any still folding back into their
    /// buttons after `panels.open` has let them go.
    @State private var shown: [ChatPanel] = []
    /// How open each window on screen is: 0 folded into its button, 1 open.
    @State private var progress: [ChatPanel: CGFloat] = [:]
    /// The veil, 0 clear to 1 at its full strength.
    @State private var veil: CGFloat = 0
    /// Counts each window's openings and closings, so a fold that finishes late can't take away a
    /// window that has opened again since.
    @State private var turns: [ChatPanel: Int] = [:]

    private var opening: Animation { reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0.12) }
    private var closing: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.24, bounce: 0) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.16 * min(1, max(0, veil)))
                    .ignoresSafeArea()
                    .contentShape(.rect)
                    .onTapGesture { panels.close() }
                    .allowsHitTesting(panels.open != nil)
                    .accessibilityHidden(true)
                ForEach(shown, id: \.self) { panel in
                    card(panel, in: geo)
                        // The open window in front of any folding away beneath it.
                        .zIndex(panels.open == panel ? 1 : 0)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // The box folding or opening under a window takes the window with it, in step.
            .animation(reduceMotion ? nil : Motion.morph, value: panels.composer)
        }
        .allowsHitTesting(!shown.isEmpty)
        .onChange(of: panels.open) { old, open in present(open, after: old) }
    }

    /// One window, in its own corner of the layer: the message box's windows rest at the bottom
    /// left, the bar's at the top right, and while one gives way to another both can be up.
    private func card(_ panel: ChatPanel, in geo: GeometryProxy) -> some View {
        let span = windowSpan(for: panel, in: geo)
        // Always leaves a band of veil to tap, even with the keyboard up.
        return PanelCard(panel: panel,
                         width: span.width,
                         maxHeight: max(160, geo.size.height - 56),
                         progress: progress[panel] ?? 0,
                         seed: seed(for: panel, in: geo.frame(in: .global), lead: span.lead),
                         isOpen: panels.open == panel,
                         onClose: panels.close,
                         onReady: { unfurl(panel) }) {
            content(panel)
        }
        .padding(panel.fromTop ? .trailing : .leading, span.lead)
        .padding(panel.fromTop ? .top : .bottom, Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panel.fromTop ? .topTrailing : .bottomLeading)
    }

    private func present(_ open: ChatPanel?, after old: ChatPanel?) {
        // Only the window that has just given way folds: one already folding carries on as it was.
        if let old, old != open { fold(old) }
        guard let open else {
            withAnimation(closing) { veil = 0 }
            return
        }
        if shown.contains(open) {
            // Caught on its way back into its button, it turns round from where it is.
            unfurl(open)
        } else {
            // A new window starts folded, and unfurls once its contents have been measured (see
            // `PanelCard.onReady`).
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                progress[open] = 0
                shown.append(open)
            }
        }
    }

    private func unfurl(_ panel: ChatPanel) {
        guard panels.open == panel else { return }
        // A newer turn, so a fold of this window still under way doesn't take it away as it ends.
        turns[panel, default: 0] += 1
        withAnimation(opening) {
            progress[panel] = 1
            veil = 1
        }
    }

    private func fold(_ panel: ChatPanel) {
        guard shown.contains(panel) else { return }
        turns[panel, default: 0] += 1
        let mine = turns[panel]
        // With nothing left to fold (a window closed before it unfurled), this ends at once.
        withAnimation(closing) { progress[panel] = 0 } completion: {
            guard turns[panel] == mine else { return }
            shown.removeAll { $0 == panel }
            progress[panel] = nil
        }
    }

    /// How wide the window is and how far it stands in from its side. The message box's windows
    /// take the box's own span, so they line up with its edges whether it's folded or open; the
    /// bar's keeps a standard margin. Never wider than a phone's, on a big screen.
    private func windowSpan(for panel: ChatPanel, in geo: GeometryProxy) -> (width: CGFloat, lead: CGFloat) {
        let full = geo.size.width
        let standard = (width: min(440, full - 2 * Space.m), lead: Space.m)
        guard !panel.fromTop else { return standard }
        let box = panels.composer
        let lead = box.minX - geo.frame(in: .named(ChatPanels.space)).minX
        guard box.width > 0, lead >= 0, lead + box.width <= full + 0.5 else { return standard }
        return (min(box.width, 560), lead)
    }

    /// Where the window's button is, relative to the corner the window grows from: the bottom-left
    /// corner of the message box's buttons, the top-right corner of the bar's ring, each as an
    /// offset from that corner of the window, with the button's size.
    private func seed(for panel: ChatPanel, in layer: CGRect, lead: CGFloat) -> PanelSeed? {
        guard let button = panels.origins[panel], !button.isEmpty, !reduceMotion else { return nil }
        if panel.fromTop {
            let corner = CGPoint(x: layer.maxX - lead, y: layer.minY + Space.s)
            return PanelSeed(size: button.size, dx: button.maxX - corner.x, dy: button.minY - corner.y)
        }
        let corner = CGPoint(x: layer.minX + lead, y: layer.maxY - Space.s)
        return PanelSeed(size: button.size, dx: button.minX - corner.x, dy: button.maxY - corner.y)
    }
}

/// The button a window grows out of: its size, and how far its corner sits from the window's.
struct PanelSeed: Equatable {
    var size: CGSize
    var dx: CGFloat
    var dy: CGFloat
}

// MARK: - Card

/// The window: glass with a hairline, as tall as what's in it up to the room there is, scrolling
/// past that. Its contents are laid out at their full size from the start and the glass opens
/// over them, so nothing reflows as it grows. While a finger drags it back toward where it came
/// from, it follows; let go far or fast enough and it closes, otherwise it springs home, either way
/// at the speed the finger was going.
struct PanelCard<Content: View>: View {
    let panel: ChatPanel
    let width: CGFloat
    let maxHeight: CGFloat
    let progress: CGFloat
    let seed: PanelSeed?
    /// Open, or opening. Once it starts to close it takes no touches and VoiceOver passes it by:
    /// a tap meant for what's underneath lands there, and focus can go back to the button.
    let isOpen: Bool
    let onClose: () -> Void
    /// Called once the contents have been measured, which is when the window can unfurl to them.
    let onReady: () -> Void
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    @State private var drag: CGFloat = 0
    /// Decided by a drag's first move: up or down, or sideways.
    @State private var vertical: Bool? = nil
    @AccessibilityFocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Positive is back toward where it came from.
    private var direction: CGFloat { panel.fromTop ? -1 : 1 }
    private var corner: Alignment { panel.fromTop ? .topTrailing : .bottomLeading }
    private var fullHeight: CGFloat { min(max(height, 1), maxHeight) }

    var body: some View {
        let p = progress
        let start = seed?.size ?? CGSize(width: width, height: fullHeight)
        let w = start.width + (width - start.width) * p
        let h = start.height + (fullHeight - start.height) * p
        // From the button's round ends to the window's corners; without a button, the corners
        // stay as they are and only the fade plays.
        let radius = seed == nil ? Radius.panel
            : min(start.width, start.height) / 2 + (Radius.panel - min(start.width, start.height) / 2) * p
        let shape = RoundedRectangle(cornerRadius: max(0, radius), style: .continuous)
        ScrollView {
            content
                // Scrolling inside (the recent photos, sideways) stays on whatever this does.
                .environment(\.isScrollEnabled, true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                    // The first measure sets it, and only then does the window unfurl, so the spring
                    // knows how tall it's going; later ones (a page sliding in) ease to it.
                    if height == 0 {
                        height = new
                        if new > 0 { onReady() }
                    } else if reduceMotion {
                        height = new
                    } else {
                        withAnimation(.spring(duration: 0.3, bounce: 0)) { height = new }
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        // Only scrolls when there's more than fits, so a swipe on a short window moves the window.
        .scrollDisabled(height <= maxHeight)
        .frame(width: width, height: fullHeight)
        // The contents rise out of the button's corner as the glass opens over them.
        .scaleEffect(seed == nil ? 1 : 0.9 + 0.1 * p, anchor: panel.anchor)
        .opacity(seed == nil ? 1 : p)
        .frame(width: max(1, w), height: max(1, h), alignment: corner)
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .overlay {
            shape.strokeBorder(Color.qInk.opacity(0.08 * p), lineWidth: 1)
                .allowsHitTesting(false)
        }
        // Without a button to grow from (or with Reduce Motion), it simply fades.
        .opacity(seed == nil ? p : 1)
        .offset(x: (seed?.dx ?? 0) * (1 - p), y: (seed?.dy ?? 0) * (1 - p) + dragOffset)
        .frame(width: width, height: fullHeight, alignment: corner)
        .gesture(swipe)
        .allowsHitTesting(isOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOpen ? .isModal : [])
        .accessibilityHidden(!isOpen)
        .accessibilityLabel(panel.title)
        .accessibilityFocused($focused)
        .accessibilityAction(.escape, onClose)
        .onAppear { focused = true }
        .onChange(of: isOpen) { _, open in
            if open { reopened() }
        }
    }

    /// Toward home it follows the finger; the other way it gives a little and resists.
    private var dragOffset: CGFloat {
        let toward = drag * direction
        if toward >= 0 { return drag }
        let c: CGFloat = 0.55, limit: CGFloat = 24
        return direction * -(abs(toward) * limit * c / (limit + c * abs(toward)))
    }

    /// Only a mostly-vertical drag moves the window, so a sideways one is left to what's inside.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { v in
                if vertical == nil { vertical = abs(v.translation.height) >= abs(v.translation.width) }
                guard vertical == true else { return }
                drag = v.translation.height
            }
            .onEnded { v in
                defer { vertical = nil }
                guard vertical == true else { return }
                let toward = v.translation.height * direction
                let fling = v.predictedEndTranslation.height * direction
                let closes = toward > 64 || fling > 170
                if closes { onClose() }
                // With Reduce Motion a closing window only fades, so it fades where it was left
                // rather than sliding back against the flick.
                if closes && reduceMotion { return }
                // Closing, it folds into its button from where the finger left it, not from where
                // it rests; staying, it goes home. Both carry on from the finger's own speed.
                withAnimation(release(closes: closes, velocity: v.velocity.height)) { drag = 0 }
            }
    }

    /// Caught while folding and opened again: VoiceOver comes back into it, anything a drag left
    /// behind goes home, and it unfurls once more. A window already measured never measures again,
    /// so this is the unfurl's cue, even when its fold had ended in the very moment it reopened.
    private func reopened() {
        focused = true
        if drag != 0 {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.15)) { drag = 0 }
        }
        if height > 0 { onReady() }
    }

    /// Picks up the finger's speed, as the menu does when it's let go: in step with the fold when
    /// the window closes, with a breath of give when it springs home.
    private func release(closes: Bool, velocity: CGFloat) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        let duration = closes ? 0.24 : 0.3
        let bounce = closes ? 0 : 0.15
        guard abs(drag) > 1 else { return .spring(duration: duration, bounce: bounce) }
        let relative = max(-12, min(12, Double(velocity / -drag)))
        return .interpolatingSpring(duration: duration, bounce: bounce, initialVelocity: relative)
    }
}

// MARK: - Pieces

/// A small heading inside a window.
struct PanelHeading: View {
    let text: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
        }
        .padding(.horizontal, Space.xs)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A few choices side by side in one quiet band, each a symbol beside its name, with a hairline
/// between them: where else an attachment can come from, say. The band sits a window's padding in,
/// so it takes the window's inner radius, and a choice under the finger lights up inside it with
/// corners concentric with the band's. Where the names don't all fit (the largest text sizes), the
/// whole band shows symbols alone, never a mix of the two.
struct PanelChoices: View {
    struct Choice {
        let title: String
        let symbol: String
        let action: () -> Void
    }

    let choices: [Choice]

    /// How far in from the band's edge a choice lights up.
    private static let inset = Space.xs

    var body: some View {
        // Decided for the band as a whole: the named band is the first choice, taken only if every
        // name fits at its own width.
        ViewThatFits(in: .horizontal) {
            band(named: true)
            band(named: false)
        }
    }

    private func band(named: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.panelInner, style: .continuous)
        return HStack(spacing: 0) {
            ForEach(choices.indices, id: \.self) { index in
                if index > 0 {
                    Capsule()
                        .fill(Color.qInk.opacity(0.1))
                        .frame(width: 1, height: 18)
                        .accessibilityHidden(true)
                }
                Button(action: choices[index].action) {
                    label(choices[index], named: named)
                        .foregroundStyle(Color.qInk)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(.rect)
                }
                .buttonStyle(PanelChoiceStyle(radius: Radius.panelInner - Self.inset))
                .accessibilityLabel(choices[index].title)
            }
        }
        .padding(Self.inset)
        .background(Color.qInk.opacity(0.06), in: shape)
        .overlay {
            shape.strokeBorder(Color.qInk.opacity(0.05), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func label(_ choice: Choice, named: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: choice.symbol)
                .font(.system(size: 15, weight: .medium))
            if named {
                Text(choice.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Space.xs)
        .fixedSize()
    }
}

/// A choice in a band lights up the moment the finger lands and gives a little under it, as a key
/// does; letting go, the light fades.
private struct PanelChoiceStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.qInk.opacity(configuration.isPressed ? 0.09 : 0))
                    .animation(configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// A row in a window: a symbol, a name with an optional line under it, and something at the end
/// (a tick, a chevron, a value). Highlights under the finger like a menu row.
struct PanelRow<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var selected = false
    let action: () -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                if Leading.self != EmptyView.self {
                    leading
                        .frame(width: 28)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(selected ? .semibold : .regular))
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension PanelRow where Leading == PanelSymbol, Trailing == EmptyView {
    init(_ title: String, symbol: String, detail: String? = nil, selected: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, selected: selected, action: action,
                  leading: { PanelSymbol(name: symbol) }, trailing: { EmptyView() })
    }
}

/// A row's symbol, in the quiet ink.
struct PanelSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(Color.qInk2)
            .accessibilityHidden(true)
    }
}

/// A row lights up the moment the finger lands, as a menu's does.
struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.qInk.opacity(configuration.isPressed ? 0.08 : 0), in: .rect(cornerRadius: Radius.panelInner, style: .continuous))
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: - The bar

/// While one of the chat's windows is open, a tap up in the bar closes it: with the keyboard up
/// there's little veil left to tap, and the bar is where a thumb goes next. The recogniser sits on
/// the navigation controller's view, answers only touches above the bar's bottom edge, and is
/// switched on only while a window is open, so the bar behaves as ever the rest of the time.
struct BarTapCatcher: UIViewRepresentable {
    var active: Bool
    /// Where the bar's own window buttons are (in the window's coordinates): a tap there is the
    /// button's, which opens and closes its window itself.
    var spared: () -> [CGRect] = { [] }
    var onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> StackSwipes.Probe {
        let probe = StackSwipes.Probe()
        let coordinator = context.coordinator
        probe.onAttach = { [weak coordinator] nav in coordinator?.attach(to: nav) }
        return probe
    }

    func updateUIView(_ probe: StackSwipes.Probe, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.spared = spared
        context.coordinator.tap.isEnabled = active
    }

    static func dismantleUIView(_ probe: StackSwipes.Probe, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let tap = UITapGestureRecognizer()
        var onTap: () -> Void = {}
        var spared: () -> [CGRect] = { [] }
        private weak var nav: UINavigationController?

        override init() {
            super.init()
            tap.addTarget(self, action: #selector(tapped))
            tap.delegate = self
            tap.isEnabled = false
        }

        func attach(to nav: UINavigationController) {
            guard self.nav !== nav else { return }
            detach()
            self.nav = nav
            nav.view.addGestureRecognizer(tap)
        }

        func detach() {
            tap.view?.removeGestureRecognizer(tap)
            nav = nil
        }

        @objc private func tapped() { onTap() }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let bar = nav?.navigationBar else { return false }
            let point = touch.location(in: nil)
            if spared().contains(where: { $0.insetBy(dx: -8, dy: -8).contains(point) }) { return false }
            return touch.location(in: bar).y <= bar.bounds.maxY
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
