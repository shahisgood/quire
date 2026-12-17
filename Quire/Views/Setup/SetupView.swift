import QuartzCore
import SwiftUI

// First-launch setup: a welcome, then OpenRouter, then one card of Quire's picks, each row opening
// a small page of its own. The three steps sit side by side and move on one spring, so a step asked
// for while the last is still moving turns round from wherever it is, and a swipe to the right from
// anywhere goes back, following the finger and carrying on at its speed as it lets go.

/// Setup's steps, in order.
nonisolated enum SetupStep: Int, CaseIterable, Hashable, Sendable {
    case welcome, connect, picks
}

struct SetupView: View {
    let finish: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: SetupStep = .welcome
    /// How far a finger has moved the steps sideways, in points, while it's on them.
    @State private var drag: CGFloat = 0
    @State private var track = SwipeTrack()
    @State private var width: CGFloat = 390
    /// A backup was restored here, so once OpenRouter is done there's nothing left to choose.
    @State private var restored = false

    var body: some View {
        GeometryReader { geo in
            steps(width: max(1, geo.size.width))
                .onAppear { width = max(1, geo.size.width) }
                .onChange(of: geo.size.width) { _, w in width = max(1, w) }
        }
        .background(Color.qBase.ignoresSafeArea())
        .gesture(SidewaysPan { phase, dx in swiped(phase, dx) })
        .accessibilityAddTraits(.isModal)
    }

