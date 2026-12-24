import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// The foot of the screen in 2.0: a floating island of glass holding the three places (Chats,
// Projects, Images), and beside it New chat, an accent circle. Touch the island and the place's name
// rises above your finger; slide along it and the lens follows, felt as it passes each place, and
// letting go opens the one under it; hold still on one and its recent items rise over it. Inside a
// chat the island folds into a circle at the left, beside the message box: tap the circle to go
// back, or hold it for your recent chats.

// MARK: - Measures

/// The measures the island and the message box share, so the two sit on one line.
nonisolated enum ChromeMetrics {
    /// The island's height, and the folded circle's, New chat's and the folded box's.
    static let height: CGFloat = 54
    /// One place's slot in the island: a little wider than tall, so the lens reads as a pill.
    static let slot: CGFloat = 64
    static let side: CGFloat = 16
    /// Between the folded circle and the message box beside it.
    static let gap: CGFloat = 10
    static let islandWidth: CGFloat = slot * 3
    /// Where the message box starts in a chat, clear of the circle.
    static let besideCircle: CGFloat = side + height + gap
    /// How far the island and the folded box stand above the screen's bottom edge, down beside the
    /// home indicator.
    static let restBottom: CGFloat = 26
    /// How far above the island the foot of a place starts to soften into it (see `Island.edge`).
    static let edgeAbove: CGFloat = 28

    /// The same, for a phone at hand: on one without a home indicator, a small margin instead.
    static func bottom(homeInset: CGFloat) -> CGFloat {
        homeInset > restBottom - Space.s ? restBottom : Space.s
    }

    /// How far a place's page has to keep its content above the bottom safe area to clear the
    /// island and the softening above it, so the end of a list rests clear of both.
    static func clearance(homeInset: CGFloat) -> CGFloat {
        max(0, bottom(homeInset: homeInset) + height - homeInset) + edgeAbove
    }
}

extension View {
    /// Room at the foot of a place's page for the island floating there, the page softening into
    /// it as it scrolls under, as it would under a tab bar.
    func clearsIsland(_ shown: Bool = true) -> some View { modifier(IslandClearance(shown: shown)) }
}

private struct IslandClearance: ViewModifier {
    let shown: Bool
    @State private var homeInset = HomeIndicator.inset

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if shown {
                    Color.clear
                        .frame(height: ChromeMetrics.clearance(homeInset: homeInset))
                        .allowsHitTesting(false)
                }
            }
            .background { HomeIndicator.Probe(inset: $homeInset) }
    }
}

/// What the foot of the screen needs from the chat in front.
@Observable
final class ChromeState {
    /// The message box has the keyboard: the circle steps down out of its way.
    var boxFocused = false
    /// How tall the message box stands away from the keyboard: one line folded, more with a draft
    /// in it. New chat stretches to this as it becomes the box.
    var boxHeight: CGFloat = ChromeMetrics.height
    /// The strip of photos is up over the box: the circle goes soft beside it, and a tap anywhere
    /// else puts the strip away.
    var photoRow = false
    /// The photo grid is open under the box. A swipe back puts it away, as it does the keyboard.
    var photoGrid = false
}

// MARK: - Island

/// The island, the folded circle and New chat. One live value, `progress`, carries them between a
/// place (0) and a chat (1), the same display-link value that slides the chat in (see `ChatStage`),
/// so the island folds exactly as far as the chat has come, under a finger or not, with no
/// `Animatable` view machinery between them. A second, `collapse`, tucks the island into the place
/// you're on as a place is scrolled on down (see `PlaceScroll`): only ever 0 or 1, animated on its
/// own spring strictly on the pieces that tuck (`edge`, `lens`, `marks`). The island has no bar of
/// its own: its marks stand over the foot of the page, and the only glass is the lens behind the
/// place you're on, which is also what closes into the circle at the left, folded beside a chat's
/// box or tucked away under a long list.
struct Island: View {
    let progress: CGFloat
    /// 0 whole, 1 tucked into the place you're on.
    let collapse: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(ChromeState.self) private var chrome
    @Environment(ChatStage.self) private var stage
    @Environment(PlaceScroll.self) private var places
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var touch = IslandTouch()
    @State private var homeInset = HomeIndicator.inset

    private typealias M = ChromeMetrics

    /// The lens's own share of the move into a chat: it closes over the first part and is done by
    /// the end.
    private var fold: CGFloat { reduceMotion ? clamp(progress) : clamp(progress / 0.82) }
    /// How far into the move the other places have gone: they fade quickly as the lens sets off,
    /// clear of New chat stretching into the box, and come back only as the island opens again.
    private var placesGone: CGFloat { reduceMotion ? 0.5 : 0.2 }
    private var placesShown: CGFloat { 1 - clamp(progress / placesGone) }
    /// Below this New chat is still a circle: the stretch into the box starts here (see `morph`).
    private static let stretchStart: CGFloat = 0.18
    private var foldedShown: CGFloat { clamp((progress - 0.35) / 0.4) }
    /// How far the lens has closed into the circle at the left, by either road.
    private var circled: CGFloat { 1 - (1 - fold) * (1 - clamp(collapse)) }

    /// Inside a chat, by what's been asked for rather than by how far the move has come, so a tap
    /// mid-way acts on where things are going.
    private var inChat: Bool { app.chatInFront != nil }
    /// Tucked away under a long list, as asked for, likewise.
    private var tucked: Bool { places.collapsed && !inChat }

