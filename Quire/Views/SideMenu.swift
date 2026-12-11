import SwiftUI

// The menu, after Claude's and ChatGPT's: pulled in from the leading edge of a home screen with a
// swipe, or opened with the bar's ☰. Quire's name and a search, floating over the list as it
// scrolls; the places (Projects and Images); your recent chats, the one in front marked; and a way
// to all of them. At its foot, in glass, settings and a new chat. Pull down past the top and a
// ring closes round the search; let go then, and you're searching.

struct SideMenu: View {
    let width: CGFloat
    @Environment(AppModel.self) private var app
    @Environment(MenuDrawer.self) private var menu
    @State private var sheets = ListSheets()
    @State private var pull = SearchPull()
    /// VoiceOver goes to the top of the menu when it opens, as it does into a window.
    @AccessibilityFocusState private var headFocused: Bool
    @ScaledMetric(relativeTo: .body) private var markColumn: CGFloat = MenuMetrics.markColumn

    private static let recentCount = 12

    /// Most recent first, pinned ones ahead of the rest; never an archived chat.
    private var recents: [Chat] {
        let open = app.chats.filter { !$0.archived }
        return Array((open.filter(\.pinned) + open.filter { !$0.pinned }).prefix(Self.recentCount))
    }

    private var moreThanShown: Bool { app.chats.filter { !$0.archived }.count > Self.recentCount }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                places
                if app.exportNudgeDue {
                    backupNudge
                        .padding(.top, Space.l)
                }
                recentList
                    .padding(.top, Space.xxl)
            }
            // Rows stand in a little from the menu's edge, so their marks fall just inside the
            // line of the name above them, and their wash (the row you're on) has a margin.
            .padding(.horizontal, Space.s)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always, axes: .vertical)
        // The list goes soft under the head and the foot, as it does under a bar.
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            -(geo.contentOffset.y + geo.contentInsets.top)
        } action: { _, pulled in
            pull.moved(pulled)
        }
        .onScrollPhaseChange { old, new in
            if new.isHeld && !old.isHeld {
                if app.menuOpen && !menu.moving { pull.began() }
            } else if old.isHeld && !new.isHeld {
                if pull.ended() && app.menuOpen && !menu.moving { searchFromPull() }
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .safeAreaBar(edge: .bottom, spacing: 0) { footer }
        .frame(width: width)
        .background(Color.qMenu.ignoresSafeArea())
        .listSheets(sheets)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu")
        .onChange(of: app.menuOpen) { _, open in
            Task {
                // A beat, so the menu is no longer hidden from VoiceOver when focus moves.
                try? await Task.sleep(for: .milliseconds(120))
                guard app.menuOpen == open else { return }
                if open {
                    headFocused = true
                } else {
                    // Back on the screen underneath, which VoiceOver reads afresh.
                    UIAccessibility.post(notification: .screenChanged, argument: nil)
                }
            }
        }
    }

    // MARK: Head

    /// Quire's name and the search, over the list rather than above it: the list scrolls on under
    /// them, softening into the menu's colour as it goes.
    private var header: some View {
        HStack(alignment: .center, spacing: Space.m) {
            Text("Quire")
                .displayFont { .system(size: 30, weight: .bold, design: $0) }
                .tracking(-0.4)
                .foregroundStyle(Color.qInk)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headFocused)
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                openSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
                    .overlay { SearchRing(pull: pull) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search chats")
            .accessibilityHint("Or pull down at the top of the menu")
        }
        // The height of the chat's own bar, from the same top, so the name and the search sit
        // level with the bar's buttons on the page beside them.
        .frame(height: 44)
        .padding(.horizontal, Space.xl)
        .padding(.bottom, Space.m)
        .background {
            // Under the blur, a fade into the menu's colour, so the name always stands clear.
            LinearGradient(stops: [.init(color: Color.qMenu, location: 0),
                                   .init(color: Color.qMenu, location: 0.55),
                                   .init(color: Color.qMenu.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -Space.m)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// Search has a screen of its own, over the menu, and comes back to it.
    private func openSearch() {
        app.openSearch()
    }

    /// Let go with the ring closed: felt, then searching.
    private func searchFromPull() {
        Haptics.tap()
        openSearch()
    }

    // MARK: Places

    private var places: some View {
        VStack(spacing: Space.xxs) {
            MenuRow(title: "Projects", glyph: .project, selected: atHome(.projects),
                    trailing: app.projects.isEmpty ? nil : app.projects.count.formatted()) {
                app.openHome(.projects)
            }
            MenuRow(title: "Images", glyph: .images, selected: atHome(.images)) {
                app.openHome(.images)
            }
        }
    }

    private func atHome(_ place: Home) -> Bool { app.path.isEmpty && app.home == place }

    /// The backup reminder, kept small: a line and a way to it.
    private var backupNudge: some View {
        HStack(spacing: Space.s) {
            Button {
                app.openSettings()
                app.push(.section(.data))
            } label: {
                // The reminder's mark takes the rows' column and gap, so its words start where
                // the places' and recent chats' do at every text size. The words then have the rest
                // of the line, so they wrap no sooner than they must.
                HStack(spacing: MenuMetrics.gap) {
                    Image(systemName: "externaldrive.badge.timemachine")
                        .font(.body)
                        .foregroundStyle(Color.qAccent)
                        .frame(width: markColumn)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Time for a backup")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.qInk)
                        Text("Your chats live only on this iPhone")
                            .font(.caption)
                            .foregroundStyle(Color.qInk2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Data & backup")
            Button {
                withAnimation(Motion.standard) { app.snoozeExportNudge() }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.qInk2)
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remind me later")
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.xs)
        .padding(.vertical, Space.s)
        .background(Color.qAccentSoft, in: .rect(cornerRadius: Radius.m, style: .continuous))
    }

    // MARK: Recents

    private var recentList: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text("Recents")
                .font(.subheadline)
                .foregroundStyle(Color.qInk2)
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.s)
                .accessibilityAddTraits(.isHeader)
            if recents.isEmpty {
                Text("Your chats will gather here.")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2.opacity(0.8))
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
            }
            ForEach(recents) { chat in
                RecentRow(chat: chat, current: app.chatInFront == chat.id, sheets: sheets)
            }
            if !app.chats.isEmpty {
                Button {
                    Haptics.selection()
                    app.openHome(.chats)
                } label: {
                    HStack(spacing: Space.xs) {
                        Text(moreThanShown ? "View all" : "All chats")
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.qInk2)
                    .padding(.horizontal, Space.m)
                    .frame(minHeight: 40)
                    .contentShape(.rect)
                }
                .buttonStyle(PanelRowStyle())
                .padding(.top, Space.xxs)
            }
        }
    }

    // MARK: Foot

    private func settingsShortcut(_ title: String, _ symbol: String, _ route: Route) -> some View {
        Button {
            app.openSettings()
            app.push(route)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    /// Settings and a new chat, in glass, over a fade so the list goes under them.
    private var footer: some View {
        HStack(spacing: Space.m) {
            Button {
                Haptics.selection()
                app.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityHint("Hold for a page of settings")
            .contentShape(.contextMenuPreview, .circle)
            // Hold for a page of it straight away.
            .contextMenu {
                settingsShortcut("Models", "cpu", .section(.generation))
                settingsShortcut("Memory", "brain", .section(.memory))
                settingsShortcut("Appearance", "paintbrush", .section(.appearance))
                settingsShortcut("Data & backup", "externaldrive", .section(.data))
                if app.settings.ui.showCosts {
                    settingsShortcut("Spending", "chart.bar", .spending)
                }
            }
            Spacer(minLength: 0)
            NewChatButton(capsule: true)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.m)
        .padding(.bottom, Space.s)
        .background {
            LinearGradient(stops: [.init(color: Color.qMenu.opacity(0), location: 0),
                                   .init(color: Color.qMenu, location: 0.5)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Space.l)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Pull to search

/// How far the menu has been pulled down past its top, for the ring round the search. Its own
/// little model, so a pull redraws the ring alone and not the whole menu on every frame.
@Observable
final class SearchPull {
    /// How far past the top the ring takes to close.
    static let reach: CGFloat = 72

    /// 0 at rest, 1 with the ring closed.
    private(set) var progress: CGFloat = 0
    /// Closed under a finger: let go now, and it searches.
    private(set) var armed = false
    @ObservationIgnored private var holding = false

    func began() {
        holding = true
        Haptics.prepare()
    }

    func moved(_ pulled: CGFloat) {
        let p = min(1, max(0, pulled / Self.reach))
        // Only real changes, so a still list doesn't keep redrawing its ring.
        if abs(p - progress) > 0.004 || (p == 0) != (progress == 0) || (p == 1) != (progress == 1) {
            progress = p
        }
        guard holding else { return }
        if p >= 1, !armed {
            armed = true
            // The ring catching shut: a step, felt as it's seen.
            Haptics.selection()
        } else if p < 0.8, armed {
            // Eased back off it: no search after all. A little room, so it doesn't flicker on the mark.
            armed = false
        }
    }

    /// The finger's lifted. Whether the ring was closed as it did.
    func ended() -> Bool {
        holding = false
        let searches = armed
        armed = false
        return searches
    }
}

/// The ring round the search, drawn as far as the pull has come, closing as it reaches its mark
/// and swelling a touch once it has.
private struct SearchRing: View {
    let pull: SearchPull

    var body: some View {
        Circle()
            .trim(from: 0, to: pull.progress)
            .stroke(Color.qInk.opacity(pull.armed ? 0.9 : 0.4),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(-4)
            .scaleEffect(pull.armed ? 1.08 : 1)
            .opacity(pull.progress > 0.02 ? 1 : 0)
            .animation(Motion.bouncy, value: pull.armed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private extension ScrollPhase {
    /// A finger is on the list.
    var isHeld: Bool { self == .tracking || self == .interacting }
}

// MARK: - Rows

/// A place in the menu: its mark (one of Quire's own line glyphs, so the places read as a set),
/// its name, an optional figure at the end, and a soft wash behind the one you're on.
private struct MenuRow: View {
    let title: String
    let glyph: Glyph
    var selected = false
    var trailing: String? = nil
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 22
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = MenuMetrics.markColumn
    @ScaledMetric(relativeTo: .body) private var lift: CGFloat = MenuMetrics.markLift

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            // The mark is set from the words' baseline rather than centred on their line, and the
            // count beside Projects shares that baseline.
            HStack(alignment: .firstTextBaseline, spacing: MenuMetrics.gap) {
                GlyphView(glyph, size: mark)
                    .foregroundStyle(Color.qInk)
                    .frame(width: column)
                    // The guide is a Sendable closure, so it takes the lift as a value rather
                    // than reading it from the row.
                    .alignmentGuide(.firstTextBaseline) { [lift] d in d[VerticalAlignment.center] + lift }
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 46)
            .background(Color.qInk.opacity(selected ? 0.07 : 0), in: .rect(cornerRadius: Radius.m, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The menu's rows, and the backup reminder, share one column for their marks and one gap to their
/// words, so places, the reminder and recent chats line up down the page. The column and every mark
/// in it grow with the text, so a larger mark never reaches toward its word and a small one never
/// sits adrift in a wide column.
private enum MenuMetrics {
    static let markColumn: CGFloat = 24
    static let gap: CGFloat = 14
    /// How far above the words' baseline a place's mark has its middle, at the body size: halfway
    /// between the middle of SF Pro's capitals and the middle of its lowercase. Centred on the
    /// capitals, as it was until 1.9.4, the mark rode high beside words that are mostly lowercase
    /// and hang a j or a g below the line.
    static let markLift: CGFloat = 5.25
}

/// A recent chat: a mark for what kind it is (a chat, a project's, an incognito one), its title,
/// and at the end a live dot while a reply is being written, a dot for one you haven't read, or a
/// pin. The chat in front sits on a soft wash. Hold it for what its row in Chats offers.
private struct RecentRow: View {
    let chat: Chat
    let current: Bool
    let sheets: ListSheets
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = MenuMetrics.markColumn
    @ScaledMetric(relativeTo: .body) private var symbol: CGFloat = 16
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 20

    var body: some View {
        let project = app.project(of: chat)
        let writing = app.sessions[chat.id]?.generating == true
        Button {
            Haptics.selection()
            app.openChat(chat.id)
        } label: {
            HStack(spacing: MenuMetrics.gap) {
                Group {
                    if let project {
                        // A project's chat wears the project's own symbol, in its colour.
                        Image(systemName: project.symbolName)
                            .font(.system(size: symbol, weight: .regular))
                            .foregroundStyle(project.tintColor)
                    } else {
                        GlyphView(.chat, size: mark, line: 1.4)
                            .foregroundStyle(Color.qInk2)
                    }
                }
                .frame(width: column)
                .accessibilityHidden(true)
                Text(chat.title)
                    .font(.body.weight(current ? .semibold : .regular))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if writing {
                    LiveDot(size: 6)
                } else if chat.unread == true {
                    Circle()
                        .fill(Color.qAccent)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel("New reply")
                } else if !current, HistoryRow.draft(of: chat) != nil {
                    // A message started here and not sent.
                    Image(systemName: "pencil.line")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.qAccent)
                        .accessibilityLabel("Draft")
                } else if chat.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.qInk2)
                        .accessibilityLabel("Pinned")
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 44)
            .background(Color.qInk.opacity(current ? 0.07 : 0), in: .rect(cornerRadius: Radius.m, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.m, style: .continuous))
        .contextMenu {
            Button { ChatOps.togglePin(app, chat) } label: {
                Label(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin")
            }
            Button { sheets.rename(chat) } label: { Label("Rename", systemImage: "pencil") }
            ProjectMoveMenu(app, ids: [chat.id]) { sheets.editor = ProjectEditorRequest(moving: [chat.id]) }
            Button { ChatOps.archive(app, [chat.id], to: true) } label: { Label("Archive", systemImage: "archivebox") }
            Divider()
            Button(role: .danger) { sheets.deletingChats = [chat.id] } label: { Label("Delete", systemImage: "trash") }
        }
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// The bar's ☰ on a home screen: opens the menu (as a swipe from anywhere does).
struct MenuButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button {
            Haptics.selection()
            app.openMenu()
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .barGlyph()
        .accessibilityLabel("Menu")
        .accessibilityHint("Chats, projects and images. Or swipe right anywhere")
    }
}

extension View {
    /// A glyph button in a bar, in the ink: the bar's buttons are part of the page's furniture and
    /// take its neutral colour, as Claude's do, leaving the accent for what's alive or chosen.
    func barGlyph() -> some View { tint(Color.qInk) }
}

extension EnvironmentValues {
    /// The screen is the main stack's root (a home screen), so its bar leads with ☰ rather than Back.
    @Entry var atHome: Bool = false
}
