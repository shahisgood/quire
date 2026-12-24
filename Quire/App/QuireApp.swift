import QuartzCore
import SwiftUI
import UIKit

@main
struct QuireApp: App {
    @UIApplicationDelegateAdaptor(QuireAppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        NavigationTypography.apply()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                // The chosen typeface: titles everywhere read it.
                .environment(\.displayFace, app.settings.ui.titleFace)
                .preferredColorScheme(app.settings.ui.theme.colorScheme)
                .tint(Color.qTint)
                .onChange(of: app.settings) { app.persistSettings() }
                .onChange(of: app.settings.ui.titleFace, initial: true) { _, face in NavigationTypography.apply(face) }
                .onChange(of: app.settings.ui.codeFace, initial: true) { _, face in ThemeStore.shared.useCode(face) }
                .onChange(of: app.settings.ui.siteIcons, initial: true) { _, on in
                    Favicons.shared.enabled = on
                    // Off means none kept, as well as none asked for.
                    if !on { Favicons.shared.clear() }
                }
                .onChange(of: app.settings.ui.colorTheme) { _, theme in ThemeStore.shared.use(theme) }
                .onChange(of: phase) { _, newPhase in
                    // A toast's clock waits while you're away, so one with Undo is still there to
                    // read and reach when you come back.
                    if newPhase == .active { app.toasts.release() } else { app.toasts.hold() }
                    if newPhase == .inactive { app.noteLeaving() }
                    if newPhase == .background {
                        app.didEnterBackground()
                        QuickActions.refresh(chats: app.chats)
                    }
                    if newPhase == .active { Task { await app.refreshModels() } }
                }
                .task { await app.refreshModels() }
                .task {
                    // Once the opening moments are over, so nothing competes with them.
                    try? await Task.sleep(for: .seconds(2))
                    app.shrinkOldChats()
                }
        }
    }
}

// MARK: - Root