    /// Out of the way: search has the screen, Chats is selecting with its own bar, or the message
    /// box has the keyboard.
    private var steppedDown: Bool {
        app.searchOpen || (app.selectingChats && !inChat) || (inChat && chrome.boxFocused)
    }

    /// Stepped down, everything sinks below the screen's edge as it fades.
    private var drop: CGFloat { steppedDown ? M.height + 40 : 0 }
    private var dropAnimation: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.5, bounce: 0) }
    private var collapseAnimation: Animation { reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.44, bounce: 0.14) }

    /// The strip of photos is up over the box, inside a chat.
    private var soft: Bool { inChat && chrome.photoRow }
    private var softAnimation: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.34, bounce: 0) }

    private var here: Int { Place.allCases.firstIndex(of: app.place) ?? 0 }
    /// The place the lens is behind: the one under a sliding finger, or the one you're on.
    private var lit: Int { touch.phase == .slide ? touch.index : here }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let top = geo.size.height - M.bottom(homeInset: homeInset) - M.height
            ZStack(alignment: .topLeading) {
                edge(width: w, height: geo.size.height, top: top)
                footGuard(width: w, height: geo.size.height, top: top)
                newChat(width: w, top: top)
                // Always here, and clear until there's something to put away: fading out, it takes
                // no taps (see `TapCover`).
                Color.qBase.opacity(touch.recents != nil ? 0.45 : 0)
                    .frame(width: w, height: geo.size.height)
                    .contentShape(.rect)
                    .onTapGesture { dismissRecents() }
                    .allowsHitTesting(touch.recents != nil)
                    .accessibilityLabel("Close")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHidden(touch.recents == nil)
                lens(width: w, top: top)
                marks(width: w, top: top)
                folded(top: top)
                touchArea(width: w, top: top)
                namePill(width: w, top: top)
                ZStack { recents(width: w, top: top) }
                    .allowsHitTesting(touch.recents != nil)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .background { HomeIndicator.Probe(inset: $homeInset) }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.quick, value: touch.recents)
        // Leaving for a chat, or search, or selecting, lets go of anything a finger left up.
        .onChange(of: app.chatInFront) { dismissRecents() }
        .onChange(of: steppedDown) { _, down in if down { dismissRecents() } }
    }

    // MARK: Island

    /// The foot of a place softening into the page under the island, so the marks read over
    /// whatever scrolls beneath them. Tucked away, the island lets the page show between its two
    /// circles.
    private func edge(width w: CGFloat, height h: CGFloat, top: CGFloat) -> some View {
        let from = top - M.edgeAbove
        return LinearGradient(stops: [
            .init(color: Color.qBase.opacity(0), location: 0),
            .init(color: Color.qBase.opacity(0.84), location: 0.3),
            .init(color: Color.qBase, location: 0.5),
        ], startPoint: .top, endPoint: .bottom)
        .frame(width: w, height: max(0, h - from))
        .offset(y: from)
        .opacity(Double(placesShown * (1 - clamp(collapse))) * (steppedDown ? 0 : 1))
        .animation(collapseAnimation, value: collapse)
        .animation(.easeOut(duration: 0.2), value: steppedDown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Beside the open island the foot of the page is all but hidden, and a tap there takes nothing
    /// under it, as a bar's background doesn't: the rows it would open can't be seen. Tucked away,
    /// the page shows between the circles and takes its own taps again.
    private func footGuard(width w: CGFloat, height h: CGFloat, top: CGFloat) -> some View {
        Color.clear
            .frame(width: w, height: max(0, h - top))
            .contentShape(.rect)
            .onTapGesture {}
            .offset(y: top)
            .allowsHitTesting(!inChat && !tucked && !steppedDown)
            .accessibilityHidden(true)
    }

    /// The glass behind the place you're on: a pill in the open island, under the finger as it
    /// slides, and the circle at the left the island closes into.
    private func lens(width w: CGFloat, top: CGFloat) -> some View {
        let unfoldedX = (w - M.islandWidth) / 2
        let sliding = touch.phase == .slide
        let lensWidth = M.slot - 2
        // Along the open island: under the finger while it slides, otherwise behind the place lit.
        let along = sliding ? clamp(touch.x - lensWidth / 2, 1, M.islandWidth - lensWidth - 1) : CGFloat(lit) * M.slot + 1
        let k = circled
        // Pressed, the circle gives a little under the finger, as glass does.
        let pressed = touch.mode != .open && touch.phase == .down
        return Color.clear
            .frame(width: lerp(lensWidth, M.height, k), height: lerp(M.height - 4, M.height, k))
            .glassEffect(.regular, in: .capsule)
            .scaleEffect(x: sliding ? touch.stretch : 1, y: 1)
            .animation(.spring(duration: 0.3, bounce: 0), value: touch.stretch)
            .scaleEffect(pressed ? 0.92 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.25), value: pressed)
            .offset(x: lerp(unfoldedX + along, M.side, k), y: lerp(top + 2, top, k) + drop)
            .animation(sliding ? nil : (reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.45, bounce: 0.18)), value: along)
            .animation(collapseAnimation, value: collapse)
            .blur(radius: soft && !reduceMotion ? 5 : 0)
            .opacity(steppedDown ? 0 : (soft ? 0.55 : 1))
            .animation(softAnimation, value: soft)
            .animation(dropAnimation, value: steppedDown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The three places. The one you're on rides the lens into the circle; the others are drawn a
    /// little way after it, shrinking, and fade, as if gathered into it.
    private func marks(width w: CGFloat, top: CGFloat) -> some View {
        let unfoldedX = (w - M.islandWidth) / 2
        let k = circled
        let centre = CGPoint(x: M.side + M.height / 2, y: top + M.height / 2)
        let pressing = touch.mode == .open && (touch.phase == .down || touch.phase == .press) ? touch.index : nil
        return ZStack(alignment: .topLeading) {
            ForEach(Array(Place.allCases.enumerated()), id: \.element) { i, place in
                let mine = i == here
                let spot = CGPoint(x: unfoldedX + (CGFloat(i) + 0.5) * M.slot, y: top + M.height / 2)
                let at = mine ? lerp(spot, centre, k) : lerp(spot, centre, 0.3 * clamp(collapse))
                slot(place, lit: i == lit, pressed: pressing == i, anchor: spot.x)
                    .scaleEffect(mine ? 1 : 1 - 0.25 * clamp(collapse))
                    .opacity(mine ? 1 - foldedShown : (1 - clamp(collapse / 0.45)) * placesShown)
                    .position(x: at.x, y: at.y + drop)
            }
        }
        .animation(collapseAnimation, value: collapse)
        .opacity(steppedDown ? 0 : 1)
        .animation(dropAnimation, value: steppedDown)
        .allowsHitTesting(false)
    }

    private func slot(_ place: Place, lit: Bool, pressed: Bool, anchor: CGFloat) -> some View {
        let chosen = place == app.place
        return MarkView(place.mark, size: 27, filled: true)
            .foregroundStyle(lit ? Color.qAccent : Color.qInk.opacity(0.4))
            .animation(Motion.quick, value: lit)
            // Pressed, the place sinks a little under the finger before anything else happens.
            .scaleEffect(pressed ? 0.86 : 1)
            .animation(.spring(duration: 0.26, bounce: 0.3), value: pressed)
            .frame(width: M.slot, height: M.height)
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.title)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint(tucked && chosen ? "Shows all three places" : "")
            .accessibilityAction { tucked ? expand() : choose(place) }
            .accessibilityAction(named: Text(Self.recentsTitle(place))) {
                showRecents(place, anchor: tucked ? M.side + M.height / 2 : anchor, centred: !tucked)
            }
            .accessibilityHidden(inChat || (tucked && !chosen))
    }

    /// Folded beside a chat's box, the mark of the place the chat goes back to, and a dot when a
    /// reply has come in to another chat.
    private func folded(top: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            MarkView(app.place.foldedMark, size: 25, line: 1.5)
                .foregroundStyle(Color.qInk)
                .frame(width: M.height, height: M.height)
            if waitingElsewhere {
                Circle()
                    .fill(Color.qAccent)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(Color.qRaised, lineWidth: 2))
                    .offset(x: -9, y: 8)
                    .transition(.pop)
            }
        }
        .frame(width: M.height, height: M.height)
        // The whole circle, for VoiceOver to find under a finger: without it only the mark in its
        // middle was the button.
        .contentShape([.interaction, .accessibility], .circle)
        .opacity(foldedShown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Back to \(app.place.title)")
        .accessibilityValue(waitingElsewhere ? "A new reply" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { goBack() }
        .accessibilityAction(named: Text("Recent chats")) { showRecents(.chats, anchor: M.side + M.height / 2, centred: false) }
        .accessibilityHidden(!inChat)
        .offset(x: M.side, y: top + drop)
        .blur(radius: soft && !reduceMotion ? 5 : 0)
        .opacity(steppedDown ? 0 : (soft ? 0.55 : 1))
        .animation(softAnimation, value: soft)
        .animation(dropAnimation, value: steppedDown)
        .allowsHitTesting(false)
    }

    /// Where a finger finds the island: the whole of it open, or the circle when it's closed.
    private func touchArea(width w: CGFloat, top: CGFloat) -> some View {
        let unfoldedX = (w - M.islandWidth) / 2
        let round = inChat || tucked
        let rect = round ? CGRect(x: M.side, y: top, width: M.height, height: M.height)
                         : CGRect(x: unfoldedX, y: top, width: M.islandWidth, height: M.height)
        return Color.clear
            .frame(width: rect.width, height: rect.height)
            .contentShape(.rect)
            .gesture(IslandFinger { finger($0, unfoldedX: unfoldedX) })
            .offset(x: rect.minX, y: rect.minY + drop)
            // Soft, a tap on it falls through to the box's row, which puts the strip away.
            .allowsHitTesting(!steppedDown && !soft)
            .accessibilityHidden(true)
    }

    /// A reply has come in to another chat while you're in one: a dot on the circle says so.
    private var waitingElsewhere: Bool {
        inChat && app.chats.contains { $0.unread == true && $0.id != app.chatInFront }
    }

    // MARK: New chat

    /// The accent circle at the right of a place. As a chat comes in it becomes the message box:
    /// it stretches left along the foot of the screen, its accent giving way to the box's glass,
    /// and hands over to the box itself as it lands (see `BoxArrival`). Going back, the box shrinks
    /// into it again. The bar folds over the first part of the move and the box widens over the
    /// last, so the two never cross.
    @ViewBuilder
    private func newChat(width w: CGFloat, top: CGFloat) -> some View {
        // Until the stretch starts the circle is New chat itself, so coming back from a chat it
        // takes a tap as soon as it's a circle again, not once it has quite settled.
        let circle = progress < Self.stretchStart
        // Nothing stretches with Reduce Motion, nor while the box goes with its chat (see
        // `ChatStage.boxRides`): the circle simply fades as the chat comes and goes.
        let plain = reduceMotion || stage.boxRides
        if !circle && !plain && progress < 1 && !steppedDown {
            morph(width: w, top: top)
        }
        NewChatButton(projectId: projectInFront, style: .circle)
            .offset(x: w - M.side - M.height, y: top + (steppedDown ? M.height + 40 : 0))
            // Otherwise the stretching circle stands in for it once the stretch starts, drawn
            // exactly as it is until then.
            .opacity(steppedDown ? 0 : (plain ? 1 - progress : (circle ? 1 : 0)))
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.5, bounce: 0), value: steppedDown)
            .allowsHitTesting(!inChat && !steppedDown)
            .accessibilityHidden(inChat)
    }

    /// New chat on its way to being the message box, `progress` of the way there.
    private func morph(width w: CGFloat, top: CGFloat) -> some View {
        let m = smoothstep(clamp((progress - Self.stretchStart) / (1 - Self.stretchStart)))
        let boxHeight = max(M.height, chrome.boxHeight)
        let circle = CGRect(x: w - M.side - M.height, y: top, width: M.height, height: M.height)
        let box = CGRect(x: M.besideCircle, y: top + M.height - boxHeight,
                         width: max(M.height, w - M.besideCircle - M.side), height: boxHeight)
        let r = CGRect(x: lerp(circle.minX, box.minX, m), y: lerp(circle.minY, box.minY, m),
                       width: lerp(circle.width, box.width, m), height: lerp(circle.height, box.height, m))
        let shape = RoundedRectangle(cornerRadius: min(Radius.composer, r.height / 2), style: .continuous)
        // The accent goes over the first half of the stretch, the plus sooner still.
        let accent = 1 - clamp(m / 0.55)
        return ZStack {
            shape.fill(Color.clear)
                .glassEffect(.regular, in: shape)
            shape.fill(Color.qAccent)
                .opacity(accent)
            MarkView(.newChat, size: 26, line: 1.7)
                .foregroundStyle(Color.qOnAccent)
                .opacity(1 - clamp(m / 0.3))
        }
        .overlay {
            shape.strokeBorder(Color.qInk.opacity(0.07 * (1 - accent)), lineWidth: 1)
        }
        .frame(width: r.width, height: r.height)
        .shadow(color: .black.opacity(0.16 * accent), radius: 10, y: 5)
        .offset(x: r.minX, y: r.minY)
        // Handing over to the box as it lands, the box coming in as this goes.
        .opacity(1 - clamp((progress - BoxArrival.handover) / (1 - BoxArrival.handover)))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The project whose page is showing, for New chat to start its chat there.
    private var projectInFront: String? {
        if case .project(let id)? = app.path.last { return id }
        return nil
    }

    // MARK: Names

    /// The place's name above the finger, as in Claude's bar, the island's own ink turned over.
    @ViewBuilder
    private func namePill(width w: CGFloat, top: CGFloat) -> some View {
        if !inChat, touch.mode == .open, touch.phase == .press || touch.phase == .slide {
            let name = Place.allCases[touch.index].title
            let unfoldedX = (w - M.islandWidth) / 2
            let fingerX = touch.phase == .slide ? unfoldedX + touch.x : unfoldedX + (CGFloat(touch.index) + 0.5) * M.slot
            let estimate = CGFloat(name.count) * 8.4 + 32
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.qBase)
                .contentTransition(.opacity)
                .padding(.horizontal, Space.l)
                .frame(height: 32)
                .background(Capsule().fill(Color.qInk))
                .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
                .fixedSize()
                .animation(Motion.quick, value: name)
                .position(x: clamp(fingerX, 10 + estimate / 2, w - 10 - estimate / 2), y: top - 10 - 16)
                .animation(touch.phase == .slide ? .interactiveSpring(duration: 0.14) : nil, value: fingerX)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.7, anchor: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Recent items

    @ViewBuilder
    private func recents(width w: CGFloat, top: CGFloat) -> some View {
        if let r = touch.recents {
            let cardWidth: CGFloat = r.place == .projects ? 262 : 268
            // Over the open island it stands in the middle, above the whole island, as one of its
            // own; over the circle at the left, it starts above the circle.
            let x = r.centred ? ((w - cardWidth) / 2).rounded() : clamp(r.anchor - cardWidth / 2, 12, w - 12 - cardWidth)
            // Grown from the place that was held, wherever the card has had to sit to fit. It grows
            // as part of the full-width strip it stands in, so the point is measured across that
            // strip rather than the card. It springs up, so it's seen the moment the hold is felt.
            let from = UnitPoint(x: clamp(r.anchor / max(w, 1)), y: 1)
            let grow: AnyTransition = reduceMotion ? .opacity : .asymmetric(
                insertion: AnyTransition.scale(scale: 0.86, anchor: from).combined(with: .opacity)
                    .animation(.spring(duration: 0.28, bounce: 0.2)),
                removal: AnyTransition.scale(scale: 0.94, anchor: from).combined(with: .opacity))
            RecentsCard(place: r.place, pick: { dismissRecents() })
                .frame(width: cardWidth)
                .padding(.leading, x)
                .frame(width: w, height: max(0, top - 10), alignment: .bottomLeading)
                .transition(grow)
                .id(r.place)
        }
    }

    static func recentsTitle(_ place: Place) -> String {
        switch place {
        case .chats: "Recent chats"
        case .projects: "Recent projects"
        case .images: "Recent images"
        }
    }

    // MARK: Touch

    /// One finger for the whole island (see `IslandFinger`). Open: a tap chooses, a slide moves the
    /// lens with the finger, a still hold lists the place's recent items. Tucked away: a tap brings
    /// the island back, a hold lists the place's recent items. Folded beside a chat: a tap goes
    /// back, a hold lists recent chats.
    private func finger(_ f: IslandFinger.Event, unfoldedX: CGFloat) {
        switch f.phase {
        case .began:
            rigNote("island down, in chat \(inChat), progress \(progress)")
            // Each touch starts afresh, whatever became of the one before.
            touch.ignoring = false
            stage.agree()
            if !inChat, progress > placesGone {
                // Landing as the island opens out of a chat, before its places are back, it's a
                // second tap on the way back: the move goes on, and the touch does nothing.
                touch.ignoring = true
                return
            }
            // The island holds its shape under the finger, whatever the list does.
            places.pinned = true
            begin(at: f.start.x, mode: inChat ? .folded : (tucked ? .tucked : .open), origin: unfoldedX, age: f.age)
        case .moved:
            guard !touch.ignoring, touch.phase != nil else { return }
            let dx = f.location.x - f.start.x
            if touch.mode != .open {
                // Still a tap for as long as it's on the circle, or near it, however a thumb rolls
                // on the way: only moved well off it, or taken up by the chat as a swipe back, is
                // it something else, to the end of the touch.
                let near = CGRect(x: 0, y: 0, width: M.height, height: M.height).insetBy(dx: -IslandTouch.stray, dy: -IslandTouch.stray)
                if touch.phase == .down, !near.contains(f.location) || stage.held {
                    touch.cancel()
                    touch.ignoring = true
                }
                return
            }
            move(to: f.location.x, translation: dx, origin: unfoldedX)
        case .ended:
            rigNote("island up, ignoring \(touch.ignoring), \(touch.phase.map { "\($0)" } ?? "over")")
            places.pinned = false
            if touch.ignoring {
                touch.ignoring = false
                return
            }
            end()
        case .cancelled:
            // Taken away by the system: nothing is chosen, and no name or timer is left behind.
            // Recent items a hold raised stay up, as they do when the finger lifts.
            places.pinned = false
            touch.ignoring = false
            touch.finish()
        }
    }

    /// `origin` is where the open island starts across the screen, for the recent items to grow
    /// from the place that was held. `age` is how long the finger has already been down: the name
    /// and the hold are timed from when it landed, not from when the touch was first heard of.
    private func begin(at x: CGFloat, mode: IslandTouch.Mode, origin: CGFloat, age: TimeInterval) {
        Haptics.prepare()
        touch.begin(at: x, index: mode == .open ? slotIndex(x) : here, mode: mode)
        touch.after(max(0, IslandTouch.nameDelay - age)) { t in
            if t.phase == .down, t.mode == .open { t.phase = .press }
        }
        touch.after(max(0, IslandTouch.holdDelay - age)) { [self] t in
            guard t.phase == .down || t.phase == .press else { return }
            t.phase = .held
            Haptics.tap()
            switch t.mode {
            case .folded:
                showRecents(.chats, anchor: M.side + M.height / 2, centred: false)
            case .tucked:
                showRecents(app.place, anchor: M.side + M.height / 2, centred: false)
            case .open:
                showRecents(Place.allCases[t.index], anchor: origin + (CGFloat(t.index) + 0.5) * M.slot, centred: true)
            }
        }
    }

    private func move(to x: CGFloat, translation: CGFloat, origin: CGFloat) {
        let i = slotIndex(x)
        switch touch.phase {
        case .held:
            // Held, moving onto another place lists that one's recent items instead.
            if i != touch.index {
                touch.index = i
                Haptics.selection()
                showRecents(Place.allCases[i], anchor: origin + (CGFloat(i) + 0.5) * M.slot, centred: true)
            }
        case .down, .press:
            if abs(translation) > IslandTouch.slop {
                touch.cancelTimers()
                touch.phase = .slide
                touch.track(x)
            }
        case .slide:
            touch.track(x)
            if i != touch.index {
                touch.index = i
                Haptics.selection()
            }
        case nil:
            break
        }
    }

    private func end() {
        let phase = touch.phase
        let index = touch.index
        let mode = touch.mode
        touch.finish()
        switch phase {
        case .held, nil:
            // The finger lifts from a hold and the recent items stay up, to be picked from.
            break
        case .down, .press, .slide:
            // A place chosen, or the way back, puts away recent items an earlier hold left up.
            dismissRecents()
            switch mode {
            case .folded: goBack()
            case .tucked: expand()
            case .open: choose(Place.allCases[index])
            }
        }
    }

    private func slotIndex(_ x: CGFloat) -> Int {
        Int(clamp(x / M.slot, 0, CGFloat(Place.allCases.count) - 0.001))
    }

    // MARK: Actions

    /// A place chosen: opened from its root. The one already chosen, tapped again, goes back to
    /// its root from a project's page, or at its root back up to its top, as a tab bar's does.
    private func choose(_ place: Place) {
        if place == app.place {
            if !app.path.isEmpty {
                Haptics.selection()
                app.path = []
            } else {
                places.scrollToTop()
                places.expand()
            }
            return
        }
        Haptics.selection()
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.18)) { app.openPlace(place) }
    }

    private func goBack() {
        Haptics.selection()
        app.closeChat()
    }

    /// Tucked away, the island comes back whole at a tap.
    private func expand() {
        Haptics.selection()
        places.expand()
    }

    private func showRecents(_ place: Place, anchor: CGFloat, centred: Bool) {
        touch.recents = IslandTouch.Recents(place: place, anchor: anchor, centred: centred)
    }

    private func dismissRecents() {
        if touch.recents != nil { touch.recents = nil }
    }
}

