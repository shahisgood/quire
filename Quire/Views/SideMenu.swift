import SwiftUI

// The menu, after Claude's and ChatGPT's: pulled in from the leading edge of a home screen with a
// swipe, or opened with the bar's ☰. Quire's name and a search; the places (Projects and Images);
// your recent chats, the one in front marked; and a way to all of them. At its foot, in glass,
// settings and a new chat.

struct SideMenu: View {
    let width: CGFloat
    @Environment(AppModel.self) private var app
    @State private var sheets = ListSheets()
    /// VoiceOver goes to the top of the menu when it opens, as it does into a window.
    @AccessibilityFocusState private var headFocused: Bool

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
                header
                places
                    .padding(.top, Space.l)
                if app.exportNudgeDue {
                    backupNudge
                        .padding(.top, Space.l)
                }
                recentList
                    .padding(.top, Space.xxl)
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .frame(width: width)
        .background(Color.qBase.ignoresSafeArea())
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
                app.searchPending = true
                app.openHome(.chats)
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search chats")
        }
        .padding(.horizontal, Space.s)
    }

    // MARK: Places

    private var places: some View {
        VStack(spacing: Space.xxs) {
            MenuRow(title: "Projects", symbol: "folder", selected: atHome(.projects),
                    trailing: app.projects.isEmpty ? nil : app.projects.count.formatted()) {
                app.openHome(.projects)
            }
            MenuRow(title: "Images", symbol: "photo.on.rectangle.angled", selected: atHome(.images)) {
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
                HStack(spacing: Space.m) {
                    Image(systemName: "externaldrive.badge.timemachine")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.qAccent)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Time for a backup")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.qInk)
                        Text("Your chats live only on this iPhone")
                            .font(.caption)
                            .foregroundStyle(Color.qInk2)
                    }
                    Spacer(minLength: 0)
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
                .padding(.bottom, Space.xs)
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
                Button { app.openHome(.chats) } label: {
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
            Spacer(minLength: 0)
            NewChatButton(capsule: true)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.s)
        .background {
            LinearGradient(stops: [.init(color: Color.qBase.opacity(0), location: 0),
                                   .init(color: Color.qBase, location: 0.45)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Rows

/// A place in the menu: its symbol, its name, an optional figure at the end, and a soft wash
/// behind the one you're on.
private struct MenuRow: View {
    let title: String
    let symbol: String
    var selected = false
    var trailing: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.l) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.qInk)
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 50)
            .background(Color.qInk.opacity(selected ? 0.07 : 0), in: .rect(cornerRadius: Radius.m, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A recent chat: a mark for what kind it is (a chat, a project's, an incognito one), its title,
/// and at the end a live dot while a reply is being written, a dot for one you haven't read, or a
/// pin. The chat in front sits on a soft wash. Hold it for what its row in Chats offers.
private struct RecentRow: View {
    let chat: Chat
    let current: Bool
    let sheets: ListSheets
    @Environment(AppModel.self) private var app

    var body: some View {
        let project = app.project(of: chat)
        let writing = app.sessions[chat.id]?.generating == true
        Button {
            Haptics.selection()
            app.openChat(chat.id)
        } label: {
            HStack(spacing: Space.l) {
                Group {
                    if !chat.memoryEnabled {
                        Image(systemName: "eye.slash")
                    } else if let project {
                        Image(systemName: project.symbolName)
                            .foregroundStyle(project.tintColor)
                    } else {
                        Image(systemName: "bubble.left")
                    }
                }
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Color.qInk2)
                .frame(width: 26)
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
                } else if chat.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.qInk2)
                        .accessibilityLabel("Pinned")
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 46)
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
        .accessibilityLabel("Menu")
        .accessibilityHint("Chats, projects and images. Or swipe right anywhere")
    }
}

extension EnvironmentValues {
    /// The screen is the main stack's root (a home screen), so its bar leads with ☰ rather than Back.
    @Entry var atHome: Bool = false
}