/// Quire's screen. The island's places are a stack of their own, at the back; a chat slides in over
/// them, its own stack, as a page is pushed, with the place stepping back a little under it; and
/// the island, folding into a circle as the chat comes, is drawn over both. One value carries all
/// three (see `ChatStage`), so the chat, the place and the island always agree, whether a tap sent
/// them or a finger is moving them. Search and settings come over everything.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    /// What was on screen, kept by iOS with the scene (see `AppModel.screen`).
    @SceneStorage("quire.screen") private var savedScreen = ""
    /// Launch has put you somewhere. Until then a plain page covers everything.
    @State private var landed = false
    @State private var stage = ChatStage()
    @State private var pull = SearchPull()
    @State private var chrome = ChromeState()
    @State private var places = PlaceScroll()

    var body: some View {
        @Bindable var app = app
        GeometryReader { geo in
            let width = geo.size.width
            let p = stage.progress
            ZStack {
                PlacesLayer()
                    .offset(x: reduceMotion ? 0 : -0.28 * width * p)
                    // The place dims a touch as it steps back under the chat.
                    .overlay {
                        Color.black.opacity(0.06 * Double(p))
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    // Once a chat is asked for, the place is behind it as far as touch goes, even
                    // while the chat is still on its way in; once it's let go, the place takes the
                    // next tap at once, while the chat is still leaving.
                    .allowsHitTesting(app.chatInFront == nil)
                    .accessibilityHidden(app.chatInFront != nil)
                if let id = stage.shown {
                    ChatLayer(chatId: id)
                        .offset(x: reduceMotion ? 0 : (1 - p) * width)
                        .opacity(reduceMotion ? Double(p) : 1)
                        // A soft shadow along its leading edge while it's on the move, as a pushed
                        // page has.
                        .overlay(alignment: .leading) {
                            LinearGradient(colors: [.clear, .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 18)
                                .offset(x: -18)
                                .opacity(reduceMotion ? 0 : Double(min(1, p * 4) * min(1, (1 - p) * 4)))
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                        }
                        .allowsHitTesting(app.chatInFront != nil)
                        .accessibilityHidden(app.chatInFront == nil)
                        .zIndex(1)
                }
            }
            // The island, from the very reading of the move that places the chat, so the island
            // folds exactly as far as the chat has come and the two can never disagree.
            .overlay {
                Island(progress: p, collapse: places.collapsed ? 1 : 0)
            }
            .onAppear { stage.width = width }
            .onChange(of: width) { _, w in stage.width = w }
        }
        .overlay { SearchRingLayer(pull: pull) }
        // Search: a screen of its own over everything, its field grown out of the magnifier.
        .overlay {
            ZStack {
                if app.searchOpen {
                    // It makes its own entrance, its field growing out of the magnifier as the place
                    // fades under it; it leaves as a whole.
                    SearchScreen(magnifier: pull.magnifier)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            // Fading out, it's already gone as far as touch goes: what's under it takes the next tap.
            .allowsHitTesting(app.searchOpen)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: app.searchOpen)
        }
        // Setup covers everything until it's done: nothing under it takes a touch or is read out.
        .allowsHitTesting(!app.setupOpen)
        .accessibilityHidden(app.setupOpen)
        .environment(stage)
        .environment(chrome)
        .environment(pull)
        .environment(places)
        // Settings rises from the gear, as a sheet: swipe it down, or tap its ✕, and it goes.
        .sheet(isPresented: $app.settingsOpen) {
            SettingsSheet()
                // A sheet is a presentation of its own: told the scheme too, so picking light or
                // dark in Appearance changes the sheet you're picking it in at once.
                .preferredColorScheme(app.settings.ui.theme.colorScheme)
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.qBase)
        }
        .onChange(of: app.chatInFront) { old, new in
            rigNote("SwiftUI heard \(old ?? "none") > \(new ?? "none")")
        }
        // Another place starts at its top, with its header and the island whole; a page on or off
        // a place brings the island back whole.
        .onChange(of: app.place) { places.arrived() }
        .onChange(of: app.path.count) { places.expand() }
        // Nor at DuckDuckGo's icon service or in the icon cache: the sites it cites aren't looked up.
        .onChange(of: app.incognitoInFront, initial: true) { _, incognito in Favicons.shared.quiet = incognito }
        // (In the app switcher, a plain page stands in for it: see the toast window, which is above
        // everything and so covers sheets too.) Back in front, the toast window is checked.
        .onChange(of: phase) { _, now in
            if now == .active {
                ToastWindow.install(app: app)
                stage.agree()
            }
            if now == .background { stage.finishIfMoving() }
        }
        // Toasts live in a window of their own above everything, so their buttons get the tap
        // rather than whatever is underneath (the island, a sheet).
        .onAppear { ToastWindow.install(app: app) }
        .background(Color.qBase.ignoresSafeArea())
        // First-launch setup, over everything (a toast aside). At launch it's already there, so
        // the plain page lifts to show it.
        .overlay {
            ZStack {
                if app.setupOpen {
                    SetupView(finish: finishSetup)
                        .transition(.setupLift)
                }
            }
        }
        .overlay {
            if !landed {
                Color.qBase
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .task { await land() }
        .onChange(of: app.screen) { _, screen in
            if landed { savedScreen = screen }
        }
        // Home Screen quick actions, including one that launched the app before this view existed
        // (that one waits for the landing, below).
        .onChange(of: QuickActions.shared.pending, initial: true) { _, _ in
            if landed { takeQuickAction() }
        }
    }

    /// Puts launch somewhere, once the stacks are in their window: the chat (or the place) you're
    /// landing on goes in without animation, under a plain page that then lifts.
    private func land() async {
        guard !landed else { return }
        try? await Task.sleep(for: .milliseconds(60))
        #if DEBUG
        if TestRig.active {
            savedScreen = TestRig.value("-quire-land") ?? ""
            TestRig.watch(app: app, stage: stage, chrome: chrome)
        }
        #endif
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            app.land(restoring: savedScreen)
            takeQuickAction()
            stage.place(app.chatInFront)
        }
        stage.front = { [app] in app.chatInFront }
        // From here on the chat layer is told of every change the moment it's made.
        app.frontChanged = { [app, stage, chrome] old, new in
            rigNote("front \(old ?? "none") > \(new ?? "none")")
            // An incognito chat leaves no trace once you've left it, whichever way you went.
            app.clearIncognito()
            chrome.photoRow = false
            chrome.photoGrid = false
            // The chat coming in says for itself whether its box is raised, as it appears.
            chrome.boxFocused = false
            stage.follow(from: old, to: new)
        }
        savedScreen = app.screen
        try? await Task.sleep(for: .milliseconds(30))
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22)) { landed = true }
    }

    /// Setup's last step. A fresh chat on the models just chosen goes in front at once, under
    /// setup, which then lifts away from it. After a restore there's no chat in front (you're in
    /// Chats, with what came in), and that's where it opens.
    private func finishSetup() {
        if app.chatInFront != nil {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                app.startNewChat()
                stage.place(app.chatInFront)
            }
        }
        Haptics.success()
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.42)) {
            app.finishSetup()
        }
    }

    private func takeQuickAction() {
        guard let action = QuickActions.shared.pending else { return }
        QuickActions.shared.pending = nil
        switch action {
        case .newChat: app.startNewChat()
        case .incognito: app.startNewChat(incognito: true)
        case .open(let id): if app.chat(id) != nil { app.openChat(id) }
        }
    }
}