private func clamp(_ v: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat { min(hi, max(lo, v)) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
private func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t)) }
/// Eased at both ends, for a shape that sets off and lands gently whatever drives it.
private func smoothstep(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

// MARK: - The box arriving

/// The message box at the foot of a chat, held still on the screen while the chat slides in or away
/// under it, and shown only as New chat, stretching into it, lands (see `Island.morph`). Its own
/// small view, reading the live display-link progress directly, so moving the chat redraws this
/// and not the chat.
struct ArrivingBox<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(ChatStage.self) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let withChat = reduceMotion || stage.boxRides
        let progress = stage.progress
        content
            .offset(x: withChat ? 0 : -(1 - progress) * stage.width)
            .opacity(withChat ? 1 : Double(clamp((progress - BoxArrival.handover) / (1 - BoxArrival.handover))))
    }
}

/// Constants shared between `ArrivingBox` and `Island.morph`.
nonisolated enum BoxArrival {
    /// How far in the chat has come when New chat starts handing over to the box.
    static let handover: CGFloat = 0.86
}

/// A finger on the island: where it is, what it's doing, and the recent items it has raised.
@Observable
final class IslandTouch {
    enum Phase { case down, press, slide, held }
    /// What the finger landed on: the open island, the circle it's tucked into under a long
    /// list, or the circle folded beside a chat's box.
    enum Mode { case open, tucked, folded }

