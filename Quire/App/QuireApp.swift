import SwiftUI

@main
struct QuireApp: App {
    @UIApplicationDelegateAdaptor(QuireAppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        NavigationTypography.apply()
        OpticalSymbol.prepare("square.and.pencil")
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

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var menu = MenuDrawer()
    /// What was on screen, kept by iOS with the scene (see `AppModel.screen`).
    @SceneStorage("quire.screen") private var savedScreen = ""
    /// Launch has put you somewhere. Until then a plain page covers the stack.
    @State private var landed = false

    /// 0 with the menu away, 1 with it open; follows the finger mid-swipe, either way, and goes
    /// a little past 1 while it's pulled further than it opens.
    private var menuTravel: CGFloat {
        let w = max(menu.width, 1)
        let r: CGFloat
        if app.menuOpen { r = 1 + menu.closing / w }
        else if let opening = menu.opening { r = opening / w }
        else { r = 0 }
        return max(0, r)
    }

    /// `menuTravel` held to 0…1, for what fades with it.
    private var menuReveal: CGFloat { min(1, menuTravel) }

    /// The menu is on screen while open, and while it's being pulled in.
    private var menuShown: Bool { app.menuOpen || menu.opening != nil }

    private var menuAnimation: Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return app.menuOpen ? Motion.drawerIn : Motion.drawerOut
    }

    var body: some View {
        @Bindable var app = app
        // The menu lies under the home screen, which slides aside to show it; it comes from a
        // little way off as it does, so the two read as layers, not one sheet moving.
        ZStack(alignment: .leading) {
            // The menu's own colour behind it all, so the stretch past open shows no seam.
            Color.qMenu
                .ignoresSafeArea()
                .accessibilityHidden(true)
            SideMenu(width: menu.width)
                .offset(x: reduceMotion ? 0 : (menuTravel - 1) * menu.width * 0.25)
                .opacity(reduceMotion ? Double(menuReveal) : 1)
                .gesture(SidewaysDrag(changed: { [menu] in menu.pushChanged($0) },
                                      ended: { [menu, app] in menu.pushEnded($0, velocity: $1, app: app) }))
                .allowsHitTesting(app.menuOpen)
                .accessibilityHidden(!app.menuOpen)
                .accessibilityAction(.escape) { app.closeMenu() }

            NavigationStack(path: $app.path) {
                HomeView()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0, stack: app.path) }
            }
            .background(Color.qBase.ignoresSafeArea())
            .allowsHitTesting(!app.menuOpen)
            .overlay {
                // Fades as the menu comes in, toward its own page rather than toward black, so
                // what's on it recedes while the page itself stays lighter than the menu, the
                // thing in front. Open, a tap or a swipe back on what's left of it closes the menu.
                ZStack {
                    Color.qBase.opacity(0.42 * Double(menuReveal))
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                    if app.menuOpen {
                        Color.clear
                            .contentShape(.rect)
                            .ignoresSafeArea()
                            .onTapGesture {
                                Haptics.selection()
                                app.closeMenu()
                            }
                            .gesture(SidewaysDrag(changed: { [menu] in menu.pushChanged($0) },
                                                  ended: { [menu, app] in menu.pushEnded($0, velocity: $1, app: app) }))
                            .accessibilityElement()
                            .accessibilityLabel("Close menu")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { app.closeMenu() }
                    }
                }
                // Closing, the strip is gone as far as touch goes, so the page takes the next tap.
                .allowsHitTesting(app.menuOpen)
            }
            .overlay {
                // Aside, the page becomes a sheet laid over the menu: its corners round as it
                // goes, and a hairline traces its edge.
                PanelEdge(reveal: menuReveal)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .offset(x: menuTravel * menu.width)
            .accessibilityHidden(app.menuOpen)
        }
        .environment(menu)
        // The menu's own slide, for when it opens or closes without a motion of its own: a tap, ☰,
        // a place picked in it. A swipe let go of brings one that starts at the finger's speed,
        // which this leaves alone.
        .transaction(value: app.menuOpen) { t in
            if t.animation == nil, !t.disablesAnimations { t.animation = menuAnimation }
        }
        // Search, from the menu: a screen of its own over the menu and the page beside it. Outside
        // everything that slides, with a plain fade, so nothing of it is left behind as it goes.
        // Fading out, it's already gone as far as touch goes: what's under it takes the next tap.
        .overlay {
            ZStack {
                if app.searchOpen {
                    SearchScreen()
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(app.searchOpen)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: app.searchOpen)
        // Settings rises from the foot of the menu, where its gear is, as a sheet: swipe it down,
        // or tap its ✕, and it goes back down onto the menu it came from.
        .sheet(isPresented: $app.settingsOpen) {
            SettingsSheet()
                .environment(menu)
                // A sheet is a presentation of its own: told the scheme too, so picking light or
                // dark in Appearance changes the sheet you're picking it in at once.
                .preferredColorScheme(app.settings.ui.theme.colorScheme)
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.qBase)
        }
        // An incognito chat leaves no trace once you've left it, whichever way you went.
        .onChange(of: app.home) { app.clearIncognito() }
        .onChange(of: app.path) { app.clearIncognito() }
        // Nor at DuckDuckGo's icon service or in the icon cache: the sites it cites aren't looked up.
        .onChange(of: app.incognitoInFront, initial: true) { _, incognito in Favicons.shared.quiet = incognito }
        // (In the app switcher, a plain page stands in for it: see the toast window, which is above
        // everything and so covers sheets too.) Back in front, the toast window is checked.
        .onChange(of: phase) { _, now in if now == .active { ToastWindow.install(app: app) } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            // About three quarters of the screen, as Claude's is, leaving a good strip of the
            // chat beside it to tap or swipe back on.
            menu.width = min((w * 0.75).rounded(), 336)
        }
        // Toasts live in a window of their own above everything, so their buttons get the tap
        // rather than whatever is underneath (the bar's buttons, a sheet).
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

    /// Puts launch somewhere, once the stack is in its window. Pushing a chat in the same moment
    /// the stack first appears could leave the chat without its back button and its bar items
    /// drifting into place, so the stack starts on its root, settles, and the chat (or wherever
    /// you were) goes on top without animation, under a plain page that then lifts.
    private func land() async {
        guard !landed else { return }
        try? await Task.sleep(for: .milliseconds(60))
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            app.land(restoring: savedScreen)
            takeQuickAction()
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

/// The edge of the page while the menu is beside it: the menu's colour filling in where the
/// page's square corners would show, so they read as rounded, and a hairline along the rounded
/// edge. Both grow with the menu, from nothing with it away (so a phone without rounded corners
/// shows none at rest). Drawn over the page rather than by clipping it, which would cut into the
/// bars and the space around them.
private struct PanelEdge: View {
    let reveal: CGFloat
    @Environment(\.displayScale) private var displayScale

    /// About the curve of an iPhone's own screen corners.
    private static let radius: CGFloat = 44

    // Always drawn, never added or taken away: something taken away while the page slides back
    // fades where it last stood, leaving a ghost of the edge over the chat. At rest it's simply
    // nothing (no radius, no line).
    var body: some View {
        let r = Self.radius * min(1, reveal * 1.6)
        ZStack {
            CornerFill(radius: r)
                .fill(Color.qMenu, style: FillStyle(eoFill: true))
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .strokeBorder(Color.qInk.opacity(0.1 * Double(reveal)), lineWidth: 1 / displayScale)
        }
    }
}

/// The parts of a rectangle outside its rounded version: just the four corners.
private struct CornerFill: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path(rect)
        p.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return p
    }
}

/// The main stack's root: the home screen Quire is on, which the menu changes. It stays put while
/// what's in it changes, so the stack's swipes (the menu pulled in from any home screen, and back
/// from anywhere on a pushed chat, project or Memory) are set up once, here.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(MenuDrawer.self) private var menu