// MARK: - The chat stage

/// Where the chat layer is: which chat it shows (kept while it slides away), and how far in it has
/// come, 0 with the place showing and 1 with the chat in front. This one live value slides the
/// chat in over the place, steps the place back under it, hands over the message box, and folds
/// the island into its circle, so all four always read the exact same frame without relying on
/// SwiftUI's `Animatable` view machinery. A tap steps it with a critically damped spring on a
/// display link; a swipe back moves it under the finger and, let go, carries on at the finger's
/// speed. Asked to go the other way mid-move, it turns round from its current position and speed.
/// Whatever happens on the way, a move ends agreeing with the chat in front (see `agree`).
@Observable
final class ChatStage {
    private(set) var shown: String? = nil
    private(set) var progress: CGFloat = 0
    /// A swipe back found the message box raised, over the keyboard or the photo grid: the box goes
    /// with its chat rather than New chat stretching back out of it, which would wait at the foot
    /// of the screen while the box was still on its way down. Until the move ends.
    private(set) var boxRides = false
    /// How wide the screen is, for a swipe to measure its way across.
    @ObservationIgnored var width: CGFloat = 400
    /// The chat the app has in front, for the stage to check itself against once a move ends.
    @ObservationIgnored var front: (() -> String?)? = nil
    /// The finger's speed as a swipe back let go, in screens a second, for the move that follows.
    @ObservationIgnored private var releaseSpeed: CGFloat? = nil
    @ObservationIgnored private var dragging = false
    /// A finger has the chat, moving it.
    var held: Bool { dragging }
    /// The chat in front changed while a finger was moving it (another finger tapped the circle,
    /// say): that finger moves nothing more, and its letting go decides nothing.
    @ObservationIgnored private var dragDropped = false
    @ObservationIgnored private var dragBase: CGFloat = 1
    @ObservationIgnored private var reconciling = false
    /// Live spring state in progress units (0...1) and progress units per second.
    @ObservationIgnored private var simValue: Double = 0
    @ObservationIgnored private var velocity: Double = 0
    @ObservationIgnored private var target: Double = 0
    @ObservationIgnored private var spring = Spring(duration: ChatStage.tapDuration, bounce: 0)
    /// With Reduce Motion, a short fade, eased at both ends, takes the spring's place.
    @ObservationIgnored private var usingFade = false
    @ObservationIgnored private var fadeFrom: Double = 0
    @ObservationIgnored private var motionElapsed: TimeInterval = 0
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var displayLink: CADisplayLink? = nil

