import SwiftUI

/// Chats, the first of the island's places: every chat, quietly, under small glass pills that say
/// when (pinned ones first, then today, yesterday, this week and earlier), below the place's name.
/// The gear at the top opens Settings and the magnifier searches, as does pulling the list down
/// past its top. A row opens its chat; it swipes left for archive, pin and delete, and holds for
/// everything else, Select among it. The archive is a page of its own, from the foot of the list,
/// and lists the same way under the system's bar, which has its way back.
struct ChatListView: View {
    /// The archive's own page rather than Chats.
    var archived = false
    @Environment(AppModel.self) private var app
    @Environment(SearchPull.self) private var pull
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheets = ListSheets()
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmBulkDelete = false
    @State private var emptyShown = false

    /// The chats this page lists, most recently touched first.
    private var listed: [Chat] { app.chats.filter { $0.archived == archived } }

    /// The list as it's drawn: each group's pill, then its chats. Pinned chats are a group of their
    /// own at the top of Chats; the archive keeps to the days.
    private func lines(_ chats: [Chat]) -> [ChatsLine] {
        var out: [ChatsLine] = []
        let pinned = archived ? [] : chats.filter(\.pinned)
        if !pinned.isEmpty {
            out.append(.day("Pinned"))
            out += pinned.map(ChatsLine.chat)
        }
        let rest = archived ? chats : chats.filter { !$0.pinned }
        // Grouping keeps each day's chats in the order they came in.
        let byDay = Dictionary(grouping: rest) { Fmt.dayGroup($0.updatedAt) }
        for day in Fmt.DayGroup.allCases {
            guard let group = byDay[day], !group.isEmpty else { continue }
            out.append(.day(day.rawValue))
            out += group.map(ChatsLine.chat)
        }
        return out
    }

    private var archivedCount: Int { app.chats.reduce(0) { $0 + ($1.archived ? 1 : 0) } }

    private var title: String {
        if selecting { return selection.isEmpty ? "Select chats" : "\(selection.count) selected" }
        return archived ? "Archived" : "Chats"
    }

    var body: some View {
        let chats = listed
        page(chats)
            .animation(reduceMotion ? nil : Motion.standard, value: selecting)
            .animation(reduceMotion ? nil : Motion.standard, value: app.exportNudgeDue)
            .onChange(of: selecting) { _, on in app.selectingChats = on }
            // Something else came in front while selecting (a notification, a quick action): selecting ends.
            .onChange(of: app.selectingChats) { _, on in if !on && selecting { endSelecting() } }
            .onDisappear {
                if selecting { endSelecting() }
                app.selectingChats = false
            }
            .listSheets(sheets)
            // Deleting a selection ends selecting in the same update, so the list changes once.
            .confirmationDialog(bulkDeleteTitle, isPresented: $confirmBulkDelete, titleVisibility: .visible) {
                Button("Delete", role: .danger) {
                    let ids = selection
                    withAnimation(Motion.standard) {
                        app.deleteChats(ids)
                        selection = []
                        selecting = false
                    }
                    Haptics.warning()
                }
            } message: {
                Text("Every message and branch is removed from this iPhone. This can't be undone.")
            }
    }