    struct Recents: Equatable {
        let place: Place
        /// Where across the screen the card grows from: the held place, or the circle.
        let anchor: CGFloat
        /// Stood in the middle, over the open island, rather than over the circle.
        let centred: Bool
    }

    /// How long a finger rests on the island before the place's name rises above it, so a quick
    /// tap doesn't flash the name.
    static let nameDelay: Double = 0.14
    /// How long a finger holds still on a place before its recent items rise: soon enough to feel
    /// like a hold rather than a wait, and still well past the end of a tap.
    static let holdDelay: Double = 0.3
    /// How far along the island a finger can drift and still be holding still, as UIKit's own
    /// long press allows: a thumb pressing down on a place rolls a few points. Farther, it's sliding.
    static let slop: CGFloat = 10
    /// How far off the circle a finger can lift and still have tapped it.
    static let stray: CGFloat = 22

    var phase: Phase? = nil
    var mode: Mode = .open
    /// The place under the finger.
    var index = 0
    /// The finger, across the open island.
    var x: CGFloat = 0
    /// The lens stretches a little as it's moved quickly, as the system's does.
    var stretch: CGFloat = 1
    var recents: Recents? = nil
    /// A touch that does nothing, to the end of it (see `Island.press`).
    @ObservationIgnored var ignoring = false
    @ObservationIgnored private var lastX: CGFloat = 0
    @ObservationIgnored private var lastTime: TimeInterval = 0
    @ObservationIgnored private var timers: [Task<Void, Never>] = []

