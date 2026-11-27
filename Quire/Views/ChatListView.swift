import SwiftUI

/// Every chat, as Claude lists its own: a plain column of titles, each with what kind of chat it
/// is and how long ago it was touched, pinned ones first. Search sits in glass at the foot of the
/// screen, within the thumb's reach, with New chat above it; typing turns the list into what
/// matches, titles first and then words inside messages. A chat's row swipes left for archive, pin
/// and delete, and holds for everything else; ··· selects several, or shows the archive.
struct ChatListView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var emptyShown = false
    @State private var showArchived = false
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<String> = []
    @State private var sheets = ListSheets()
    @State private var confirmBulkDelete = false

    private var isSearching: Bool { query.trimmingCharacters(in: .whitespaces).count > 0 }
    /// The field has the keyboard or holds something: the list is about search now.
    private var searchActive: Bool { searchFocused || isSearching }
    private var isEditing: Bool { editMode.isEditing }
    /// Every chat, in or out of a project; the archive instead when that's shown. Pinned first,
    /// then the most recently touched.
    private var listed: [Chat] {
        let visible = app.chats.filter { $0.archived == showArchived }
        return visible.filter(\.pinned) + visible.filter { !$0.pinned }
    }

    private var bulkDeleteTitle: String {
        selection.count == 1 ? "Delete this chat?" : "Delete \(selection.count) chats?"
    }

    private var title: String {
        if isEditing { return selection.isEmpty ? "Select chats" : "\(selection.count) selected" }
        return showArchived ? "Archived" : "Chats"
    }

    var body: some View {
        List(selection: $selection) {
            if isSearching {
                searchSections
            } else {
                ForEach(listed) { chat in
                    ChatListRow(chat: chat, sheets: sheets, history: true)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.qBase)
        .environment(\.editMode, $editMode)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: query) { await runSearch() }
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isEditing { foot }
        }
        .overlay {
            if listed.isEmpty && !isSearching { emptyState }
        }
        // Selecting, a sideways pull is the list's own, not the menu's.
        .onChange(of: isEditing, initial: true) { _, busy in app.chatsBusy = busy }
        .onDisappear { app.chatsBusy = false }
        // The menu's search button lands here with the field ready.
        .onChange(of: app.searchPending, initial: true) { _, pending in
            guard pending else { return }
            app.searchPending = false
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                searchFocused = true
            }
        }
        .animation(Motion.standard, value: showArchived)
        .animation(Motion.standard, value: isEditing)
        .animation(reduceMotion ? nil : Motion.quick, value: searchActive)
        .listSheets(sheets)
        // Deleting a selection ends selecting in the same update, so the list changes once.
        .confirmationDialog(bulkDeleteTitle, isPresented: $confirmBulkDelete, titleVisibility: .visible) {
            Button("Delete", role: .danger) {
                let ids = selection
                withAnimation(Motion.standard) {
                    app.deleteChats(ids)
                    selection = []
                    editMode = .inactive
                }
                Haptics.warning()
            }
        } message: {
            Text("Every message and branch is removed from this iPhone. This can't be undone.")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if isEditing {
                Button("Done") { withAnimation { editMode = .inactive; selection = [] } }
                    .fontWeight(.semibold)
            } else {
                MenuButton()
            }
        }
        if !isEditing {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { withAnimation { editMode = .active } } label: { Label("Select chats", systemImage: "checkmark.circle") }
                    Toggle(isOn: $showArchived) {
                        Label("Show archived (\(app.chats.filter(\.archived).count))", systemImage: "archivebox")
                    }
                    Divider()
                    Button { app.push(.memory) } label: { Label("Memory", systemImage: "brain") }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        if isEditing {
            ToolbarItemGroup(placement: .bottomBar) {
                ProjectMoveMenu(app, ids: selection, title: "Move", onMoved: finishBulk) {
                    let ids = selection
                    finishBulk()
                    sheets.editor = ProjectEditorRequest(moving: ids)
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button { ChatOps.archive(app, selection, to: !showArchived); finishBulk() } label: {
                    Label(showArchived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button {
                    if let url = try? app.exportChats(selection) { sheets.share = SharedFile(url: url) }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Menu {
                    Button { withAnimation(Motion.standard) { app.patchChats(selection) { $0.pinned = true } }; finishBulk() } label: { Label("Pin", systemImage: "pin") }
                    Button { withAnimation(Motion.standard) { app.patchChats(selection) { $0.pinned = false } }; finishBulk() } label: { Label("Unpin", systemImage: "pin.slash") }
                    Divider()
                    Button(role: .danger) { confirmBulkDelete = true } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .disabled(selection.isEmpty)
            }
        }
    }

    // MARK: Foot

    /// New chat, then the search field, in glass at the foot, over a fade so the list goes under
    /// them. While you search, New chat steps aside and Cancel comes in.
    private var foot: some View {
        VStack(alignment: .trailing, spacing: Space.m) {
            if !searchActive && !showArchived {
                NewChatButton(capsule: true)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
            HStack(spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.qInk2)
                        .accessibilityHidden(true)
                    TextField(showArchived ? "Search the archive" : "Search", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .foregroundStyle(Color.qInk)
                        .tint(Color.qAccent)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.qInk2)
                        }
                        .buttonStyle(.plain)
                        .transition(.pop)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, Space.l)
                .frame(height: 50)
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
                .onTapGesture { searchFocused = true }
                if searchActive {
                    Button("Cancel") {
                        searchFocused = false
                        query = ""
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.qAccent)
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.s)
        .background {
            LinearGradient(stops: [.init(color: Color.qBase.opacity(0), location: 0),
                                   .init(color: Color.qBase, location: 0.5)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : Motion.quick, value: query.isEmpty)
    }

    // MARK: Search

    @ViewBuilder
    private var searchSections: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let projectMatches = app.projects.filter { $0.name.localizedCaseInsensitiveContains(q) }
        if !projectMatches.isEmpty && !showArchived {
            Section {
                ProjectStrip(projects: projectMatches, sheets: sheets, showsNew: false)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.qBase)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            } header: {
                ListLabel(text: "Projects", count: projectMatches.count)
            }
            .listSectionSeparator(.hidden)
        }
        let titleMatches = app.chats.filter { $0.archived == showArchived && $0.title.localizedCaseInsensitiveContains(q) }
        if !titleMatches.isEmpty {
            Section {
                ForEach(titleMatches) { c in
                    ChatListRow(chat: c, sheets: sheets, history: true)
                }
            } header: {
                ListLabel(text: "Chats", count: titleMatches.count)
            }
            .listSectionSeparator(.hidden)
        }
        Section {
            if hits.isEmpty {
                HStack(spacing: Space.s) {
                    if searching { ProgressView().controlSize(.small) }
                    Text(searching ? "Searching…" : (q.count < 2 ? "Type at least two characters" : "Nothing in any message matches “\(q)”"))
                        .font(.subheadline)
                        .foregroundStyle(Color.qInk2)
                }
                .padding(.horizontal, Space.xs)
                .plainListRow(vertical: 8)
                .selectionDisabled()
            }
            ForEach(hits) { hit in
                Button { app.openChat(hit.chatId, highlight: hit.messageId) } label: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text(app.chat(hit.chatId)?.title ?? "Chat")
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.qInk)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(Fmt.stamp(hit.createdAt))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Color.qInk2)
                        }
                        Text(highlighted(hit.snippet, q))
                            .font(.subheadline)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(3)
                    }
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(HistoryPressStyle())
                .plainListRow(vertical: 0)
                .selectionDisabled()
            }
        } header: {
            ListLabel(text: "In messages", count: hits.isEmpty ? nil : hits.count)
        }
        .listSectionSeparator(.hidden)
    }

    /// Sits at the optical centre of the space, and drifts in when the list empties.
    private var emptyState: some View {
        EmptyState(title: showArchived ? "Nothing archived" : "No chats yet",
                   message: showArchived ? "Swipe a chat to archive it. It stays searchable." : "Everything you write stays on this iPhone until you export it.",
                   showMark: false) {
            EmptyView()
        }
        .entrance(emptyShown, role: .lead)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: .center, vertical: .opticalCenter))
        .onAppear { emptyShown = true }
        .onDisappear { emptyShown = false }
        .allowsHitTesting(false)
    }

    // MARK: Actions

    private func finishBulk() {
        guard isEditing else { return }
        selection = []
        withAnimation { editMode = .inactive }
    }

    private func runSearch() async {
        let q = query
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else {
            hits = []
            searching = false
            return
        }
        searching = true
        try? await Task.sleep(for: .milliseconds(150))   // debounce; cancelled when the query changes
        guard !Task.isCancelled else { return }
        await app.store.flush()
        let found = await Search.run(q, in: app.store.messagesDir)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.quick) { hits = found }
        searching = false
    }

    private func highlighted(_ snippet: String, _ q: String) -> AttributedString {
        var a = AttributedString(snippet)
        if let r = a.range(of: q, options: .caseInsensitive) {
            a[r][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qInk
            a[r][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Color.qAccentSoft
        }
        return a
    }
}

// MARK: - Projects

/// Projects in a strip that runs sideways under the masthead: each a card with its tile, its name,
/// and how many chats it holds, ending in a small card that makes a new one. Each card opens its
/// project; holding one offers a new chat in it, editing, instructions and deleting.
private struct ProjectStrip: View {
    let projects: [Project]
    let sheets: ListSheets
    var showsNew = true
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(projects) { p in
                    Button {
                        app.path.append(.project(p.id))
                    } label: {
                        ProjectCard(project: p)
                            .contentShape(.rect(cornerRadius: Radius.l, style: .continuous))
                    }
                    .buttonStyle(PressableStyle(scale: 0.97))
                    .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.l, style: .continuous))
                    .contextMenu {
                        Button { app.startNewChat(projectId: p.id) } label: { Label("New chat", systemImage: "square.and.pencil") }
                        Button { sheets.editor = ProjectEditorRequest(project: p) } label: { Label("Edit project", systemImage: "pencil") }
                        Button { sheets.instructionsFor = p } label: {
                            Label(p.hasInstructions ? "Edit instructions" : "Add instructions", systemImage: "text.quote")
                        }
                        Divider()
                        Button(role: .danger) { sheets.deletingProject = p } label: {
                            Label("Delete project…", systemImage: "trash")
                        }
                    }
                    .accessibilityHint("Hold for new chat, edit and delete")
                }
                if showsNew {
                    Button {
                        Haptics.tap()
                        sheets.editor = ProjectEditorRequest(openAfterCreate: true)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.qInk2)
                            .frame(width: 56)
                            .frame(maxHeight: .infinity)
                            .background(Color.qInk.opacity(0.05), in: .rect(cornerRadius: Radius.l, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                                    .strokeBorder(Color.qInk2.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            }
                            .contentShape(.rect(cornerRadius: Radius.l, style: .continuous))
                    }
                    .buttonStyle(PressableStyle(scale: 0.95))
                    .accessibilityLabel("New project")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.xs)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

// MARK: - Row

/// One chat in a list: its title in the serif and the time, a line of what was said last, and
/// under it, in one quiet line, only the details that set it apart (a project where chats from
/// several are mixed, a persona, a model other than the one a new chat would get, incognito) with
/// the cost at the end. A dot before the time means a reply arrived that you haven't opened yet.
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
                    .displayFont { .system(.body, design: $0).weight(.semibold) }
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
        if !chat.memoryEnabled { tags.append(ChatTag(id: "incognito", symbol: "eye.slash", label: "Incognito")) }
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

/// Compose: tap for a new chat; hold for an incognito chat, one in a project, or one started from a
/// persona. Given a project (a chat in one, or the project's own screen), the new chat starts there
/// too, with a way out of it in the menu.
struct NewChatButton: View {
    var projectId: String? = nil
    /// The menu's own: a glass capsule that says what it does, rather than a bar button's symbol.
    var capsule = false
    @Environment(AppModel.self) private var app

    var body: some View {
        let project = app.project(projectId)
        Menu {
            if let project {
                Button { app.startNewChat(projectId: project.id) } label: {
                    Label("New chat in \(project.name)", systemImage: "square.and.pencil")
                }
                Button { app.startNewChat(incognito: true, projectId: project.id) } label: {
                    Label("Incognito chat", systemImage: "eye.slash")
                }
                Button { app.startNewChat() } label: {
                    Label("New chat outside project", systemImage: "tray")
                }
            } else {
                Button { app.startNewChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
                Button { app.startNewChat(incognito: true) } label: { Label("Incognito chat", systemImage: "eye.slash") }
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
            if capsule {
                Label("New chat", systemImage: "square.and.pencil")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.qOnAccent)
                    .padding(.horizontal, Space.xl)
                    .frame(height: 52)
                    .glassEffect(.regular.tint(Color.qAccent).interactive(), in: .capsule)
                    .contentShape(.capsule)
            } else {
                // The pencil reaches past the square, so the symbol is placed by its ink, not its frame.
                OpticalSymbol("square.and.pencil")
            }
        } primaryAction: {
            Haptics.tap()
            app.startNewChat(projectId: project?.id)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(project.map { "New chat in \($0.name)" } ?? "New chat")
        .accessibilityHint("Hold for incognito, a persona or a project")
    }
}
