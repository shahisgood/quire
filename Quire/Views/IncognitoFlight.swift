import SwiftUI

// Turning a new chat incognito, the ghost pops out of its button in the corner and drifts down
// into the middle of the chat, puffing up and swaying as it goes, to settle above "Incognito chat"
// with a little bounce, while an X spins into the corner to turn it off again. Turned off, the
// ghost flies home the same way and the X spins away. Either flight turns round mid-air at a
// second tap. With Reduce Motion, the two simply cross-fade.

/// Where the ghost is: in its button in the corner, in the middle of the empty chat, or between.
@Observable
final class IncognitoFlight {
    /// The ghost's place in the corner button, on screen: watched, so a ghost in the air keeps to
    /// it if it moves.
    var corner: CGRect? = nil
    /// Where the ghost last stood in the middle of the empty chat, on screen. Kept once that ghost
    /// has gone, since one flying home from there still needs to know where it set off from.
    private(set) var middle: CGRect? = nil
    /// Between the two: neither end shows its own ghost.
    private(set) var flying = false
    /// Turned on, the ghost has left its button and waits for the middle to be laid out.
    private(set) var waiting = false
    /// 0 in the corner, 1 in the middle.
    private(set) var t: CGFloat = 0
    /// Counted, for the ghost in the middle to settle with a little bounce as it lands.
    private(set) var landings = 0
    /// The ghost standing in the middle now, by a name of its own: one still fading out as another
    /// arrives mustn't take the newcomer's place away as it goes.
    @ObservationIgnored private var standing: UUID? = nil
    @ObservationIgnored private var turn = 0

    /// The ghost has left, or is leaving, its button.
    var away: Bool { flying || waiting }

    /// A ghost in the middle has been laid out, or has moved.
    func laidOut(_ frame: CGRect, by ghost: UUID) {
        standing = ghost
        middle = frame
        if waiting {
            launch(to: 1)
        } else if !flying, t != 1 {
            // It's there already, as far as the flight knows, so a flight home starts from it.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { t = 1 }
        }
    }

    /// A ghost in the middle has gone. Where it stood is kept, for one flying home from there.
    func gone(_ ghost: UUID) {
        if standing == ghost { standing = nil }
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
            self.putAway()
        }
    }

    /// Incognito off: the ghost leaves the middle, or wherever it is in the air, for its button.
    func goOut() {
        if corner != nil, middle != nil, standing != nil || flying {
            launch(to: 0)
        } else {
            // Nothing in the middle to fly home from (a small screen with the keyboard up): the
            // button's own ghost simply comes back.
            putAway()
        }
    }

    /// Another chat: whatever was in the air is put away. The ghosts in the middle say for
    /// themselves when they come and go.
    func reset() {
        putAway()
    }

    /// Nothing in the air, and the ghost at home as far as the flight knows.
    private func putAway() {
        turn += 1
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            waiting = false
            flying = false
            t = 0
        }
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
                self.land(at: target)
            }
        }
    }

    /// Down at either end. In the middle the ghost there takes over unseen, being the same ghost
    /// in the same place; at home the button's own ghost pops up out of the small one as it fades.
    private func land(at target: CGFloat) {
        if target == 1 {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                flying = false
                landings += 1
            }
        } else {
            // The button's ghost pops on its own spring (see `IncognitoToggle`); this one only
            // fades, since a bouncing fade would flicker back.
            withAnimation(.easeOut(duration: 0.2)) { flying = false }
        }
        Haptics.soft()
    }
}

/// The ghost in the air, drawn over the whole chat, its bar included.
struct IncognitoFlightLayer: View {
    let flight: IncognitoFlight

    var body: some View {
        GeometryReader { geo in
            // Always there once the button has been laid out, and seen only in the air: so a
            // flight sets off from where the ghost was last drawn, even when it's shown and sent
            // on its way in the same moment.
            if let from = flight.corner {
                let o = geo.frame(in: .global).origin
                FlyingGhost(t: flight.t,
                            from: from.offsetBy(dx: -o.x, dy: -o.y),
                            to: (flight.middle ?? from).offsetBy(dx: -o.x, dy: -o.y))
                    .opacity(flight.flying ? 1 : 0)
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
        // At the corner it's half the button's ghost, the size that ghost shrinks to as this one
        // leaves and pops up from as this one lands.
        let near = from.width * 0.5
        let size = max(8, near + (to.width - near) * t)
        MarkView(.ghost, size: size, filled: true)
            .foregroundStyle(Color.qInk)
            .scaleEffect(1 + 0.16 * sin(.pi * s))
            .rotationEffect(.degrees(Double(sin(s * .pi * 3) * 14 * (1 - s))))
            .position(at)
    }
}