    func begin(at x: CGFloat, index: Int, mode: Mode) {
        cancelTimers()
        phase = .down
        self.mode = mode
        self.index = index
        self.x = x
        lastX = x
        lastTime = CACurrentMediaTime()
        stretch = 1
    }

    /// Runs `step` a moment from now, unless the touch has ended or moved on by then.
    func after(_ seconds: Double, _ step: @escaping (IslandTouch) -> Void) {
        timers.append(Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            step(self)
        })
    }

    func track(_ x: CGFloat) {
        let now = CACurrentMediaTime()
        let speed = abs(x - lastX) / max(0.008, now - lastTime)
        lastX = x
        lastTime = now
        self.x = x
        stretch = 1 + min(0.16, speed / 1000 * 0.12)
    }

    func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers = []
    }

    func cancel() {
        cancelTimers()
        phase = nil
        stretch = 1
    }

    func finish() {
        cancelTimers()
        phase = nil
        stretch = 1
    }
}

// MARK: - The finger

/// The island's touch, straight from UIKit. It begins the moment a finger lands, rather than once
/// SwiftUI has seen it move (a still thumb, held for recent items, can rest a long while before
/// it stirs), follows that one finger until it lifts, and says plainly when the system takes the
/// touch away. It also says how long the finger had been down by the time the touch reached the
/// island, so a touch that took a moment on its way in still counts its whole hold.
struct IslandFinger: UIGestureRecognizerRepresentable {
    enum Phase { case began, moved, ended, cancelled }