    var body: some View {
        // A ZStack, not a Group: a Group hands its modifiers to whichever screen is showing, so
        // the swipes below would be taken down and put up again on every change of home screen.
        ZStack {
            switch app.home {
            case .chat(let id):
                // Its own identity per chat, so opening another one reads it as new: marked read,
                // and its title caught up if it missed one. Opened from a list, it rises into place
                // as the list fades (see `AppModel.show(chat:)`).
                ChatScreen(chatId: id).id(id)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
            case .chats: ChatListView().transition(.opacity)
            case .projects: ProjectsHomeView().transition(.opacity)
            case .images: ImagesView().transition(.opacity)
            }
        }
        .environment(\.atHome, true)
        .background {
            StackSwipes(pull: .init(direction: 1,
                                    allowed: { [app] in app.path.isEmpty && !app.menuOpen && !app.settingsOpen && !app.searchOpen && !app.chatsBusy },
                                    changed: { [menu, app] in menu.pullChanged($0, app: app) },
                                    ended: { [menu, app] in menu.pullEnded($0, velocity: $1, app: app) }),
                        backAllowed: { [app] in !app.settingsOpen && !app.menuOpen && !app.searchOpen && app.path.last?.swipesBackAnywhere == true })
        }
    }
}

/// Settings with its own stack, in a sheet over everything: it rises from the menu's gear and goes
/// back down onto the menu, by its ✕ or a swipe down. Deeper pages go back with the system's swipe,
/// felt as it goes through.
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
        case .chat(let id): ChatScreen(chatId: id)
        case .project(let id): ProjectView(projectId: id)
        case .settings: SettingsView()
        case .section(let s): SettingsSectionView(section: s)
        case .memory: MemoryView(showsSettingsLink: !stack.contains(.section(.memory)))
        case .spending: SpendingView()
        }
    }
}

/// Resolves a chat id to its live session once the screen appears (not during a view update,
/// since creating a session mutates app state), or at once if it's already open.
struct ChatScreen: View {
    let chatId: String
    @Environment(AppModel.self) private var app
    @State private var session: ChatSession? = nil
    @State private var resolved = false

    var body: some View {
        // A chat already open (opening it from a list loads it first) shows from the first frame,
        // so it arrives drawn rather than blank and then filled in.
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
            if session?.chat.id != chatId { session = app.session(for: chatId) }
            resolved = true
            app.markRead(chatId)
            session?.ensureSmartTitle()
        }
        .onChange(of: chatId) { _, id in session = app.session(for: id) }
    }
}
