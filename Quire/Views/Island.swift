import SwiftUI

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

    /// The same, for a phone at hand: on one without a home indicator, a small margin instead.
    static func bottom(homeInset: CGFloat) -> CGFloat {
        homeInset > restBottom - Space.s ? restBottom : Space.s
    }

    /// How far a place's page has to keep its content above the bottom safe area to clear the
    /// island, with a little air.
    static func clearance(homeInset: CGFloat) -> CGFloat {
        max(0, bottom(homeInset: homeInset) + height - homeInset) + Space.m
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

/// The island, the folded circle and New chat. One value, `progress`, carries them between a place
/// (0) and a chat (1), the same value that slides the chat in (see `ChatStage`), so the island
/// folds exactly as far as the chat has come, under a finger or not. The bar folds first and the
/// circle settles last; coming back, it unfolds as the chat leaves.
struct Island: View, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(ChromeState.self) private var chrome
    @Environment(ChatStage.self) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var touch = IslandTouch()
    /// A finger is on the bar, as SwiftUI keeps it: false again however the touch ends, including
    /// a touch the system takes away, which `onEnded` never hears of.
    @GestureState private var touching = false
    @State private var homeInset = HomeIndicator.inset

    private typealias M = ChromeMetrics

    /// The bar's own share of the move: it folds over the first part and is done by the end.
    private var fold: CGFloat { reduceMotion ? clamp(progress) : clamp(progress / 0.82) }
    /// How far into the move the places have gone: they fade quickly as the bar starts to fold,
    /// and come back only as it finishes opening.
    private var placesGone: CGFloat { reduceMotion ? 0.5 : 0.2 }
    private var placesShown: CGFloat { 1 - clamp(progress / placesGone) }
    /// Below this New chat is still a circle: the stretch into the box starts here (see `morph`).
    private static let stretchStart: CGFloat = 0.18
    private var foldedShown: CGFloat { clamp((progress - 0.35) / 0.4) }

    /// Inside a chat, by what's been asked for rather than by how far the move has come, so a tap
    /// mid-way acts on where things are going.
    private var inChat: Bool { app.chatInFront != nil }

    /// Out of the way: search has the screen, Chats is selecting with its own bar, or the message
    /// box has the keyboard.
    private var steppedDown: Bool {
        app.searchOpen || (app.selectingChats && !inChat) || (inChat && chrome.boxFocused)
    }

    var body: some View {
        // Drawn once a frame while the chat moves, so this is where it is now (see `ChatStage.drawn`).
        let _ = { stage.drawn = progress }()
        GeometryReader { geo in
            let w = geo.size.width
            let top = geo.size.height - M.bottom(homeInset: homeInset) - M.height
            ZStack(alignment: .topLeading) {
                newChat(width: w, top: top)
                if touch.recents != nil {
                    Color.qBase.opacity(0.45)
                        .frame(width: w, height: geo.size.height)
                        .contentShape(.rect)
                        .onTapGesture { dismissRecents() }
                        .transition(.opacity)
                        .accessibilityLabel("Close")
                        .accessibilityAddTraits(.isButton)
                }
                bar(width: w, top: top)
                namePill(width: w, top: top)
                recents(width: w, top: top)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .background { HomeIndicator.Probe(inset: $homeInset) }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.quick, value: touch.recents)
        // A touch set aside ends with the finger, even one the system took away.
        .onChange(of: touching) { _, down in if !down { touch.ignoring = false } }
        // Leaving for a chat, or search, or selecting, lets go of anything a finger left up.
        .onChange(of: app.chatInFront) { dismissRecents() }
        .onChange(of: steppedDown) { _, down in if down { dismissRecents() } }
    }

    // MARK: Bar

    private func bar(width w: CGFloat, top: CGFloat) -> some View {
        let unfoldedX = (w - M.islandWidth) / 2
        let x = lerp(unfoldedX, M.side, fold)
        let barWidth = lerp(M.islandWidth, M.height, fold)
        let sliding = touch.phase == .slide
        let lit = sliding ? touch.index : Place.allCases.firstIndex(of: app.place) ?? 0
        let lensWidth = M.slot - 2
        let lensX = sliding ? clamp(touch.x - lensWidth / 2, 1, M.islandWidth - lensWidth - 1) : CGFloat(lit) * M.slot + 1
        return ZStack(alignment: .leading) {
            // The lens, behind the chosen place or under the finger: a lighter pill set into the
            // glass rather than glass on glass, which smears.
            Capsule()
                .fill(Color.qInk.opacity(0.08))
                .background(Capsule().fill(Color.qRaised.opacity(0.5)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                .frame(width: lensWidth, height: M.height - 4)
                .scaleEffect(x: sliding ? touch.stretch : 1, y: 1)
                .offset(x: lensX + unfoldedX - x)
                .animation(sliding ? nil : (reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.45, bounce: 0.18)), value: lensX)
                .animation(.spring(duration: 0.3, bounce: 0), value: touch.stretch)
                .opacity(placesShown)
            // The places stay where the open island has them; folding, the capsule closes over them.
            HStack(spacing: 0) {
                ForEach(Array(Place.allCases.enumerated()), id: \.element) { i, place in
                    slot(place, lit: i == lit, anchor: unfoldedX + (CGFloat(i) + 0.5) * M.slot)
                }
            }
            .frame(width: M.islandWidth, alignment: .leading)
            .offset(x: unfoldedX - x)
            .opacity(placesShown)
            .allowsHitTesting(!inChat)
            .accessibilityHidden(inChat)
            // Folded, the mark of the place the chat goes back to.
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
            .frame(width: barWidth, height: M.height)
            .opacity(foldedShown)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Back to \(app.place.title)")
            .accessibilityValue(waitingElsewhere ? "A new reply" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityHidden(!inChat)
            .accessibilityAction { goBack() }
            .accessibilityAction(named: Text("Recent chats")) { showRecents(.chats, anchor: M.side + M.height / 2) }
        }
        .frame(width: barWidth, height: M.height, alignment: .leading)
        .clipShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .contentShape(.capsule)
        .gesture(press(unfoldedX: unfoldedX))
        .offset(x: x, y: top + (steppedDown ? M.height + 40 : 0))
        .blur(radius: soft && !reduceMotion ? 5 : 0)
        .opacity(steppedDown ? 0 : (soft ? 0.55 : 1))
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.5, bounce: 0), value: steppedDown)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.34, bounce: 0), value: soft)
        // Soft, a tap on it falls through to the box's row, which puts the strip away.
        .allowsHitTesting(!steppedDown && !soft)
    }

    /// The strip of photos is up over the box, inside a chat.
    private var soft: Bool { inChat && chrome.photoRow }

    /// A reply has come in to another chat while you're in one: a dot on the circle says so.
    private var waitingElsewhere: Bool {
        inChat && app.chats.contains { $0.unread == true && $0.id != app.chatInFront }
    }

    private func slot(_ place: Place, lit: Bool, anchor: CGFloat) -> some View {
        let chosen = place == app.place
        return MarkView(place.mark, size: 27, filled: true)
            .foregroundStyle(lit ? Color.qAccent : Color.qInk.opacity(0.4))
            .animation(Motion.quick, value: lit)
            .frame(width: M.slot, height: M.height)
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(place.title)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose(place) }
            .accessibilityAction(named: Text(Self.recentsTitle(place))) { showRecents(place, anchor: anchor) }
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
        if !circle && !plain {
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
        if !inChat, touch.phase == .press || touch.phase == .slide {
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
            let x = clamp(r.anchor - cardWidth / 2, 12, w - 12 - cardWidth)
            RecentsCard(place: r.place, pick: { dismissRecents() })
                .frame(width: cardWidth)
                .padding(.leading, x)
                .frame(width: w, height: max(0, top - 10), alignment: .bottomLeading)
                // Grown from the place that was held, wherever the card has had to sit to fit.
                .transition(reduceMotion ? .opacity : .scale(scale: 0.88, anchor: UnitPoint(x: (r.anchor - x) / cardWidth, y: 1))
                    .combined(with: .opacity))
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

    /// One gesture for the whole bar. Open: a tap chooses, a slide moves the lens with the finger,
    /// a still hold lists the place's recent items. Folded: a tap goes back, a hold lists recent
    /// chats.
    private func press(unfoldedX: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($touching) { _, down, _ in down = true }
            .onChanged { v in
                if touch.ignoring { return }
                if touch.phase == nil, !inChat, progress > placesGone {
                    // Landing as the island opens out of a chat, before its places are back, it's
                    // a second tap on the way back: the move goes on, and the touch does nothing.
                    touch.ignoring = true
                    return
                }
                if inChat {
                    if touch.phase == nil { begin(at: v.startLocation.x, folded: true, origin: unfoldedX) }
                    if touch.phase == .down, abs(v.translation.width) > 12 || abs(v.translation.height) > 12 {
                        // Moved off the circle: not a tap after all, to the end of the touch.
                        touch.cancel()
                        touch.ignoring = true
                    }
                    return
                }
                if touch.phase == nil { begin(at: v.startLocation.x, folded: false, origin: unfoldedX) }
                move(to: v.location.x, translation: v.translation.width, origin: unfoldedX)
            }
            .onEnded { _ in
                if touch.ignoring {
                    touch.ignoring = false
                    return
                }
                end()
            }
    }

    /// `origin` is where the open island starts across the screen, for the recent items to grow
    /// from the place that was held.
    private func begin(at x: CGFloat, folded: Bool, origin: CGFloat) {
        Haptics.prepare()
        touch.begin(at: x, index: folded ? 0 : slotIndex(x))
        touch.after(0.14) { t in
            if t.phase == .down, !folded { t.phase = .press }
        }
        touch.after(0.45) { [self] t in
            guard t.phase == .down || t.phase == .press else { return }
            t.phase = .held
            Haptics.tap()
            if folded {
                showRecents(.chats, anchor: M.side + M.height / 2)
            } else {
                showRecents(Place.allCases[t.index], anchor: origin + (CGFloat(t.index) + 0.5) * M.slot)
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
                showRecents(Place.allCases[i], anchor: origin + (CGFloat(i) + 0.5) * M.slot)
            }
        case .down, .press:
            if abs(translation) > 8 {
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
        touch.finish()
        switch phase {
        case .held, nil:
            // The finger lifts from a hold and the recent items stay up, to be picked from.
            break
        case .down, .press, .slide:
            // A place chosen, or the way back, puts away recent items an earlier hold left up.
            dismissRecents()
            if inChat { goBack() } else { choose(Place.allCases[index]) }
        }
    }

    private func slotIndex(_ x: CGFloat) -> Int {
        Int(clamp(x / M.slot, 0, CGFloat(Place.allCases.count) - 0.001))
    }

    // MARK: Actions

    /// A place chosen: opened from its root. The one already chosen, tapped again, goes back to
    /// its root from a project's page.
    private func choose(_ place: Place) {
        if place == app.place {
            if !app.path.isEmpty { app.path = [] }
            return
        }
        Haptics.selection()
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.18)) { app.openPlace(place) }
    }

    private func goBack() {
        Haptics.selection()
        app.closeChat()
    }

    private func showRecents(_ place: Place, anchor: CGFloat) {
        touch.recents = IslandTouch.Recents(place: place, anchor: anchor)
    }

    private func dismissRecents() {
        if touch.recents != nil { touch.recents = nil }
    }
}

private func clamp(_ v: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat { min(hi, max(lo, v)) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
/// Eased at both ends, for a shape that sets off and lands gently whatever drives it.
private func smoothstep(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

// MARK: - The box arriving

/// The message box at the foot of a chat, held still on the screen while the chat slides in or away
/// under it, and shown only as New chat, stretching into it, lands (see `Island.morph`). Its own
/// small view, reading the move, so a finger moving the chat redraws this and not the chat.
struct ArrivingBox<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(ChatStage.self) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content.modifier(BoxArrival(progress: stage.progress, width: stage.width,
                                    withChat: reduceMotion || stage.boxRides))
    }
}

/// See `ArrivingBox`. Animatable, so the hand-over follows the move frame by frame rather than
/// fading across the whole of it.
struct BoxArrival: ViewModifier, Animatable {
    /// How far in the chat has come when New chat starts handing over to the box.
    static let handover: CGFloat = 0.86

    var progress: CGFloat
    let width: CGFloat
    /// The box comes and goes with its chat instead: with Reduce Motion, when nothing slides, or
    /// when it was raised as a swipe back began (see `ChatStage.boxRides`).
    let withChat: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .offset(x: withChat ? 0 : -(1 - progress) * width)
            .opacity(withChat ? 1 : Double(clamp((progress - Self.handover) / (1 - Self.handover))))
    }
}

/// A finger on the island: where it is, what it's doing, and the recent items it has raised.
@Observable
final class IslandTouch {
    enum Phase { case down, press, slide, held }

    struct Recents: Equatable {
        let place: Place
        /// Where across the screen the card grows from: the held place, or the circle.
        let anchor: CGFloat
    }

    var phase: Phase? = nil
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

    func begin(at x: CGFloat, index: Int) {
        cancelTimers()
        phase = .down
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
                                .displayFont { .system(.subheadline, design: $0).weight(.semibold) }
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