    struct Event {
        let phase: Phase
        /// Where the finger is, and where it landed, in the island's touch area.
        let location: CGPoint
        let start: CGPoint
        /// How long the finger has been down, by the touch's own clock.
        let age: TimeInterval
    }

    let handle: (Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> FingerRecognizer {
        let finger = FingerRecognizer()
        finger.cancelsTouchesInView = false
        finger.delaysTouchesBegan = false
        finger.delaysTouchesEnded = false
        return finger
    }

    func handleUIGestureRecognizerAction(_ finger: FingerRecognizer, context: Context) {
        let at = context.converter.localLocation
        let phase: Phase
        switch finger.state {
        case .began:
            finger.start = at
            phase = .began
        case .changed: phase = .moved
        case .ended: phase = .ended
        case .cancelled, .failed: phase = .cancelled
        default: return
        }
        handle(Event(phase: phase, location: at, start: finger.start, age: finger.age))
    }
}

/// One finger, from landing to lifting, in nobody's way: a second finger is ignored, and nothing
/// else is held up or cancelled by it.
final class FingerRecognizer: UIGestureRecognizer {
    /// Where the finger landed, in the island's touch area (see `IslandFinger`).
    var start: CGPoint = .zero
    private weak var finger: UITouch?
    /// When the finger landed, on the same clock as `CACurrentMediaTime`.
    private var landed: TimeInterval = 0

