import SwiftUI
import UIKit

// MARK: - Window

/// Toasts float in a window of their own, above the app and anything it presents. The window
/// takes a touch only where a toast is actually drawn, so everything else passes straight through
/// to the app underneath, and a tap on Undo can never land on the button behind it.
final class ToastWindow: UIWindow {
    private static var shared: ToastWindow?

    /// The toast's frame in this window; empty while there's none.
    var hitFrame: CGRect = .zero

    /// Puts the window up, once; and again if the scene it was on has gone (iOS can take a scene
    /// away and bring another while Quire stays alive), so toasts never go on showing to nobody.
    static func install(app: AppModel) {
        if let shared, shared.windowScene != nil { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        shared?.isHidden = true
        let window = ToastWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: AnyView(ToastHost(onFrame: { [weak window] in window?.hitFrame = $0 }).environment(app)))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        shared = window
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !hitFrame.isEmpty, hitFrame.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// The window's content: the app's toasts, in the app's theme, mode and typeface. And, since this
/// window is above everything Quire shows (sheets and the full-screen picture viewer included),
/// the page that stands in for an incognito chat in the app switcher.
private struct ToastHost: View {
    let onFrame: (CGRect) -> Void
    @Environment(AppModel.self) private var app
    /// Quire isn't the app in use right now (the switcher is up, or it's on its way out).
    @State private var away = false

    var body: some View {
        ZStack {
            if away && app.incognitoInFront {
                IncognitoCover()
                    .transition(.opacity)
            }
            ToastOverlay(center: app.toasts, onFrame: onFrame)
        }
        .environment(\.displayFace, app.settings.ui.titleFace)
        .tint(Color.qTint)
        .preferredColorScheme(app.settings.ui.theme.colorScheme)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in away = true }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in away = false }
    }
}

/// What the app switcher shows of Quire while an incognito chat is in front: the page, the ghost
/// and a word, and nothing of the chat.
private struct IncognitoCover: View {
    var body: some View {
        ZStack {
            Color.qBase.ignoresSafeArea()
            VStack(spacing: Space.m) {
                MarkView(.ghost, size: 40, filled: true)
                Text("Incognito")
                    .font(.headline)
            }
            .foregroundStyle(Color.qInk2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Toast

/// A toast drops in under the Dynamic Island: what happened, and the one thing you can do about it.
/// A ring around its icon runs down the time left; dragging it holds the clock, and a flick up
/// throws it off the way it came. Undo is a real button, and confirms itself once it's done.
struct ToastOverlay: View {
    let center: ToastCenter
    var onFrame: (CGRect) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let t = center.current {
                ToastCard(toast: t, center: center)
                    // Only the toast that's showing claims touches. One on its way out still
                    // reports where it is as it slides off, and must not leave that behind,
                    // or the window would go on taking taps meant for the bar beneath it.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        if center.current?.id == t.id { onFrame(frame) }
                    }
                    .transition(reduceMotion ? .opacity : .toast)
                    .id(t.id)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.8),
                   value: center.current)
        .onChange(of: center.current?.id) { _, id in if id == nil { onFrame(.zero) } }
    }
}

private struct ToastCard: View {
    let toast: ToastCenter.Toast
    let center: ToastCenter
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.m) {
            badge
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.qInk)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let label = toast.actionLabel {
                Button {
                    Haptics.tap()
                    center.runAction()
                } label: {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.qOnAccent)
                        .padding(.horizontal, Space.l)
                        .frame(minHeight: 36)
                        .background(Color.qAccent, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
                .accessibilityHint(label == "Undo" ? "Reverses what just happened" : "")
            }
        }
        .padding(.leading, Space.s)
        .padding(.trailing, toast.actionLabel == nil ? Space.l : Space.s)
        .padding(.vertical, Space.s)
        .frame(minHeight: 54)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .frame(maxWidth: 460)
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xs)
        // Up follows the finger; down resists more the further it goes, and springs back.
        .offset(y: drag < 0 ? drag : Self.rubberBand(drag, limit: 60))
        .gesture(swipe)
        .onTapGesture {
            if toast.tapRunsAction { center.runAction() } else { center.dismiss() }
        }
        .onDisappear { center.release() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { center.dismiss() }
    }

    /// The symbol, ringed by the time left when there's something to act on.
    private var badge: some View {
        ZStack {
            Circle().fill(Color.qAccentSoft)
            if toast.actionLabel != nil {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: center.isHeld)) { context in
                    let left = center.remaining(at: context.date) / max(toast.duration, 0.1)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, left)))
                        .stroke(Color.qAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1)
                }
            }
            if toast.symbol == AppModel.ghostSymbol {
                // Quire's own mark for incognito, which isn't among the system's symbols.
                MarkView(.ghost, size: 17, filled: true)
                    .foregroundStyle(Color.qAccent)
            } else {
                Image(systemName: toast.symbol ?? "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.qAccent)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }

    /// While the finger is down the toast is the finger; once it lifts, a far enough drag or a
    /// quick enough flick up throws it off at the speed it was going, and anything less springs it
    /// back.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                center.hold()
                drag = v.translation.height
            }
            .onEnded { v in
                if v.translation.height < -24 || v.predictedEndTranslation.height < -90 {
                    Haptics.selection()
                    fling(velocity: v.velocity.height)
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.bouncy) { drag = 0 }
                    center.release()
                }
            }
    }

    /// Off the top, carrying on at the finger's speed with no bounce, then gone. Only this toast:
    /// if another has arrived in the meantime, it stays.
    private func fling(velocity: CGFloat) {
        let id = toast.id
        guard !reduceMotion else {
            center.dismiss(id)
            return
        }
        let target: CGFloat = -180
        let distance = target - drag
        let relative = distance < -1 ? max(0, min(12, Double(velocity / distance))) : 0
        withAnimation(.interpolatingSpring(duration: 0.3, bounce: 0, initialVelocity: relative)) {
            drag = target
        } completion: {
            center.dismiss(id)
        }
    }

    /// Apple's rubber band: the further past the edge, the less the toast follows, never more
    /// than `limit` in all.
    private static func rubberBand(_ overshoot: CGFloat, limit: CGFloat) -> CGFloat {
        let c: CGFloat = 0.55
        return overshoot * limit * c / (limit + c * abs(overshoot))
    }
}

extension AnyTransition {
    /// Drops in from the top with a little give; leaves the way it came, quicker and without it,
    /// since by then you're done with it.
    static var toast: AnyTransition {
        .asymmetric(insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .top)),
                    removal: .move(edge: .top).combined(with: .opacity).animation(.smooth(duration: 0.26)))
    }
}
