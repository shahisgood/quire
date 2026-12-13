import SwiftUI

// A chat as a row in a list, with its swipe actions and menu, shared by the chat list and project
// screens. The alerts and sheets a row can ask for live on the screen, through `ListSheets`.

/// The screen-level prompts behind a list of chats: rename, delete, share, the project editor, a
/// project's instructions, and deleting a project.
@Observable
final class ListSheets {
    var renaming: Chat? = nil
    var renameText = ""
    var deletingChats: Set<String>? = nil
    var share: SharedFile? = nil
    var pdf: PDFRequest? = nil
    var editor: ProjectEditorRequest? = nil
    var instructionsFor: Project? = nil
    var deletingProject: Project? = nil
    /// The project whose "Add chats" sheet is up.
    var addingChatsTo: Project? = nil
    /// What to do once the editor sheet has finished closing: open the project it just made, or
    /// ask about deleting the one it was editing. Done then, not straight away, so a push or a
    /// dialog never starts while the sheet is still on its way down.
    var openWhenClosed: String? = nil
    var deleteWhenClosed: Project? = nil
    /// The Projects shelf's cards, for the editor to grow out of the one it was opened from.
    var shelf: Namespace.ID? = nil

    func rename(_ chat: Chat) {
        renameText = chat.title
        renaming = chat
    }
}

/// List actions that end in a toast with Undo.
enum ChatOps {
    static func archive(_ app: AppModel, _ ids: Set<String>, to archived: Bool) {
        guard !ids.isEmpty else { return }
        withAnimation(Motion.standard) { app.patchChats(ids) { $0.archived = archived } }
        Haptics.tap()
        let noun = ids.count == 1 ? "Chat" : "\(ids.count) chats"
        app.toasts.show(archived ? "\(noun) archived" : "\(noun) unarchived", symbol: "archivebox",
                        action: (label: "Undo", run: { [app] in
                            withAnimation(Motion.standard) { app.patchChats(ids) { $0.archived = !archived } }
                        }))
    }

    /// Into a project, or out of any with nil. Undo puts each chat back where it was.
    static func move(_ app: AppModel, _ ids: Set<String>, to projectId: String?) {
        let moving = app.chats.filter { ids.contains($0.id) && $0.folderId != projectId }
        guard !moving.isEmpty else { return }
        let before = Dictionary(grouping: moving, by: { $0.folderId ?? "" }).mapValues { Set($0.map(\.id)) }
        let from = app.project(moving.first?.folderId)
        withAnimation(Motion.standard) { app.moveChats(Set(moving.map(\.id)), toProject: projectId) }
        Haptics.tap()
        let noun = moving.count == 1 ? "Chat" : "\(moving.count) chats"
        let target = app.project(projectId)
        let text: String
        if let target { text = "\(noun) moved to \(target.name)" }
        else if let from, before.count == 1 { text = "\(noun) moved out of \(from.name)" }
        else { text = "\(noun) moved to your chat list" }
        app.toasts.show(text, symbol: target?.symbolName ?? "tray.and.arrow.up", action: (label: "Undo", run: { [app] in
            withAnimation(Motion.standard) {
                for (pid, group) in before { app.moveChats(group, toProject: pid.isEmpty ? nil : pid) }
            }
        }))
    }

    /// The chats as a JSON file, for the share sheet; says so if the file can't be made.
    static func export(_ app: AppModel, _ ids: Set<String>, sheets: ListSheets) {
        Task {
            do {
                sheets.share = SharedFile(url: try await app.exportChats(ids))
            } catch {
                app.toasts.show("Couldn't make the file to share", symbol: "exclamationmark.triangle")
            }
        }
    }

    static func togglePin(_ app: AppModel, _ chat: Chat) {
        withAnimation(Motion.standard) { app.patchChat(chat.id) { $0.pinned.toggle() } }
        Haptics.selection()
    }
}