    /// How long the finger has been down.
    var age: TimeInterval {
        guard landed > 0 else { return 0 }
        return min(1, max(0, CACurrentMediaTime() - landed))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        for t in touches {
            if finger == nil, state == .possible {
                finger = t
                landed = t.timestamp
                state = .began
            } else if t !== finger {
                ignore(t, for: event)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let finger, touches.contains(finger), state == .began || state == .changed else { return }
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let finger, touches.contains(finger), state == .began || state == .changed else { return }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let finger, touches.contains(finger), state == .began || state == .changed else { return }
        state = .cancelled
    }

    override func reset() {
        super.reset()
        finger = nil
        landed = 0
    }

    override func location(in view: UIView?) -> CGPoint {
        finger?.location(in: view) ?? super.location(in: view)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

// MARK: - Recent items

/// What rises over the island when a place is held: your latest chats, projects or pictures.
private struct RecentsCard: View {
    let place: Place
    let pick: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(Island.recentsTitle(place))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.qInk2)
                .padding(.horizontal, Space.s)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.xxs)
                .accessibilityAddTraits(.isHeader)
            switch place {
            case .chats: chats
            case .projects: projects
            case .images: RecentImagesGrid(pick: { open(.images) })
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var chats: some View {
        let list = Array(app.chats.lazy.filter { !$0.archived && $0.id != app.chatInFront }.prefix(5))
        return VStack(spacing: 2) {
            if list.isEmpty {
                Text("Your chats will gather here.")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .padding(Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(list) { chat in
                Button {
                    pick()
                    app.openChat(chat.id)
                } label: {
                    HStack(spacing: 10) {
                        if let p = app.project(of: chat) {
                            Image(systemName: p.symbolName)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(p.tintColor)
                                .frame(width: 18, height: 18)
                        } else {
                            MarkView(.bubble, size: 17, line: 1.4)
                                .foregroundStyle(Color.qInk2)
                                .frame(width: 18, height: 18)
                        }
                        Text(chat.title)
                            .font(.subheadline)
                            .foregroundStyle(Color.qInk)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if app.sessions[chat.id]?.generating == true {
                            LiveDot(size: 5)
                        } else if chat.unread == true {
                            Circle().fill(Color.qAccent).frame(width: 7, height: 7)
                        }
                    }
                    .padding(.horizontal, Space.s)
                    .frame(minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(PanelRowStyle())
                .accessibilityValue(chat.unread == true ? "New reply" : "")
            }
        }
    }

    private var projects: some View {
        let list = Array(app.projects.prefix(3))
        return VStack(spacing: 2) {
            ForEach(list) { p in
                Button {
                    pick()
                    app.push(.project(p.id))
                } label: {
                    HStack(spacing: 10) {
                        ProjectTile(project: p, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name)
                                .displayFont { .system(.subheadline, weight: .semibold, design: $0) }
                                .foregroundStyle(Color.qInk)
                                .lineLimit(1)
                            Text(ProjectCard.summary(app.chats(inProject: p.id)))
                                .font(.caption)
                                .foregroundStyle(Color.qInk2)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.s)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(PanelRowStyle())
            }
            if !list.isEmpty {
                Rectangle()
                    .fill(Color.qRule)
                    .frame(height: 0.5)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xs)
            }
            Button {
                pick()
                app.newProjectAsked = true
                app.openPlace(.projects)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.qInk2)
                        .frame(width: 28, height: 28)
                        .overlay {
                            RoundedRectangle(cornerRadius: ProjectTile.radius(28), style: .continuous)
                                .strokeBorder(Color.qInk2.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    Text("New project")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.qInk)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.s)
                .frame(minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(PanelRowStyle())
        }
    }

    private func open(_ place: Place) {
        pick()
        app.openPlace(place)
    }
}

/// The latest pictures the models have drawn, three across, from what Images found last (looked
/// for again if that was a while ago).
private struct RecentImagesGrid: View {
    let pick: () -> Void
    @Environment(AppModel.self) private var app
    private let recent = RecentImages.shared

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
        Group {
            if recent.loaded && recent.items.isEmpty {
                Text("When a model draws something, it's kept here as well as in its chat.")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.s)
            } else {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(0..<6, id: \.self) { i in
                        let item = i < recent.items.count ? recent.items[i] : nil
                        Button(action: pick) {
                            Color.qSunken
                                .aspectRatio(1, contentMode: .fill)
                                .overlay {
                                    if let item, let img = recent.thumbs[item.id] {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .transition(.opacity)
                                    }
                                }
                                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                                .contentShape(.rect)
                        }
                        .buttonStyle(PressableStyle(scale: 0.96))
                        .disabled(item == nil && recent.loaded)
                        .opacity(item == nil && recent.loaded ? 0 : 1)
                        .accessibilityLabel("A recent image")
                        .accessibilityHint("Opens Images")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }
        }
        .task { await recent.refresh(app) }
    }
}

/// The latest drawn pictures and their thumbnails, kept between looks so holding Images shows them
/// at once. Images refreshes it whenever it reads them all.
@Observable
final class RecentImages {
    static let shared = RecentImages()
    private(set) var items: [DrawnImage] = []
    private(set) var thumbs: [String: UIImage] = [:]
    private(set) var loaded = false
    @ObservationIgnored private var readAt: Date = .distantPast

    /// What Images has just read, newest first.
    func take(_ found: [(DrawnImage, UIImage?)]) {
        let latest = Array(found.prefix(6))
        items = latest.map(\.0)
        var t: [String: UIImage] = [:]
        for (item, img) in latest { if let img { t[item.id] = img } }
        thumbs = t
        loaded = true
        readAt = Date()
    }

    /// Read again if it's been a minute. Only a read that finishes counts (`take` notes the time),
    /// so one cut short as the card goes leaves the next card to read.
    func refresh(_ app: AppModel) async {
        guard Date().timeIntervalSince(readAt) > 60 else { return }
        let ids = Set(app.chats.map(\.id))
        await app.store.flush()
        let found = await DrawnImageScan.run(in: app.store.messagesDir, chats: ids, thumbnail: 240)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.quick) { take(found) }
    }
}

// MARK: - New chat

/// New chat: tap for a fresh chat; hold for an incognito chat, one in a project, or one started from
/// a persona. Given a project (a chat in one, or the project's own page), the new chat starts there
/// too, with a way out of it in the menu. In a bar it's a glyph in the ink; at the foot of a place,
/// the accent circle beside the island.
struct NewChatButton: View {
    enum Style { case glyph, circle }

    var projectId: String? = nil
    var style: Style = .glyph
    @Environment(AppModel.self) private var app

    var body: some View {
        let project = app.project(projectId)
        Menu {
            if let project {
                Button { app.startNewChat(projectId: project.id) } label: {
                    Label("New chat in \(project.name)", systemImage: "square.and.pencil")
                }
                Button { app.startNewChat(incognito: true, projectId: project.id) } label: {
                    Label("Incognito chat", image: "Ghost")
                }
                Button { app.startNewChat() } label: {
                    Label("New chat outside project", systemImage: "tray")
                }
            } else {
                Button { app.startNewChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
                Button { app.startNewChat(incognito: true) } label: { Label("Incognito chat", image: "Ghost") }
                if !app.folders.isEmpty {
                    Menu {
                        ForEach(app.projects) { p in
                            Button { app.startNewChat(projectId: p.id) } label: { Label(p.name, systemImage: p.symbolName) }
                        }
                    } label: {
                        Label("In a project", systemImage: "folder")
                    }
                }
            }
            if !app.presets.isEmpty {
                Section("Personas") {
                    ForEach(app.presets) { p in
                        Button { app.startNewChat(persona: p, projectId: project?.id) } label: { Text("\(p.icon ?? "◦")  \(p.name)") }
                    }
                }
            }
            Divider()
            Button { app.push(.section(.prompts)) } label: { Label("Manage personas", systemImage: "person.crop.rectangle.stack") }
        } label: {
            switch style {
            case .glyph:
                MarkView(.newChat, size: 23, line: 1.6)
            case .circle:
                MarkView(.newChat, size: 26, line: 1.7)
                    .foregroundStyle(Color.qOnAccent)
                    .frame(width: ChromeMetrics.height, height: ChromeMetrics.height)
                    .background(Color.qAccent, in: .circle)
                    .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                    .contentShape(.circle)
            }
        } primaryAction: {
            Haptics.tap()
            app.startNewChat(projectId: project?.id)
        }
        .menuIndicator(.hidden)
        // In a bar it's a glyph like the others, in the ink; the circle keeps its own colours.
        .tint(style == .glyph ? Color.qInk : nil)
        .accessibilityLabel(project.map { "New chat in \($0.name)" } ?? "New chat")
        .accessibilityHint("Hold for incognito, a persona or a project")
    }
}