    /// A tap's move, and the shorter one that carries on from a finger's speed. Brisk enough that a
    /// chat arrives about as fast as a pushed page does, still with no bounce at the end.
    private static let tapDuration: Double = 0.38
    private static let releaseDuration: Double = 0.34
    private static let fadeDuration: TimeInterval = 0.22
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Where launch puts it, with no move.
    func place(_ chat: String?) {
        stopMotion()
        dragging = false
        dragDropped = false
        releaseSpeed = nil
        let end: CGFloat = chat == nil ? 0 : 1
        shown = chat
        progress = end
        simValue = Double(end)
        target = Double(end)
        velocity = 0
        boxRides = false
    }

    /// What's in front has changed: the chat slides in, gives way to another, or leaves. A finger
    /// still on the chat no longer moves it: what's in front decides now.
    func follow(from old: String?, to new: String?) {
        rigNote("follow \(new ?? "none") at \(progress), dragging \(dragging), moving \(displayLink != nil)")
        if dragging {
            dragging = false
            dragDropped = true
        }
        guard let new else {
            settle(to: 0)
            return
        }
        if shown == nil || (progress < 0.001 && shown != new) {
            slideIn(new)
        } else if shown != new {
            // Another chat while one's in front, or on its way: it takes that one's place, rising
            // as it does, as a chat opened from a list always has. Its box is the island's, even if
            // the one going rode away with its chat.
            boxRides = false
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.arrival) { shown = new }
            settle(to: 1)
        } else {
            // The same chat, called back mid-move: it turns round from where it is.
            settle(to: 1)
        }
    }

    /// In from the screen's edge: placed there first on this frame, then stepped in on the display
    /// link from the next vsync so it never starts where it ends.
    private func slideIn(_ id: String) {
        stopMotion()
        dragging = false
        dragDropped = false
        releaseSpeed = nil
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            shown = id
            progress = 0
            boxRides = false
        }
        simValue = 0
        velocity = 0
        target = 0
        settle(to: 1)
    }

    func settle(to end: CGFloat) {
        let goal = Double(end)
        let speed = releaseSpeed
        releaseSpeed = nil
        // Already heading to this exact target with no new release velocity: let it carry on.
        if displayLink != nil && target == goal && speed == nil { return }
        if displayLink == nil && abs(simValue - goal) < 0.0001 && abs(speed ?? 0) < 0.008 {
            finishMotion(at: goal)
            return
        }
        target = goal
        if let speed {
            velocity = Double(speed)
            spring = Spring(duration: Self.releaseDuration, bounce: 0)
        } else {
            spring = Spring(duration: Self.tapDuration, bounce: 0)
        }
        usingFade = reduceMotion
        fadeFrom = simValue
        motionElapsed = 0
        lastTimestamp = 0
        startDisplayLink()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: StageTicker(self), selector: #selector(StageTicker.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Finishes any in-flight slide immediately when the app goes to the background.
    func finishIfMoving() {
        guard displayLink != nil else { return }
        finishMotion()
    }

    private func stopMotion() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
        motionElapsed = 0
    }

    private func finishMotion(at goal: Double? = nil) {
        let end = goal ?? target
        rigNote("move over at \(end)")
        stopMotion()
        simValue = end
        target = end
        velocity = 0
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            let clamped = min(1, max(0, CGFloat(end)))
            if progress != clamped { progress = clamped }
            // The move is over, so a box that went with its chat is the island's again.
            if boxRides { boxRides = false }
            if end <= 0, shown != nil { shown = nil }
        }
        reconcileSoon()
    }

    /// Checks the stage against what's in front once a move has ended, on the next turn of the run
    /// loop, after any change of chat that's on its way has been followed.
    private func reconcileSoon() {
        guard front != nil, !reconciling else { return }
        reconciling = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            reconciling = false
            agree()
        }
    }

    /// At rest, the stage has to agree with what's in front: a chat all the way in with one in
    /// front, nothing with nothing. Two touches crossing mid-move (a finger on the chat, another on
    /// the circle) could otherwise leave a chat covering the screen with nothing in front to take
    /// its touches, the island folded and ignoring them too, and the whole screen still. If they
    /// disagree, the stage moves to what's in front. Asked after every move, as a finger lands on
    /// the island, and as Quire comes back to the front, so that whatever might part them, the
    /// next touch puts it right.
    func agree() {
        guard let front, !dragging, displayLink == nil else { return }
        let wanted = front()
        let agrees = wanted == nil ? shown == nil : (shown == wanted && progress >= 1)
        guard !agrees else { return }
        rigNote("stage DISAGREED: shows \(shown ?? "none") at \(progress), front is \(wanted ?? "none")")
        follow(from: shown, to: wanted)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastTimestamp > 0, now - lastTimestamp > 0.5 {
            // The app was suspended mid-move: land cleanly rather than jumping from a huge step.
            finishMotion()
            return
        }
        let dt: TimeInterval
        if lastTimestamp == 0 {
            // Advance by one display frame on the first tick so mounting a long chat never eats
            // the opening of the slide.
            dt = min(1.0 / 60.0, max(1.0 / 240.0, link.targetTimestamp - now))
        } else {
            dt = min(1.0 / 20.0, max(0, now - lastTimestamp))
        }
        lastTimestamp = now
        motionElapsed += dt

        if usingFade {
            let u = min(1.0, motionElapsed / Self.fadeDuration)
            let eased = u * u * (3 - 2 * u)
            simValue = fadeFrom + (target - fadeFrom) * eased
            if u >= 1 {
                finishMotion()
                return
            }
            progress = min(1, max(0, CGFloat(simValue)))
            return
        }

        spring.update(value: &simValue, velocity: &velocity, target: target, deltaTime: dt)

        // A fast flick can carry past 0 or 1; once it reaches the end heading outward, finish at
        // once rather than bouncing back off the screen's edge.
        let passedEnd = (target <= 0 && simValue <= 0.0005 && velocity <= 0)
            || (target >= 1 && simValue >= 0.9995 && velocity >= 0)
        // Within a point of the end and all but still, it's there: the spring's long last creep
        // would keep the island and the box waiting for nothing anyone can see.
        let settled = abs(target - simValue) < 0.002 && abs(velocity) < 0.02
        if passedEnd || settled || motionElapsed > 1.5 {
            finishMotion()
            return
        }
        progress = min(1, max(0, CGFloat(simValue)))
    }

    // MARK: Swipe back

    /// A finger has just set off on the chat: whatever an earlier one left behind is forgotten, so
    /// a swipe that never heard its own end can't hold this one up.
    func grab() {
        rigNote("grab at \(progress)")
        dragging = false
        dragDropped = false
    }

    /// A finger moving the chat back toward the place under it, by `x` points so far. `boxRaised`
    /// says whether the message box stood over the keyboard or the photo grid as it began.
    func drag(_ x: CGFloat, boxRaised: Bool) {
        guard !dragDropped else { return }
        if !dragging {
            dragging = true
            stopMotion()
            dragBase = min(1, max(0, progress))
            velocity = 0
            boxRides = boxRaised
            Haptics.prepare()
            // The keyboard goes as the chat starts to move, not once it's gone.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        let next = min(1, max(0, dragBase - x / max(width, 1)))
        simValue = Double(next)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            progress = next
        }
    }

    /// The finger has let go: back to the place if it went far or fast enough, otherwise the chat
    /// settles in front again.
    func release(_ x: CGFloat, velocity v: CGFloat, app: AppModel) {
        rigNote("release \(Int(x)) at \(Int(v)), dragging \(dragging), dropped \(dragDropped)")
        if dragDropped {
            dragDropped = false
            return
        }
        guard dragging else { return }
        dragging = false
        let goes = v > 500 || (x > width * 0.33 && v > -200)
        releaseSpeed = max(-12, min(12, -v / max(width, 1)))
        if goes {
            // Felt as the finger lets go, the moment the swipe commits; nothing for one that falls short.
            Haptics.tap()
            settle(to: 0)
            app.closeChat()
        } else if app.chatInFront == shown {
            settle(to: 1)
        } else {
            // Let go some other way while the finger held it: it carries on out, and the stage
            // then follows whatever is in front.
            settle(to: 0)
        }
    }
}

