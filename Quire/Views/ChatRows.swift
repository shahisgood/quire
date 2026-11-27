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
    /// What to do once the editor sheet has finished closing: open the project it just made, or
    /// ask about deleting the one it was editing. Done then, not straight away, so a push or a
    /// dialog never starts while the sheet is still on its way down.
    var openWhenClosed: String? = nil
    var deleteWhenClosed: Project? = nil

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

    static func togglePin(_ app: AppModel, _ chat: Chat) {
        withAnimation(Motion.standard) { app.patchChat(chat.id) { $0.pinned.toggle() } }
        Haptics.selection()
    }
}

/// A chat row that opens the chat, with archive, pin and delete on a trailing swipe and everything
/// else in its menu. Nothing on the leading side: a left-to-right swipe belongs to navigation (back
/// from a screen, or settings in from the chat list).
///
/// In the chat list (`plain`) each chat is a card on the page that gives a little under your
/// finger; on the project screen it's a row on the screen's grouped card.
struct ChatListRow: View {
    let chat: Chat
    let sheets: ListSheets
    var showsProject = false
    var plain = false
    var dayShown = false
    var showsPin = true
    /// In the chat list, where the row sits in its day's card; nil for a card of its own.
    var position: RowPosition? = nil
    /// In Chats (View all): a plain row of what kind of chat it is, its title and how long ago.
    var history = false
    @Environment(AppModel.self) private var app
    @Environment(\.editMode) private var editMode

    var body: some View {
        Group {
            if history { historyRow } else if plain, let position { segment(position) } else if plain { card } else { groupedRow }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { ChatOps.archive(app, [chat.id], to: !chat.archived) } label: {
                Label(chat.archived ? "Unarchive" : "Archive", systemImage: "archivebox")
            }
            .tint(Color.qTileSlate)
            Button { ChatOps.togglePin(app, chat) } label: {
                Label(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin")
            }
            .tint(Color.qSwipePin)
            // Not role: .destructive. That role tells the list the row is already gone, but deleting
            // asks first; the list and the data then disagree, and the app crashes.
            Button { sheets.deletingChats = [chat.id] } label: { Label("Delete", systemImage: "trash") }
                .tint(Color.qSwipeDelete)
        }
    }

    /// While selecting, taps go to the list (which ticks the row) rather than opening the chat.
    private var card: some View {
        Button {
            app.show(chat: chat.id)
        } label: {
            ChatRow(chat: chat, showsProject: showsProject, dayShown: dayShown, showsPin: showsPin)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CardSurface(radius: Radius.l))
                .contentShape(.rect(cornerRadius: Radius.l, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .allowsHitTesting(editMode?.wrappedValue.isEditing != true)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.l, style: .continuous))
        .contextMenu { menu }
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
        .listRowBackground(Color.qBase)
        .listRowSeparator(.hidden)
    }

    /// A row in Chats: no card, nothing but the chat, lighting up under the finger.
    private var historyRow: some View {
        Button {
            app.show(chat: chat.id)
        } label: {
            HistoryRow(chat: chat)
                .padding(.horizontal, Space.xs)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(HistoryPressStyle())
        .allowsHitTesting(editMode?.wrappedValue.isEditing != true)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.m, style: .continuous))
        .contextMenu { menu }
        .listRowInsets(EdgeInsets(top: 0, leading: Space.l, bottom: 0, trailing: Space.l))
        .listRowBackground(Color.qBase)
        .listRowSeparator(.hidden)
    }

    /// A row in one of the chat list's cards: the card is drawn behind the row by its position,
    /// rounded at the ends and divided by hairlines, so a day's chats read as one piece; a row
    /// lights up under the finger like a settings row.
    private func segment(_ position: RowPosition) -> some View {
        Button {
            app.show(chat: chat.id)
        } label: {
            ChatRow(chat: chat, showsProject: showsProject, dayShown: dayShown, showsPin: showsPin)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(position.shape)
        }
        .buttonStyle(SegmentPressStyle(position: position))
        .allowsHitTesting(editMode?.wrappedValue.isEditing != true)
        .contentShape(.contextMenuPreview, position.shape)
        .contextMenu { menu }
        .listRowInsets(EdgeInsets(top: 0, leading: Space.l, bottom: 0, trailing: Space.l))
        .listRowBackground(SegmentBackground(position: position))
        .listRowSeparator(.hidden)
    }