/// A chat row that opens the chat, with archive, pin and delete on a trailing swipe and everything
/// else in its menu. Nothing on the leading side: a left-to-right swipe belongs to navigation (back
/// from a project's page).
///
/// In Chats (`history`) it's a quiet row on the page that lights up under your finger; on the
/// project screen it's a row on the screen's grouped card.
struct ChatListRow: View {
    let chat: Chat
    let sheets: ListSheets
    var showsProject = false
    var dayShown = false
    var showsPin = true
    /// In Chats: a plain row of what kind of chat it is, its title, its time and a line of it.
    var history = false
    /// While Chats is selecting, whether this row is ticked; nil the rest of the time. A tap then
    /// ticks it rather than opening it, and its swipes and menu stand aside.
    var selection: Bool? = nil
    /// Chats' own way into selecting, from a row's menu, with that row already ticked.
    var onSelect: (() -> Void)? = nil
    var onToggle: (() -> Void)? = nil
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if history { historyRow } else { groupedRow }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: selection == nil) {
            if selection == nil {
                Button { ChatOps.archive(app, [chat.id], to: !chat.archived) } label: {
                    Label(chat.archived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
                .tint(Color.qTileSlate)
                Button { ChatOps.togglePin(app, chat) } label: {
                    Label(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin")
                }
                .tint(Color.qSwipePin)
                // Not role: .destructive. That role tells the list the row is already gone, but
                // deleting asks first; the list and the data then disagree, and the app crashes.
                Button { sheets.deletingChats = [chat.id] } label: { Label("Delete", systemImage: "trash") }
                    .tint(Color.qSwipeDelete)
            }
        }
    }

    /// A row in Chats: no card and no rule, nothing but the chat, lighting up under the finger.
    /// While selecting, a tap ticks the row rather than opening the chat.
    private var historyRow: some View {
        Button {
            if selection != nil { onToggle?() } else { app.openChat(chat.id) }
        } label: {
            HistoryRow(chat: chat, selection: selection)
                .padding(.horizontal, Space.xs)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(HistoryPressStyle())
        .accessibilityAddTraits(selection == true ? .isSelected : [])
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.m, style: .continuous))
        // Selecting, a hold does nothing: the bar at the foot acts on the ticked rows.
        .contextMenu { if selection == nil { menu } }
        .listRowInsets(EdgeInsets(top: 0, leading: Space.m, bottom: 0, trailing: Space.m))
        .listRowBackground(Color.qBase)
        .listRowSeparator(.hidden)
    }

    /// A row on a project's card, opening its chat in front.
    private var groupedRow: some View {
        Button { app.openChat(chat.id) } label: {
            ChatRow(chat: chat, showsProject: showsProject, dayShown: dayShown, showsPin: showsPin)
                .padding(.vertical, Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .listRowBackground(Color.qRaised)
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
        if let onSelect {
            Button(action: onSelect) { Label("Select", systemImage: "checkmark.circle") }
        }
        Button { sheets.rename(chat) } label: { Label("Rename", systemImage: "pencil") }
        Button { ChatOps.togglePin(app, chat) } label: {
            Label(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin")
        }
        ProjectMoveMenu(app, ids: [chat.id]) { sheets.editor = ProjectEditorRequest(moving: [chat.id]) }
        Button {
            if app.duplicateChat(chat.id) != nil { app.toasts.show("Duplicated", symbol: "plus.square.on.square") }
        } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Menu {
            Button { sheets.pdf = PDFRequest(chatId: chat.id) } label: { Label("PDF", systemImage: "doc.richtext") }
            Button {
                ChatOps.export(app, [chat.id], sheets: sheets)
            } label: { Label("JSON backup", systemImage: "curlybraces") }
        } label: { Label("Export", systemImage: "square.and.arrow.up") }
        Button { ChatOps.archive(app, [chat.id], to: !chat.archived) } label: {
            Label(chat.archived ? "Unarchive" : "Archive", systemImage: "archivebox")
        }
        Divider()
        Button(role: .danger) { sheets.deletingChats = [chat.id] } label: { Label("Delete", systemImage: "trash") }
    }
}

// MARK: - Chats

/// One chat in Chats, quietly: a mark for what kind it is (a chat, or a project's in that project's
/// colour), its title and the time, and under them one line: what was said last, a draft left in
/// it, or a reply being written. A dot by the time for a reply you haven't read. Pinned chats have
/// a group of their own, so a row carries no pin. While selecting, the mark gives way to a tick.
struct HistoryRow: View {
    let chat: Chat
    var selection: Bool? = nil
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .callout) private var markSide: CGFloat = 24
    /// How far above the title's baseline the mark has its middle, so it sits level with the
    /// title's letters rather than with the two lines together.
    @ScaledMetric(relativeTo: .callout) private var markLift: CGFloat = 5.5

    var body: some View {
        let project = app.project(of: chat)
        let writing = app.sessions[chat.id]?.generating == true
        let unread = chat.unread == true
        let draft = Self.draft(of: chat)
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            ZStack {
                if let selection {
                    Image(systemName: selection ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: markSide * 0.92, weight: .regular))
                        .foregroundStyle(selection ? Color.qAccent : Color.qInk2.opacity(0.55))
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.blurReplace)
                } else if let project {
                    Image(systemName: project.symbolName)
                        .font(.system(size: markSide * 0.78, weight: .regular))
                        .foregroundStyle(project.tintColor)
                        .transition(.blurReplace)
                } else {
                    MarkView(.bubble, size: markSide * 0.95, line: 1.4)
                        .foregroundStyle(Color.qInk2)
                        .transition(.blurReplace)
                }
            }
            .frame(width: markSide, height: markSide)
            // A Sendable closure, so it takes the lift as a value rather than reading it from the row.
            .alignmentGuide(.firstTextBaseline) { [markLift] d in d[VerticalAlignment.center] + markLift }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(chat.title)
                        .displayFont { .system(.callout, weight: unread ? .bold : .semibold, design: $0) }
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Spacer(minLength: Space.xs)
                    Text(Fmt.stamp(chat.updatedAt, dayShown: true))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(unread ? Color.qAccent : Color.qInk2)
                    if unread {
                        Circle()
                            .fill(Color.qAccent)
                            .frame(width: 8, height: 8)
                            .transition(.pop)
                    }
                }
                Group {
                    if writing {
                        HStack(spacing: Space.s) {
                            LiveDot(size: 6)
                            Text("Writing…")
                        }
                        .foregroundStyle(Color.qAccent)
                    } else if let draft {
                        // Something half-written and not sent, as Mail marks a draft: where you were.
                        Text("Draft: \(draft)")
                            .foregroundStyle(Color.qAccent)
                    } else if let p = chat.lastPreview, !p.isEmpty {
                        Text(p)
                            .foregroundStyle(Color.qInk2)
                    } else {
                        Text("No messages yet")
                            .italic()
                            .foregroundStyle(Color.qInk2)
                    }
                }
                .font(.subheadline)
                .lineLimit(1)
            }
        }
        .animation(Motion.quick, value: writing)
        .animation(Motion.bouncy, value: unread)
        .animation(Motion.quick, value: selection)
        .accessibilityElement(children: .combine)
        .accessibilityValue([unread ? "New reply" : nil, draft != nil ? "Draft" : nil, chat.pinned ? "Pinned" : nil, project.map { "In \($0.name)" }]
            .compactMap { $0 }.joined(separator: ", "))
    }

    /// The start of an unsent message left in a chat, on one line; nil when there's none.
    static func draft(of chat: Chat) -> String? {
        guard let d = chat.draft?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return nil }
        return String(d.split(whereSeparator: \.isNewline).first ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// "3 hours ago", "Yesterday", "Last month".
    static func ago(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        let s = date.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

/// The finger's mark on a row in Chats: a soft wash in a rounded shape that reaches a little past
/// the row's text, lit the moment it lands and let go gently.
struct HistoryPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.qInk.opacity(configuration.isPressed ? 0.06 : 0),
                        in: .rect(cornerRadius: Radius.m, style: .continuous))
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.25), value: configuration.isPressed)
    }
}