    /// Chats under its own header, its name at the top of the list; the archive under the system's
    /// bar, for its way back.
    @ViewBuilder
    private func page(_ chats: [Chat]) -> some View {
        if archived {
            list(chats)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.large)
                .navigationBarBackButtonHidden(selecting)
                .toolbar { archiveBars }
                // Selecting, the island steps down and the bar of actions takes its place.
                .clearsIsland(!selecting)
                .tracksPlaceScroll()
                .overlay {
                    if chats.isEmpty { archiveEmpty }
                }
        } else {
            Group {
                if chats.isEmpty && !selecting {
                    PlaceEmpty(title: "Chats") { empty }
                } else {
                    list(chats)
                        .pullsToSearch(pull, enabled: !selecting) { app.openSearch() }
                }
            }
            .background(Color.qBase.ignoresSafeArea())
            // Named for the archive's way back, though its own bar is hidden.
            .navigationTitle("Chats")
            .placeHeader { header }
            .toolbar {
                if selecting { selectionBar }
            }
            .clearsIsland(!selecting)
        }
    }

    private func list(_ chats: [Chat]) -> some View {
        List {
            if !archived {
                PlaceTitle(text: "Chats")
                    .listRowInsets(EdgeInsets(top: 0, leading: PlaceTitle.inset, bottom: 0, trailing: Space.l))
                    .listRowBackground(Color.qBase)
                    .listRowSeparator(.hidden)
            }
            if !archived && !selecting && app.exportNudgeDue {
                BackupNudge()
                    .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.l, bottom: Space.s, trailing: Space.l))
                    .listRowBackground(Color.qBase)
                    .listRowSeparator(.hidden)
                    .transition(.opacity)
            }
            ForEach(lines(chats)) { line in
                switch line {
                case .day(let name):
                    DayPill(title: name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets(top: Space.m, leading: Space.l, bottom: Space.xs, trailing: Space.l))
                        .listRowBackground(Color.qBase)
                        .listRowSeparator(.hidden)
                case .chat(let chat):
                    ChatListRow(chat: chat, sheets: sheets, history: true,
                                selection: selecting ? selection.contains(chat.id) : nil,
                                onSelect: { startSelecting(with: chat.id) },
                                onToggle: { toggle(chat.id) })
                }
            }
            if !archived && !selecting && archivedCount > 0 {
                archiveRow
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.qBase)
    }

    private var bulkDeleteTitle: String {
        selection.count == 1 ? "Delete this chat?" : "Delete \(selection.count) chats?"
    }

    // MARK: Bars

    /// Chats' header: the gear and the magnifier, or while chats are being picked, a way to pick
    /// them all and a way out, with how many are picked between them.
    @ViewBuilder
    private var header: some View {
        if selecting {
            PlaceHeader(title: title, alwaysTitled: true) {
                HeaderPill(label: allSelected ? "Deselect All" : "Select All", action: selectAll)
            } trailing: {
                HeaderPill(label: "Done", prominent: true, action: endSelecting)
            }
        } else {
            PlaceHeader(title: "Chats")
        }
    }

    private var allSelected: Bool {
        let all = Set(listed.map(\.id))
        return !all.isEmpty && all.isSubset(of: selection)
    }

    private func selectAll() {
        let all = Set(listed.map(\.id))
        Haptics.selection()
        withAnimation(Motion.quick) {
            selection = all.isSubset(of: selection) ? [] : all
        }
    }

    @ToolbarContentBuilder
    private var archiveBars: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All", action: selectAll)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { endSelecting() }
                    .fontWeight(.semibold)
            }
            selectionBar
        }
    }

    /// What can be done to the chats picked, along the foot of the screen.
    @ToolbarContentBuilder
    private var selectionBar: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            ProjectMoveMenu(app, ids: selection, title: "Move", onMoved: endSelecting) {
                let ids = selection
                endSelecting()
                sheets.editor = ProjectEditorRequest(moving: ids)
            }
            .disabled(selection.isEmpty)
            Spacer()
            Button {
                ChatOps.archive(app, selection, to: !archived)
                endSelecting()
            } label: {
                Label(archived ? "Unarchive" : "Archive", systemImage: "archivebox")
            }
            .disabled(selection.isEmpty)
            Spacer()
            Button {
                ChatOps.export(app, selection, sheets: sheets)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(selection.isEmpty)
            Spacer()
            Menu {
                Button {
                    withAnimation(Motion.standard) { app.patchChats(selection) { $0.pinned = true } }
                    endSelecting()
                } label: { Label("Pin", systemImage: "pin") }
                Button {
                    withAnimation(Motion.standard) { app.patchChats(selection) { $0.pinned = false } }
                    endSelecting()
                } label: { Label("Unpin", systemImage: "pin.slash") }
                Divider()
                Button(role: .danger) { confirmBulkDelete = true } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(selection.isEmpty)
        }
    }

    // MARK: Rows

    /// The archive, at the foot of Chats: its own page, listed the same way.
    private var archiveRow: some View {
        NavigationLink(value: Route.archived) {
            HStack(spacing: Space.m) {
                Image(systemName: "archivebox")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.qInk2)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("Archived")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.qInk)
                Spacer(minLength: Space.s)
                Text(archivedCount.formatted())
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
            .padding(.horizontal, Space.xs)
            .padding(.vertical, 10)
        }
        .listRowInsets(EdgeInsets(top: Space.l, leading: Space.m, bottom: 0, trailing: Space.l))
        .listRowBackground(Color.qBase)
        .listRowSeparator(.hidden)
        .accessibilityValue("\(archivedCount) chats")
    }

    /// No chats: what Chats is for, in the middle of the page, and the way to the archive if
    /// anything is in it. Drifts in as the list empties.
    private var empty: some View {
        EmptyState(title: "No chats yet",
                   message: "Your chats are kept only on this iPhone, until you export them.",
                   showMark: false) {
            if archivedCount > 0 {
                Button {
                    Haptics.selection()
                    app.push(.archived)
                } label: {
                    Label("Archived", systemImage: "archivebox")
                }
                .buttonStyle(.glass)
                .accessibilityValue("\(archivedCount) chats")
            }
        }
        .entrance(emptyShown, role: .lead)
        .onAppear { emptyShown = true }
        .onDisappear { emptyShown = false }
    }

    /// Sits at the optical centre of the space, and drifts in when the archive empties.
    private var archiveEmpty: some View {
        EmptyState(title: "Nothing archived",
                   message: "Swipe a chat to archive it. Search still finds it.",
                   showMark: false) {
            EmptyView()
        }
        .entrance(emptyShown, role: .lead)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: .center, vertical: .opticalCenter))
        .onAppear { emptyShown = true }
        .onDisappear { emptyShown = false }
        .allowsHitTesting(false)
    }

    // MARK: Selecting

    /// From a row's menu: selecting starts with that row ticked.
    private func startSelecting(with id: String) {
        Haptics.selection()
        withAnimation(reduceMotion ? nil : Motion.standard) {
            selection = [id]
            selecting = true
        }
    }

    private func toggle(_ id: String) {
        Haptics.selection()
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func endSelecting() {
        withAnimation(reduceMotion ? nil : Motion.standard) {
            selecting = false
            selection = []
        }
    }
}