    // The link sits behind the row, invisible, so the row opens the chat without a chevron.
    private var groupedRow: some View {
        ZStack {
            NavigationLink(value: Route.chat(chat.id)) { EmptyView() }
                .opacity(0)
            ChatRow(chat: chat, showsProject: showsProject, dayShown: dayShown, showsPin: showsPin)
                .padding(.vertical, Space.xs)
        }
        .listRowBackground(Color.qRaised)
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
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
                if let url = try? app.exportChats([chat.id]) { sheets.share = SharedFile(url: url) }
            } label: { Label("JSON backup", systemImage: "curlybraces") }
        } label: { Label("Export", systemImage: "square.and.arrow.up") }
        Button { ChatOps.archive(app, [chat.id], to: !chat.archived) } label: {
            Label(chat.archived ? "Unarchive" : "Archive", systemImage: "archivebox")
        }
        Divider()
        Button(role: .danger) { sheets.deletingChats = [chat.id] } label: { Label("Delete", systemImage: "trash") }
    }
}

extension View {
    /// A row with no card of its own, straight on the page.
    func plainListRow(vertical: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: vertical, leading: 16, bottom: vertical, trailing: 16))
            .listRowBackground(Color.qBase)
            .listRowSeparator(.hidden)
    }
}

// MARK: - Chats

/// One chat in Chats, as Claude lists its own: a mark for what kind it is (a chat, a project's in
/// that project's colour, an incognito one), its title, and under it how long ago it was touched,
/// or that a reply is being written. At the end, a dot for a reply you haven't read, or a pin.
struct HistoryRow: View {
    let chat: Chat
    @Environment(AppModel.self) private var app

    var body: some View {
        let project = app.project(of: chat)
        let writing = app.sessions[chat.id]?.generating == true
        let unread = chat.unread == true
        HStack(alignment: .center, spacing: Space.l) {
            Group {
                if !chat.memoryEnabled {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(Color.qInk2)
                } else if let project {
                    Image(systemName: project.symbolName)
                        .foregroundStyle(project.tintColor)
                } else {
                    Image(systemName: "bubble.left")
                        .foregroundStyle(Color.qInk2)
                }
            }
            .font(.system(size: 18, weight: .regular))
            .frame(width: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title)
                    .font(.body.weight(unread ? .semibold : .regular))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if writing {
                    HStack(spacing: Space.xs) {
                        LiveDot(size: 6)
                        Text("Writing…")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.qAccent)
                } else {
                    Text(Self.ago(chat.updatedAt))
                        .font(.subheadline)
                        .foregroundStyle(Color.qInk2)
                }
            }
            Spacer(minLength: 0)
            if unread {
                Circle()
                    .fill(Color.qAccent)
                    .frame(width: 8, height: 8)
                    .transition(.pop)
            } else if chat.pinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.qInk2)
            }
        }
        .animation(Motion.quick, value: writing)
        .animation(Motion.bouncy, value: unread)
        .accessibilityElement(children: .combine)
        .accessibilityValue([unread ? "New reply" : nil, chat.pinned ? "Pinned" : nil, project.map { "In \($0.name)" },
                             chat.memoryEnabled ? nil : "Incognito"].compactMap { $0 }.joined(separator: ", "))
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

// MARK: - Cards of rows

/// Where a row sits in its card, which decides which of its corners are rounded.
enum RowPosition {
    case only, first, middle, last

    static func of(_ index: Int, in count: Int) -> RowPosition {
        if count == 1 { return .only }
        if index == 0 { return .first }
        return index == count - 1 ? .last : .middle
    }

    var roundsTop: Bool { self == .only || self == .first }
    var roundsBottom: Bool { self == .only || self == .last }

    var shape: UnevenRoundedRectangle {
        let top: CGFloat = roundsTop ? Radius.l : 0
        let bottom: CGFloat = roundsBottom ? Radius.l : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                      bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
    }
}

/// A row's share of its card: the raised surface, inset from the screen's edges, with a hairline
/// above every row but the first.
struct SegmentBackground: View {
    let position: RowPosition
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        position.shape
            .fill(Color.qRaised)
            .overlay(alignment: .top) {
                if !position.roundsTop {
                    Rectangle()
                        .fill(Color.qRule)
                        .frame(height: 1 / displayScale)
                        .padding(.leading, Space.l)
                }
            }
            .padding(.horizontal, Space.l)
    }
}

/// The finger's mark on a row in a card: the row lights up, in the card's own shape, the moment it
/// lands, and lets go gently.
struct SegmentPressStyle: ButtonStyle {
    let position: RowPosition

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.qInk.opacity(configuration.isPressed ? 0.06 : 0), in: position.shape)
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.25), value: configuration.isPressed)
    }
}

/// A label over a card in the chat list: the day in small capitals and how many chats it holds,
/// with an optional action at its end. Stays pinned while its card scrolls under it.
struct ListLabel: View {
    let text: String
    var count: Int? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(text.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(1.1)
                .foregroundStyle(Color.qInk2)
            if let count {
                Text(count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.qInk2.opacity(0.65))
            }
            Spacer(minLength: 0)
        }
        .textCase(nil)
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.l)
        .padding(.bottom, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.qBase)
        .listRowInsets(EdgeInsets())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
            }
            .sheet(item: $sheets.instructionsFor) { p in ProjectInstructionsSheet(project: p) }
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