/// "Move to project": every project (a check on the one the chats are already in), out of any
/// project, or a new one made for them. Takes the app model directly rather than from the
/// environment, since it's built inside context menus.
struct ProjectMoveMenu: View {
    let app: AppModel
    let ids: Set<String>
    var title = "Move to project"
    var onMoved: () -> Void = {}
    let newProject: () -> Void

    init(_ app: AppModel, ids: Set<String>, title: String = "Move to project", onMoved: @escaping () -> Void = {},
         newProject: @escaping () -> Void) {
        self.app = app
        self.ids = ids
        self.title = title
        self.onMoved = onMoved
        self.newProject = newProject
    }

    var body: some View {
        let homes = Set(app.chats.filter { ids.contains($0.id) }.map { app.project($0.folderId)?.id ?? "" })
        let current = homes.count == 1 ? homes.first.flatMap { $0.isEmpty ? nil : $0 } : nil
        Menu {
            if homes.contains(where: { !$0.isEmpty }) {
                Button { move(to: nil) } label: { Label("Remove from project", systemImage: "tray.and.arrow.up") }
            }
            Section {
                ForEach(app.projects) { p in
                    Button { move(to: p.id) } label: {
                        Label(p.name, systemImage: p.id == current ? "checkmark" : p.symbolName)
                    }
                    .disabled(p.id == current)
                }
            }
            Button(action: newProject) { Label("New project…", systemImage: "plus") }
        } label: {
            Label(title, systemImage: "folder")
        }
    }