/// Weak trampoline for `CADisplayLink`, which retains its target strongly until invalidated.
private final class StageTicker: NSObject {
    weak var stage: ChatStage?

    init(_ stage: ChatStage) {
        self.stage = stage
        super.init()
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let stage else {
            link.invalidate()
            return
        }
        stage.tick(link)
    }
}

// MARK: - Layers

/// The places, each the root of one stack, with the pages pushed over them (a project's).
private struct PlacesLayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            ZStack {
                switch app.place {
                case .chats: ChatListView()
                case .projects: ProjectsHomeView()
                case .images: ImagesView()
                }
            }
            .navigationDestination(for: Route.self) { RouteDestination(route: $0, stack: app.path) }
            // Back from a project's page with a swipe from anywhere, not just the edge.
            .background {
                StackSwipes(backAllowed: { [app] in
                    // Not while chats are being ticked: the archive's bar of actions is up.
                    !app.settingsOpen && !app.searchOpen && !app.selectingChats && app.chatInFront == nil
                        && app.path.last?.swipesBackAnywhere == true
                })
            }
        }
        .background(Color.qBase.ignoresSafeArea())
    }
}

/// A chat, in a stack of its own so it has its own bar, over the places.
private struct ChatLayer: View {
    let chatId: String
    /// The incognito ghost's flight between the bar and the middle, drawn over both.
    @State private var flight = IncognitoFlight()

