import SwiftUI

/// Search, opened from a place's magnifier (a tap, or a pull down past the top): a screen of its
/// own over everything, its field growing out of the magnifier with the keyboard already up.
/// Before you type it shows your latest chats; as you type, everything that matches, wherever it
/// is: projects by name, chats by title (archived ones too), then words inside messages, each of
/// those opening its chat at the match. Its ✕, where the magnifier stood, puts you back.
struct SearchScreen: View {
    /// Where the magnifier it opened from is, in the window, for the field to grow out of it.
    let magnifier: CGPoint?
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @State private var shown = false
    /// The field has stretched out of the magnifier's circle to its full length.
    @State private var grown = false
    @FocusState private var focused: Bool

    private static let recentCount = 8

    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var recents: [Chat] { Array(app.chats.filter { !$0.archived }.prefix(Self.recentCount)) }
    private var projectMatches: [Project] { app.projects.filter { $0.name.localizedCaseInsensitiveContains(q) } }
    private var titleMatches: [Chat] { app.chats.filter { $0.title.localizedCaseInsensitiveContains(q) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if q.isEmpty { resting } else { results }
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxxl)
            // The page settles a touch after the field starts to grow, so it reads as arriving,
            // not blinking on.
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaBar(edge: .top, spacing: 0) { bar }
        // The place fades away under it, leaving the magnifier's circle to become the field.
        .background {
            Color.qBase
                .opacity(shown ? 1 : 0)
                .ignoresSafeArea()
        }
        .task(id: query) { await run() }
        .onAppear {
            query = app.searchSeed
            app.searchSeed = ""
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.arrival) { shown = true }
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.42, bounce: 0.1)) { grown = true }
            focused = true
            // And once more when the screen has settled in: a field asked to take the keyboard in
            // the very moment it appears doesn't always get it.
            Task {
                try? await Task.sleep(for: .milliseconds(180))
                if app.searchOpen && !focused { focused = true }
            }
        }
        // Modal while it's open; fading out, VoiceOver can already reach the place beneath.
        .accessibilityAddTraits(app.searchOpen ? .isModal : [])
        .accessibilityAction(.escape) { close() }
    }

    // MARK: Bar

    /// The field in glass, and a way out beside it, on the line of the place's own gear and
    /// magnifier. The field starts as the magnifier's circle, where the magnifier is, and stretches
    /// left to its full length; the ✕ comes in where the magnifier stood.
    private var bar: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            let full = CGRect(x: Space.l, y: 0, width: max(Self.circle, geo.size.width - Space.l * 2 - Self.circle - Space.s),
                              height: Self.circle)
            // Level with the magnifier, which a bar of buttons may sit a point or two off this line.
            let lift = magnifier.map { min(16, max(-16, $0.y - frame.midY)) } ?? 0
            let start = magnifier.map {
                CGRect(x: $0.x - frame.minX - Self.circle / 2, y: 0, width: Self.circle, height: Self.circle)
            } ?? full
            let r = grown ? full : start
            ZStack(alignment: .topLeading) {
                field(grown: grown)
                    .frame(width: r.width, height: Self.circle)
                    .offset(x: r.minX, y: lift)
                Button {
                    Haptics.selection()
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.qInk)
                        .frame(width: Self.circle, height: Self.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .opacity(grown ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2).delay(grown ? 0.16 : 0), value: grown)
                .offset(x: geo.size.width - Space.l - Self.circle, y: lift)
                .accessibilityLabel("Close search")
            }
        }
        .frame(height: Self.circle)
        .padding(.bottom, Space.m)
        .animation(reduceMotion ? nil : Motion.quick, value: query.isEmpty)
        .background {
            LinearGradient(stops: [.init(color: Color.qBase.opacity(shown ? 1 : 0), location: 0),
                                   .init(color: Color.qBase.opacity(shown ? 1 : 0), location: 0.55),
                                   .init(color: Color.qBase.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.bottom, -Space.m)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// The round buttons' size, the magnifier's and the ✕'s, and the field's height.
    private static let circle: CGFloat = 44

    /// The field: the magnifier at its leading end, set where it sits centred in the circle the
    /// field starts as, then the words, which come in as it stretches.
    private func field(grown: Bool) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(grown ? Color.qInk2 : Color.qInk)
                .frame(width: 20)
                .accessibilityHidden(true)
            TextField("Search chats and messages", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .foregroundStyle(Color.qInk)
                .tint(Color.qAccent)
                .opacity(grown ? 1 : 0)
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.qInk2)
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .transition(.pop)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, (Self.circle - 20) / 2)
        .padding(.trailing, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.circle)
        .clipShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { focused = true }
    }

    // MARK: Before typing

    @ViewBuilder
    private var resting: some View {
        if recents.isEmpty {
            Text("Nothing to search yet. Your chats will be found here by their titles and by anything said in them.")
                .font(.subheadline)
                .foregroundStyle(Color.qInk2)
                .padding(.horizontal, Space.m)
                .padding(.top, Space.xl)
        } else {
            heading("Recent")
            ForEach(recents) { chat in chatRow(chat) }
        }
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        let projects = projectMatches
        let titles = titleMatches
        if !projects.isEmpty {
            heading("Projects")
            ForEach(projects) { p in projectRow(p) }
        }
        if !titles.isEmpty {
            heading("Chats")
            ForEach(titles) { chat in chatRow(chat) }
        }
        if !hits.isEmpty {
            heading("In messages")
            ForEach(hits) { hit in hitRow(hit) }
        }
        if projects.isEmpty && titles.isEmpty && hits.isEmpty {
            HStack(spacing: Space.s) {
                if searching { ProgressView().controlSize(.small) }
                Text(searching ? "Searching…" : (q.count < 2 ? "Keep typing to search inside messages" : "Nothing matches “\(q)”"))
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.xl)
        } else if searching {
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                Text("Looking inside messages…")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.l)
        }
        // Whatever was found, the words themselves can start a chat.
        Button {
            Haptics.tap()
            let text = q
            close()
            app.startNewChat(asking: text)
        } label: {
            HStack(spacing: Space.l) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.qAccent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                Text("Ask about “\(q)” in a new chat")
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
        .padding(.top, Space.xl)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.qInk2)
            .padding(.horizontal, Space.m)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.xs)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Rows

    private func chatRow(_ chat: Chat) -> some View {
        let project = app.project(of: chat)
        return Button {
            Haptics.selection()
            open(chat.id)
        } label: {
            HStack(spacing: Space.l) {
                Group {
                    if let project {
                        Image(systemName: project.symbolName)
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(project.tintColor)
                    } else {
                        MarkView(.bubble, size: 20, line: 1.4)
                            .foregroundStyle(Color.qInk2)
                    }
                }
                .frame(width: 26)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(marked(chat.title))
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    Text(chat.archived ? "Archived · \(HistoryRow.ago(chat.updatedAt))" : HistoryRow.ago(chat.updatedAt))
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
    }

    private func projectRow(_ p: Project) -> some View {
        let count = app.chats(inProject: p.id).count
        return Button {
            Haptics.selection()
            close()
            app.push(.project(p.id))
        } label: {
            HStack(spacing: Space.l) {
                Image(systemName: p.symbolName)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(p.tintColor)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(marked(p.name))
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    Text(count == 1 ? "1 chat" : "\(count) chats")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        Button {
            Haptics.selection()
            open(hit.chatId, highlight: hit.messageId)
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(app.chat(hit.chatId)?.title ?? "Chat")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Fmt.stamp(hit.createdAt))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                }
                Text(marked(hit.snippet, quiet: true))
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
    }

    /// The text with the words searched for picked out in it. In a snippet, where the rest is
    /// quiet, the match also takes the ink.
    private func marked(_ text: String, quiet: Bool = false) -> AttributedString {
        var a = AttributedString(text)
        guard !q.isEmpty, let r = a.range(of: q, options: .caseInsensitive) else { return a }
        if quiet { a[r][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qInk }
        a[r][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Color.qAccentSoft
        return a
    }

    // MARK: Actions

    private func open(_ id: String, highlight: String? = nil) {
        // A hit can outlive its chat for a moment (deleted elsewhere while the list stood).
        guard app.chat(id) != nil else { return }
        focused = false
        app.openChat(id, highlight: highlight)
    }

    /// Back to the place it came from, unless it's on the way somewhere else.
    private func close() {
        focused = false
        app.closeSearch()
    }

    private func run() async {
        let text = q
        guard text.count >= 2 else {
            hits = []
            searching = false
            return
        }
        searching = true
        // Wait for a pause in the typing; cancelled when the words change.
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        await app.store.flush()
        let found = await Search.run(text, in: app.store.messagesDir)
        guard !Task.isCancelled else { return }
        // Only what still has a chat to open.
        let live = found.filter { app.chat($0.chatId) != nil }
        withAnimation(reduceMotion ? nil : Motion.quick) { hits = live }
        searching = false
    }
}
