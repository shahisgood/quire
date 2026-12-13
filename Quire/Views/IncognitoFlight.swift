import SwiftUI

// Turning a new chat incognito, the ghost pops out of its button in the corner and drifts down
// into the middle of the chat, puffing up and swaying as it goes, to settle above "Incognito chat"
// with a little bounce, while an X spins into the corner to turn it off again. Turned off, the
// ghost flies home the same way and the X spins away. Either flight turns round mid-air at a
// second tap. With Reduce Motion, the two simply cross-fade.

/// Where the ghost is: in its button in the corner, in the middle of the empty chat, or between.
@Observable
final class IncognitoFlight {
    /// The ghost's place in the corner button and in the middle of the empty chat, on screen:
    /// watched, so a ghost in the air keeps to where they are if either moves under it.
    var corner: CGRect? = nil
    private(set) var middle: CGRect? = nil
    /// Between the two: neither end shows its own ghost.
    private(set) var flying = false
    /// Turned on, the ghost has left its button and waits for the middle to be laid out.
    private(set) var waiting = false
    /// 0 in the corner, 1 in the middle.
    private(set) var t: CGFloat = 0
    /// Counted, for the ghost in the middle to settle with a little bounce as it lands.
    private(set) var landings = 0
    @ObservationIgnored private var turn = 0

    /// The ghost has left, or is leaving, its button.
    var away: Bool { flying || waiting }

    /// The middle ghost has been laid out, has moved, or has gone.
    func laidOut(_ frame: CGRect?) {
        middle = frame
        if waiting, frame != nil { launch(to: 1) }
    }

    /// Incognito on: the ghost sets off for the middle as soon as the middle has room for it.
    func goIn() {
        guard corner != nil else { return }
        turn += 1
        let mine = turn
        // Turned round on its way home, it carries on from where it is once the middle is laid
        // out again, a moment from now.
        waiting = true
        // A small screen with the keyboard up has no ghost in the middle: then it simply goes.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.turn == mine, self.waiting else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                self.waiting = false
                self.flying = false
            }
        }
    }

    /// Incognito off: the ghost leaves the middle for its button.
    func goOut() {
        waiting = false
        guard corner != nil, middle != nil else { return }
        launch(to: 0)
    }

    /// Another chat: whatever was in the air is put away.
    func reset() {
        turn += 1
        flying = false
        waiting = false
        middle = nil
    }

    private func launch(to target: CGFloat) {
        waiting = false
        turn += 1
        let mine = turn
        if !flying {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                t = 1 - target
                flying = true
            }
        }
        // A frame later, so the ghost is drawn where it starts before it moves.
        Task { @MainActor [weak self] in
            guard let self, self.turn == mine else { return }
            let animation: Animation = target == 1 ? .spring(duration: 0.62, bounce: 0.3) : .spring(duration: 0.5, bounce: 0.22)
            withAnimation(animation) {
                self.t = target
            } completion: { [weak self] in
                guard let self, self.turn == mine else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    self.flying = false
                    if target == 1 { self.landings += 1 }
                }
                Haptics.soft()
            }
        }
    }
}

/// The ghost in the air, drawn over the whole chat, its bar included.
struct IncognitoFlightLayer: View {
    let flight: IncognitoFlight

    var body: some View {
        GeometryReader { geo in
            if flight.flying, let from = flight.corner, let to = flight.middle {
                let o = geo.frame(in: .global).origin
                FlyingGhost(t: flight.t, from: from.offsetBy(dx: -o.x, dy: -o.y), to: to.offsetBy(dx: -o.x, dy: -o.y))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// `t` of the way from the corner to the middle, along a curve that drops from the corner first
/// and then swings in, as something light drifts down.
private struct FlyingGhost: View, Animatable {
    var t: CGFloat
    let from: CGRect
    let to: CGRect

    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    var body: some View {
        let a = CGPoint(x: from.midX, y: from.midY)
        let b = CGPoint(x: to.midX, y: to.midY)
        let c = CGPoint(x: a.x + 18, y: b.y - 40)
        let u = 1 - t
        let at = CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
                         y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
        // The spring carries it a touch past either end; the puff and the sway keep to the way.
        let s = min(max(t, 0), 1)
        let size = max(8, from.width + (to.width - from.width) * t)
        MarkView(.ghost, size: size, filled: true)
            .foregroundStyle(Color.qInk)
            .scaleEffect(1 + 0.16 * sin(.pi * s))
            .rotationEffect(.degrees(Double(sin(s * .pi * 3) * 14 * (1 - s))))
            .position(at)
    }
}