    private func steps(width: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ForEach(SetupStep.allCases, id: \.self) { s in
                page(s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.qBase.ignoresSafeArea())
                    // The step underneath darkens a little as the one in front comes over it.
                    .overlay {
                        Color.black
                            .opacity(reduceMotion ? 0 : 0.1 * covered(s))
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    // A soft shadow along the leading edge, off screen at rest, so a step coming in
                    // lies over the one it covers, as a pushed page does.
                    .background(alignment: .leading) {
                        if s != .welcome && !reduceMotion {
                            LinearGradient(colors: [.clear, .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 18)
                                .offset(x: -18)
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                        }
                    }
                    .offset(x: offset(of: s, width: width))
                    .opacity(reduceMotion ? (s == step ? 1 : 0) : 1)
                    .zIndex(Double(s.rawValue))
                    .allowsHitTesting(s == step)
                    .accessibilityHidden(s != step)
            }
            header.zIndex(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Steps

    @ViewBuilder
    private func page(_ s: SetupStep) -> some View {
        switch s {
        case .welcome:
            SetupWelcome(active: step == .welcome, start: { go(.connect) }, restored: didRestore)
        case .connect:
            SetupConnect(active: step == .connect, afterRestore: restored) {
                if restored { finish() } else { go(.picks) }
            }
        case .picks:
            SetupPicks(active: step == .picks, start: finish)
        }
    }

    /// Where the steps stand, as one number: 1 is the second step in front, 0.5 a finger halfway
    /// back from it.
    private var position: CGFloat { CGFloat(step.rawValue) - drag / width }

    /// The step in front sits at rest; one ahead waits off to the right, and one behind sits a
    /// third of the way off to the left, under the one in front, as a page pushed over another
    /// leaves it. Measured with the screen's own width, so a step waiting never shows at its edge.
    private func offset(of s: SetupStep, width w: CGFloat) -> CGFloat {
        guard !reduceMotion else { return 0 }
        let d = CGFloat(s.rawValue) - (CGFloat(step.rawValue) - drag / w)
        return d >= 0 ? d * w : d * w * 0.3
    }

    /// How much of a step is covered by the one over it, 0 to 1.
    private func covered(_ s: SetupStep) -> CGFloat { min(1, max(0, position - CGFloat(s.rawValue))) }

    /// To a step, from wherever the steps are now (mid-move or under a finger), at `velocity`
    /// points a second for one let go of with a flick.
    private func go(_ s: SetupStep, velocity: CGFloat = 0) {
        guard s != step || drag != 0 else { return }
        let travel = abs(CGFloat(step.rawValue - s.rawValue) * width - drag)
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.2)
            // Critically damped, about 0.4 s: no overshoot at the end of a page's travel.
            : .interpolatingSpring(mass: 1, stiffness: 170, damping: 26, initialVelocity: Double(min(8, max(0, velocity / max(1, travel)))))
        withAnimation(animation) {
            step = s
            drag = 0
        }
    }

    /// A backup came in on the welcome. With its key, there's nothing left to do; without one,
    /// OpenRouter is the one step left.
    private func didRestore() {
        restored = true
        app.setupSeeded = false
        if app.apiKey != nil { finish() } else { go(.connect) }
    }

    // MARK: Swipe

    /// To the right from any step past the first, the one in front follows the finger and the one
    /// before comes back out from under it; let go a third of the way across, or with a flick, and it
    /// goes back, carrying on at the finger's speed; otherwise it springs back. The other way, and on
    /// the first step, it gives a little and no more.
    private func swiped(_ phase: SidewaysPan.Phase, _ dx: CGFloat) {
        let back = SetupStep(rawValue: step.rawValue - 1)
        switch phase {
        case .began:
            track.reset()
            track.note(dx)
            Haptics.prepare()
        case .changed:
            track.note(dx)
            drag = dx > 0 && back != nil ? min(dx, width) : Self.resisted(dx)
        case .ended:
            track.note(dx)
            let v = track.velocity
            if let back, dx > 12, dx > width / 3 || v > 300 {
                Haptics.tap()
                go(back, velocity: v)
            } else {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .interpolatingSpring(mass: 1, stiffness: 260, damping: 28)) {
                    drag = 0
                }
            }
            track.reset()
        }
    }

    /// Pulled where it can't go, the step follows less the further the finger goes, coming to rest
    /// no more than 64 points out, as anything real slows before it stops.
    private static func resisted(_ dx: CGFloat) -> CGFloat {
        let limit: CGFloat = 64
        let x = abs(dx)
        let r = limit * (1 - 1 / (x / limit * 0.6 + 1))
        return dx < 0 ? -r : r
    }

    // MARK: Header

    /// Back, in a circle of glass, from the second step on, and where you are in setup. Neither
    /// is on the welcome, which stands alone.
    private var header: some View {
        HStack(spacing: 0) {
            Button {
                guard let back = SetupStep(rawValue: step.rawValue - 1) else { return }
                go(back)
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Back")
            .opacity(step == .welcome ? 0 : 1)
            .allowsHitTesting(step != .welcome)
            .accessibilityHidden(step == .welcome)
            Spacer(minLength: 0)
            StepMarks(step: step)
                .opacity(step == .welcome ? 0 : 1)
                .accessibilityHidden(step == .welcome)
            Spacer(minLength: 0)
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xs)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: step)
    }
}

/// Where you are in setup: a short mark for each step, the one you're on drawn longer and in the
/// accent, the others quiet.
private struct StepMarks: View {
    let step: SetupStep

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SetupStep.allCases, id: \.self) { s in
                Capsule()
                    .fill(s == step ? Color.qAccent : Color.qInk2.opacity(0.3))
                    .frame(width: s == step ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(SetupStep.allCases.count)")
    }
}

/// A finger's last tenth of a second of positions, for how fast it was moving as it let go.
private struct SwipeTrack {
    private var samples: [(time: CFTimeInterval, x: CGFloat)] = []

    mutating func note(_ x: CGFloat) {
        let now = CACurrentMediaTime()
        samples.append((now, x))
        samples.removeAll { now - $0.time > 0.1 }
    }

    mutating func reset() { samples = [] }

    /// Points a second, rightward positive.
    var velocity: CGFloat {
        guard let first = samples.first, let last = samples.last, last.time - first.time > 0.008 else { return 0 }
        return (last.x - first.x) / CGFloat(last.time - first.time)
    }
}

// MARK: - Lifting away

/// Setup lifting away as you start: it grows a touch toward you as it fades and softens, the way a
/// cover lifts off a page, showing the chat already waiting underneath. Run again from About, it
/// settles in the same way. Under Reduce Motion it only fades.
private struct SetupLift: ViewModifier {
    let gone: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(gone && !reduceMotion ? 1.04 : 1)
            .blur(radius: gone && !reduceMotion ? 8 : 0)
            .opacity(gone ? 0 : 1)
    }
}

extension AnyTransition {
    static var setupLift: AnyTransition {
        .modifier(active: SetupLift(gone: true), identity: SetupLift(gone: false))
    }
}