/// A line of Chats: a group's pill, or a chat.
private enum ChatsLine: Identifiable {
    case day(String)
    case chat(Chat)

    var id: String {
        switch self {
        case .day(let name): "day:\(name)"
        case .chat(let chat): chat.id
        }
    }
}

/// A group's name in a small pill of glass, as Photos marks its days.
private struct DayPill: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.qInk)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .glassEffect(.regular, in: .capsule)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The backup reminder, at the top of Chats until a backup is made or it's put off: a line, and a
/// way to it.
private struct BackupNudge: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: Space.s) {
            Button {
                Haptics.selection()
                app.push(.section(.data))
            } label: {
                HStack(spacing: Space.m) {
                    Image(systemName: "externaldrive.badge.timemachine")
                        .font(.body)
                        .foregroundStyle(Color.qAccent)
                        .frame(width: 24)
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
        .background(Color.qInk.opacity(0.05), in: .rect(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Row

/// One chat in a list: its title in the chosen typeface and the time, a line of what was said
/// last, and under it, in one quiet line, only the details that set it apart (a project where
/// chats from several are mixed, a persona, a model other than the one a new chat would get,
/// incognito) with the cost at the end. A dot before the time means a reply arrived that you
/// haven't opened yet.
struct ChatRow: View {
    let chat: Chat
    var showsProject = false
    /// The list's headings already name the day, so the stamp can give the time.
    var dayShown = false
    /// Off in a Pinned section, which says it already.
    var showsPin = true
    @Environment(AppModel.self) private var app

    var body: some View {
        let unread = chat.unread == true
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(chat.title)
                    .displayFont { .system(.body, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                stamp(unread: unread)
            }
            // A reply still coming in (you can leave a chat mid-reply) shows as a live line.
            if isWriting {
                HStack(spacing: Space.s) {
                    LiveDot()
                    Text("Writing…")
                        .foregroundStyle(Color.qAccent)
                }
                .font(.subheadline.weight(.medium))
                .transition(.opacity)
                .accessibilityLabel("Writing a reply")
            } else {
                preview
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(1)
                    .transition(.opacity)
            }
            let tags = self.tags
            let cost = app.settings.ui.showCosts && chat.totalCostUsd > 0 ? Fmt.usd(chat.totalCostUsd) : nil
            if !tags.isEmpty || cost != nil {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    details(tags)
                    Spacer(minLength: 0)
                    if let cost {
                        Text(cost)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                    }
                }
                .padding(.top, 1)
            }
        }
        .animation(Motion.standard, value: chat.title)
        .animation(Motion.quick, value: isWriting)
        .animation(Motion.bouncy, value: unread)
        .accessibilityElement(children: .combine)
        .accessibilityValue(unread ? "New reply" : "")
    }

    /// The details in one line, each with its mark, separated by thin dots. The project, when
    /// shown, takes its own colour.
    private func details(_ tags: [ChatTag]) -> some View {
        var line = Text("")
        let dot = Text("  ·  ").foregroundStyle(Color.qInk2.opacity(0.6))
        for (i, tag) in tags.enumerated() {
            let mark = tag.symbol.map { Text("\(Image(systemName: $0)) ") } ?? Text("")
            let lead = tag.lead.map { Text("\($0) ") } ?? Text("")
            var piece = Text("\(mark)\(lead)\(tag.label)")
            if let tint = tag.tint { piece = piece.foregroundStyle(tint) }
            line = i == 0 ? piece : Text("\(line)\(dot)\(piece)")
        }
        return line
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.qInk2)
            .lineLimit(1)
            // Read as the words alone, not the names of the marks between them.
            .accessibilityLabel(tags.map(\.label).joined(separator: ", "))
    }

    private func stamp(unread: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if unread {
                Circle()
                    .fill(Color.qAccent)
                    .frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .transition(.pop)
                    .accessibilityHidden(true)
            } else if chat.pinned && showsPin {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.qInk2)
                    .transition(.pop)
                    .accessibilityLabel("Pinned")
            }
            Text(Fmt.stamp(chat.updatedAt, dayShown: dayShown))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(unread ? Color.qAccent : Color.qInk2)
        }
    }

    private var isWriting: Bool { app.sessions[chat.id]?.generating == true }

    @ViewBuilder
    private var preview: some View {
        if let d = chat.draft?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            Text("\(Text("Draft").foregroundStyle(Color.qAccent).fontWeight(.medium)) \(d)")
        } else if let p = chat.lastPreview, !p.isEmpty {
            Text(p)
        } else {
            Text("No messages yet").italic()
        }
    }

    /// What sets this chat apart from a new one, if anything.
    private var tags: [ChatTag] {
        let persona = app.preset(chat.systemPromptId)
        let project = app.project(of: chat)
        var tags: [ChatTag] = []
        if showsProject, let project {
            tags.append(ChatTag(id: "project", symbol: project.symbolName, label: project.name, tint: project.tintColor))
        }
        if let persona { tags.append(ChatTag(id: "persona", lead: persona.icon ?? "◦", label: persona.name)) }
        let usual = persona?.modelId ?? project?.modelId ?? app.settings.defaultModelId
        if !chat.modelId.isEmpty && chat.modelId != usual {
            tags.append(ChatTag(id: "model", label: app.modelName(chat.modelId)))
        }
        return tags
    }
}

/// A small fact about a chat, shown as a pill under its preview.
struct ChatTag: Identifiable {
    let id: String
    var symbol: String? = nil
    var lead: String? = nil
    let label: String
    var tint: Color? = nil
}