    var body: some View {
        NavigationStack {
            ZStack {
                // Its own identity per chat, so opening another one reads it as new: marked read,
                // and its title caught up if it missed one.
                ChatScreen(chatId: chatId).id(chatId)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
            }
        }
        .environment(flight)
        .overlay { IncognitoFlightLayer(flight: flight) }
        .onChange(of: chatId) { flight.reset() }
        .background(Color.qBase.ignoresSafeArea())
    }
}

/// Settings with its own stack, in a sheet over everything: it rises from a place's gear and goes
/// back down, by its ✕ or a swipe down. Deeper pages go back with the system's swipe, felt as it
/// goes through.
private struct SettingsSheet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.settingsPath) {
            SettingsView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            Haptics.selection()
                            app.closeSettings()
                        } label: { Image(systemName: "xmark") }
                            .barGlyph()
                            .accessibilityLabel("Close settings")
                    }
                }
                .navigationDestination(for: Route.self) { RouteDestination(route: $0, stack: app.settingsPath) }
                .background { StackSwipes() }
        }
        .background(Color.qBase.ignoresSafeArea())
    }
}

/// Screens either stack can show. Memory leaves out its settings shortcut when Memory settings is
/// already the screen underneath, so the gear never leads back to where you just came from.
struct RouteDestination: View {
    let route: Route
    let stack: [Route]

    var body: some View {
        switch route {
        case .project(let id): ProjectView(projectId: id)
        case .archived: ChatListView(archived: true)
        case .settings: SettingsView()
        case .section(let s): SettingsSectionView(section: s)
        case .memory: MemoryView(showsSettingsLink: !stack.contains(.section(.memory)))
        case .spending: SpendingView()
        }
    }
}

/// Resolves a chat id to its live session once the screen appears (not during a view update,
/// since creating a session mutates app state), or at once if it's already open. Holds on to the
/// session, so a chat sliding away goes on drawing even once it's been let go (an incognito one,
/// cleared the moment you left it).
struct ChatScreen: View {
    let chatId: String
    @Environment(AppModel.self) private var app
    @State private var session: ChatSession? = nil
    @State private var resolved = false

    var body: some View {
        // A chat already open (opening one loads it first) shows from the first frame, so it
        // arrives drawn rather than blank and then filled in.
        let shown = session ?? app.sessions[chatId]
        Group {
            if let session = shown {
                ChatView(session: session)
                    .id(session.chat.id)
            } else if resolved {
                ContentUnavailableView("Chat not found", systemImage: "text.bubble",
                                       description: Text("It may have been deleted."))
            } else {
                Color.qBase.ignoresSafeArea()
            }
        }
        .onAppear {
            if session?.chat.id != chatId { session = app.session(for: chatId) ?? app.sessions[chatId] }
            resolved = true
            app.markRead(chatId)
            session?.ensureSmartTitle()
        }
    }
}
