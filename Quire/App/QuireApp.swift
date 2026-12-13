import SwiftUI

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
            .onAppear { stage.width = width }
            .onChange(of: width) { _, w in stage.width = w }
        }
        .overlay { IslandLayer() }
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
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: app.searchOpen)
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
        // An incognito chat leaves no trace once you've left it, whichever way you went.
        .onChange(of: app.chatInFront) { old, new in
            app.clearIncognito()
            chrome.photoRow = false
            chrome.photoGrid = false
            // The chat coming in says for itself whether its box is raised, as it appears.
            chrome.boxFocused = false
            // Back from a chat, the island stays as the list under it left it: opening out then
            // would take over the island's own move back with the chat (see `IslandLayer`).
            if landed { stage.follow(from: old, to: new) }
        }
        // Another place starts at its top, with its header and the island whole; a page on or off
        // a place brings the island back whole.
        .onChange(of: app.place) { places.arrived() }
        .onChange(of: app.path.count) { places.expand() }
        // Nor at DuckDuckGo's icon service or in the icon cache: the sites it cites aren't looked up.
        .onChange(of: app.incognitoInFront, initial: true) { _, incognito in Favicons.shared.quiet = incognito }
        // (In the app switcher, a plain page stands in for it: see the toast window, which is above
        // everything and so covers sheets too.) Back in front, the toast window is checked.
        .onChange(of: phase) { _, now in if now == .active { ToastWindow.install(app: app) } }
        // Toasts live in a window of their own above everything, so their buttons get the tap
        // rather than whatever is underneath (the island, a sheet).
        .onAppear { ToastWindow.install(app: app) }
        .background(Color.qBase.ignoresSafeArea())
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
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            app.land(restoring: savedScreen)
            takeQuickAction()
            stage.place(app.chatInFront)
        }
        savedScreen = app.screen
        try? await Task.sleep(for: .milliseconds(30))
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.22)) { landed = true }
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
/// come, 0 with the place showing and 1 with the chat in front. This one value slides the chat in
/// over the place, steps the place back under it, and folds the island into its circle, so the
/// three never disagree. A tap moves it with a spring; a swipe back moves it under the finger and,
/// let go, carries on at the finger's speed. Asked to go the other way mid-move, it turns round
/// from where it is.
@Observable
final class ChatStage {
    private(set) var shown: String? = nil
    var progress: CGFloat = 0
    /// Where the chat is drawn right now, which mid-slide is short of `progress` (where the slide
    /// is headed). Noted by the island on each frame it draws, so a swipe that catches the chat on
    /// its way starts from where it is rather than jumping to where it was going.
    @ObservationIgnored var drawn: CGFloat = 0
    /// A swipe back found the message box raised, over the keyboard or the photo grid: the box goes
    /// with its chat rather than New chat stretching back out of it, which would wait at the foot
    /// of the screen while the box was still on its way down. Until the move ends.
    private(set) var boxRides = false
    /// How wide the screen is, for a swipe to measure its way across.
    @ObservationIgnored var width: CGFloat = 400
    /// The finger's speed as a swipe back let go, in screens a second, for the move that follows.
    @ObservationIgnored private var releaseSpeed: CGFloat? = nil
    /// Counts the moves, so one that ends late can't take away a chat that has come back since.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var dragBase: CGFloat = 1

    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Where launch puts it, with no move.
    func place(_ chat: String?) {
        turn += 1
        shown = chat
        progress = chat == nil ? 0 : 1
        boxRides = false
    }

    /// What's in front has changed: the chat slides in, gives way to another, or leaves.
    func follow(from old: String?, to new: String?) {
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

    /// In from the screen's edge: placed there first, then moved, so it never starts where it ends.
    private func slideIn(_ id: String) {
        turn += 1
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            shown = id
            progress = 0
            boxRides = false
        }
        let mine = turn
        Task { @MainActor [weak self] in
            guard let self, self.turn == mine, self.shown == id else { return }
            self.settle(to: 1)
        }
    }

    func settle(to target: CGFloat) {
        turn += 1
        let mine = turn
        let animation = move(to: target)
        withAnimation(animation) {
            progress = target
        } completion: { [weak self] in
            guard let self, self.turn == mine else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                // The move is over, so a box that went with its chat is the island's again.
                if self.boxRides { self.boxRides = false }
                if target == 0 { self.shown = nil }
            }
        }
    }

    /// Carries on at the finger's speed when a swipe let it go, without a bounce, so a flick lands
    /// as quickly as it was thrown; otherwise the push's own easing.
    private func move(to target: CGFloat) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.22) }
        defer { releaseSpeed = nil }
        let distance = target - progress
        guard let speed = releaseSpeed, abs(distance) > 0.001 else { return .spring(duration: 0.46, bounce: 0) }
        let relative = max(-12, min(12, Double(speed / distance)))
        return .interpolatingSpring(duration: 0.42, bounce: 0, initialVelocity: relative)
    }

    // MARK: Swipe back

    /// A finger moving the chat back toward the place under it, by `x` points so far. `boxRaised`
    /// says whether the message box stood over the keyboard or the photo grid as it began.
    func drag(_ x: CGFloat, boxRaised: Bool) {
        if !dragging {
            dragging = true
            turn += 1
            dragBase = min(1, max(0, drawn))
            boxRides = boxRaised
            Haptics.prepare()
            // The keyboard goes as the chat starts to move, not once it's gone.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            progress = min(1, max(0, dragBase - x / max(width, 1)))
        }
    }

    /// The finger has let go: back to the place if it went far or fast enough, otherwise the chat
    /// settles in front again.
    func release(_ x: CGFloat, velocity v: CGFloat, app: AppModel) {
        guard dragging else { return }
        dragging = false
        let goes = v > 500 || (x > width * 0.33 && v > -200)
        releaseSpeed = -v / max(width, 1)
        if goes {
            // Felt as the finger lets go, the moment the swipe commits; nothing for one that falls short.
            Haptics.tap()
            app.closeChat()
        } else {
            settle(to: 1)
        }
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

/// The island, given how far the chat has come and how far the place under it has tucked the
/// island away. Its own view, so the tucking redraws this and not the root. The tucking's spring
/// takes over everything the island does in the moment it's asked for, the two being one value to
/// the island, so it's never asked for in the same moment as a chat's move.
private struct IslandLayer: View {
    @Environment(ChatStage.self) private var stage
    @Environment(PlaceScroll.self) private var places
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Island(progress: stage.progress, collapse: places.collapsed ? 1 : 0)
            .animation(reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.44, bounce: 0.14), value: places.collapsed)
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