    private func move(to id: String?) {
        ChatOps.move(app, ids, to: id)
        onMoved()
    }
}

/// Hosts everything in `ListSheets` for one screen.
private struct ListSheetsHost: ViewModifier {
    @Bindable var sheets: ListSheets
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .alert("Rename chat", isPresented: Binding(get: { sheets.renaming != nil }, set: { if !$0 { sheets.renaming = nil } })) {
                TextField("Title", text: $sheets.renameText)
                Button("Rename") {
                    if let c = sheets.renaming {
                        let t = sheets.renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { app.patchChat(c.id) { $0.title = t; $0.titleAuto = false } }
                    }
                    sheets.renaming = nil
                }
                Button("Cancel", role: .cancel) { sheets.renaming = nil }
            }
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { sheets.deletingChats != nil }, set: { if !$0 { sheets.deletingChats = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .danger) {
                    if let ids = sheets.deletingChats {
                        withAnimation(Motion.standard) { app.deleteChats(ids) }
                        Haptics.warning()
                    }
                    sheets.deletingChats = nil
                }
            } message: {
                Text("Every message and branch is removed from this iPhone. This can't be undone.")
            }
            .sheet(item: $sheets.share) { f in ShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
            .sheet(item: $sheets.pdf) { r in PDFExportSheet(chatId: r.chatId) }
            .sheet(item: $sheets.editor, onDismiss: editorClosed) { r in
                ProjectEditor(project: r.project,
                              newTint: .suggested(after: app.folders.count),
                              onSave: { p in saved(p, request: r) },
                              onDelete: { p in
                                  sheets.deleteWhenClosed = p
                                  sheets.editor = nil
                              })
                    .modifier(GrownFrom(source: r.from, shelf: sheets.shelf))
            }
            .sheet(item: $sheets.instructionsFor) { p in ProjectInstructionsSheet(project: p) }
            .sheet(item: $sheets.addingChatsTo) { p in AddChatsSheet(project: p) }
            .projectDeletion($sheets.deletingProject)
    }

    private var deleteTitle: String {
        let n = sheets.deletingChats?.count ?? 0
        return n == 1 ? "Delete this chat?" : "Delete \(n) chats?"
    }

    private func saved(_ p: Project, request r: ProjectEditorRequest) {
        guard r.project == nil else { return }
        if !r.moving.isEmpty {
            ChatOps.move(app, r.moving, to: p.id)
        } else if r.openAfterCreate {
            sheets.openWhenClosed = p.id
        }
    }

    private func editorClosed() {
        if let p = sheets.deleteWhenClosed {
            sheets.deleteWhenClosed = nil
            sheets.deletingProject = p
        }
        if let id = sheets.openWhenClosed {
            sheets.openWhenClosed = nil
            if app.project(id) != nil { app.push(.project(id)) }
        }
    }
}

extension View {
    func listSheets(_ sheets: ListSheets) -> some View { modifier(ListSheetsHost(sheets: sheets)) }
}

/// The editor opened from a card on the Projects shelf grows out of that card, and shrinks back
/// into it; opened from anywhere else, it rises as a sheet does.
private struct GrownFrom: ViewModifier {
    let source: String?
    let shelf: Namespace.ID?

    func body(content: Content) -> some View {
        if let source, let shelf {
            content.navigationTransition(.zoom(sourceID: source, in: shelf))
        } else {
            content
        }
    }
}
