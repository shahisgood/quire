import SwiftUI

/// Requests a message row makes of its screen (sheets and navigation live at screen level).
struct MessageActions {
    var edit: (Message) -> Void
    var info: (Message) -> Void
    var regenerateWith: (Message) -> Void
    var branch: (Message) -> Void
    var selectText: (Message) -> Void
    var delete: (Message) -> Void
    var shareThread: () -> Void
    var exportPDF: () -> Void
    var openChatSettings: () -> Void
    var fixKey: () -> Void
    var viewImage: (Attachment) -> Void
    /// A text file to read, and a reply's sources: shown by the screen, since a row can't present.
    var viewText: (Attachment) -> Void
    var showSources: ([Source]) -> Void
}

struct ChatView: View {
    let session: ChatSession
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The home screen (☰ in the bar) rather than a chat pushed over a project's page (Back).
    @Environment(\.atHome) private var atHome
    @Environment(MenuDrawer.self) private var menu

    @State private var position = ScrollPosition(edge: .bottom)
    /// Following the bottom: new text moves the view only while this is on.
    @State private var pinned = true
    @State private var nearBottom = true
    @State private var tailVisible = true
    @State private var userScrolling = false
    @State private var tracker = ScrollTracker()
    /// The first message of the thread's tail, laid out in full. Fixed once the chat opens, so the
    /// tail never slides under you as messages arrive; everything before it is built as you
    /// scroll up to it.
    @State private var windowStartId: String? = nil
    @State private var flashId: String? = nil

    @State private var showSettings = false
    @State private var showModels = false
    @State private var editing: Message? = nil
    @State private var infoFor: Message? = nil
    @State private var regenFor: Message? = nil
    @State private var selecting: Message? = nil
    @State private var deleting: Message? = nil
    @State private var viewingImage: Attachment? = nil
    @State private var readingText: Attachment? = nil
    @State private var sourceList: SourceList? = nil
    @State private var share: SharedFile? = nil
    @State private var shareText: SharedText? = nil
    @State private var exportingPDF = false
    /// A passage chosen to quote, handed to the message box once its sheet has gone.
    @State private var pendingQuote: String? = nil
    /// Quire's own windows over the chat: attach, the model, the context.
    @State private var panels = ChatPanels()

    /// Roughly how much text the thread's tail holds. The tail is laid out in full (not lazily), so
    /// a long chat opens at its real bottom and a reply streaming into it never moves what you're
    /// reading. Everything older is there too, all of it, but built only as you scroll up to it, so
    /// opening a long chat costs what opening a short one does.
    private static let tailChars = 20_000

    private var windowStart: Int {
        if let id = windowStartId, let i = session.path.firstIndex(of: id) { return i }
        return budgetStart(before: session.path.count)
    }

    private var tail: ArraySlice<String> { session.path[windowStart...] }
    private var history: ArraySlice<String> { session.path[..<windowStart] }
    private var density: CGFloat { app.settings.ui.density == "compact" ? Space.xl : Space.xxxl }

    var body: some View {
        Group {
            if session.path.isEmpty {
                // Outside any scroll view, so it centres in the space between the bar and the
                // message box rather than in the whole screen.
                EmptyChatView(session: session, openSettings: { showSettings = true })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.qBase)
                    .transition(.opacity)
            } else {
                thread
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.standard, value: session.path.isEmpty)
        // A swipe down or a tap over the chat (not the message box) puts the keyboard away.
        .gesture(KeyboardSwipe())
        .gesture(KeyboardTap())
        // Sources and links open in Safari inside Quire.
        .opensLinksInApp()
        // Outside the keyboard's tap and swipe, so working a window never puts the keyboard away.
        .overlay {
            PanelLayer(panels: panels) { panel in
                panelContent(panel)
            }
        }
        .background {
            BarTapCatcher(active: panels.open != nil,
                          spared: { [panels] in panels.origins[.context].map { [$0] } ?? [] },
                          onTap: panels.closeFromBar)
        }
        // A window left open doesn't wait for you to come back to the chat, nor stays open as the
        // menu comes in over it.
        .onDisappear { panels.close() }
        .onChange(of: menu.moving || app.menuOpen) { _, aside in
            if aside { panels.close() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        // The box and its windows measure themselves against the chat, not the screen.
        .coordinateSpace(.named(ChatPanels.space))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showSettings) { ChatSettingsSheet(session: session) }
        .sheet(isPresented: $showModels) {
            ModelPickerView(title: "Model for this chat", selected: session.chat.modelId) { id in session.setModel(id) }
        }
        .sheet(item: $editing) { m in EditMessageSheet(session: session, message: m) }
        .sheet(item: $infoFor) { m in MessageInfoSheet(session: session, message: m) }
        .sheet(item: $regenFor) { m in
            ModelPickerView(title: "Regenerate with", selected: m.modelId ?? session.chat.modelId) { id in session.regenerate(m.id, modelId: id) }
        }
        .sheet(item: $selecting, onDismiss: takeQuote) { m in
            SelectTextSheet(text: m.content, onQuote: { pendingQuote = $0 })
        }
        .sheet(item: $share) { f in ShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
        .sheet(item: $shareText) { t in ShareSheet(items: [t.text]).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $exportingPDF) { PDFExportSheet(chatId: session.chat.id) }
        .sheet(item: $readingText) { a in TextAttachmentSheet(attachment: a) }
        .sheet(item: $sourceList) { list in SourcesSheet(sources: list.sources) }
        .fullScreenCover(item: $viewingImage) { a in
            ImageGallery(images: galleryImages, startId: a.id)
        }
        // The message is handed to the dialog's buttons, so closing the dialog (which clears
        // `deleting`) can't leave Delete with nothing to delete.
        .confirmationDialog("Delete this message?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { m in
            Button("Delete", role: .danger) {
                withAnimation(Motion.standard) { session.delete(m.id) }
                deleting = nil
            }
        } message: { _ in
            Text("Everything after it goes too, in every version of the conversation from here (other replies you regenerated, edits). This can't be undone.")
        }
        .onAppear(perform: fixWindow)
        .onChange(of: session.path.first) { fixWindow() }
    }

    // MARK: Thread

    private var thread: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: density) {
                if !history.isEmpty {
                    // The older part of a long chat, each message built as it scrolls near.
                    LazyVStack(alignment: .leading, spacing: density) {
                        ForEach(Array(history), id: \.self) { id in row(id) }
                    }
                }
                ForEach(Array(tail), id: \.self) { id in row(id) }
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.l)
            .padding(.bottom, Space.l)
            .environment(\.dynamicTypeSize, ReadingSize(scale: app.settings.ui.fontScale).apply(to: typeSize))
            .animation(reduceMotion ? nil : Motion.standard, value: session.path)

            Color.clear
                .frame(height: 1)
                .onScrollVisibilityChange(threshold: 0.01) { tailVisible = $0 }
                .accessibilityHidden(true)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // While following, growth keeps the bottom in place, so new text rises into view. Once you
        // have hold of the thread, growth happens below you and the text you're reading stays put.
        .defaultScrollAnchor(pinned ? .bottom : .top, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.qBase)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentSize.height - geo.visibleRect.maxY <= 32
        } action: { _, near in
            nearBottom = near
        }
        // Which way your finger last moved the thread, kept out of view state (no redraw per frame).
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y
        } action: { old, new in
            if userScrolling, abs(new - old) > 0.5 { tracker.movedDown = new > old }
        }
        .onScrollPhaseChange { old, new in
            userScrolling = Self.isUserPhase(new)
            // Dragging the thread stops following outright: a reply still streaming never pulls the
            // page out from under you. A touch that doesn't drag changes nothing.
            if new == .interacting { pinned = false }
            // Following picks up again only if you scrolled down to the very end and let go there.
            if Self.isUserPhase(old), new == .idle, !pinned, nearBottom, tracker.movedDown {
                pinned = true
            }
        }
        // Watched by a view of its own, so the thread itself isn't redrawn for every word.
        .background { StreamFollower(session: session, follow: followIfPinned) }
        .onChange(of: session.path.count) { old, new in
            if new > old {
                pinned = true
                withAnimation(reduceMotion ? nil : Motion.standard) { position.scrollTo(edge: .bottom) }
            }
        }
        .onAppear(perform: jumpToHighlight)
        .overlay(alignment: .bottom) {
            ZStack { jumpPill }
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: showsJumpPill)
        }
    }

    /// One message. Skipped on a redraw of the thread unless it changed itself (see
    /// `MessageView`'s equality), so scrolling and streaming don't redraw every message.
    @ViewBuilder
    private func row(_ id: String) -> some View {
        if let m = session.messages[id] {
            MessageView(session: session, message: m, highlighted: flashId == id, actions: actions)
                .equatable()
                .id(id)
                .transition(reduceMotion ? AnyTransition.opacity
                            : m.role == .user ? AnyTransition.sent
                            : AnyTransition.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
        }
    }

    // MARK: Pieces

    private var composer: some View {
        ComposerView(session: session,
                     openModels: { showModels = true },
                     openSettings: { showSettings = true },
                     onFocus: {
                         if pinned && !session.path.isEmpty {
                             Task {
                                 try? await Task.sleep(for: .milliseconds(300))
                                 withAnimation(Motion.quick) { position.scrollTo(edge: .bottom) }
                             }
                         }
                     },
                     panels: panels)
    }

    /// Every image in the conversation, yours and the model's, in order, for the gallery to swipe
    /// through.
    private var galleryImages: [Attachment] {
        session.thread.flatMap { ($0.attachments ?? []).filter { $0.kind == .image } }
    }

    private var actions: MessageActions {
        MessageActions(
            edit: { editing = $0 },
            info: { infoFor = $0 },
            regenerateWith: { regenFor = $0 },
            branch: { m in
                if let id = session.branch(from: m.id) {
                    Haptics.success()
                    app.openChat(id)
                    app.toasts.show("Branched into a new chat", symbol: "arrow.triangle.branch")
                }
            },
            selectText: { selecting = $0 },
            delete: { deleting = $0 },
            shareThread: shareMarkdown,
            exportPDF: { exportingPDF = true },
            openChatSettings: { showSettings = true },
            fixKey: { app.push(.section(.connection)) },
            viewImage: { viewingImage = $0 },
            viewText: { readingText = $0 },
            showSources: { sourceList = SourceList(sources: $0) }
        )
    }

    /// Never while the end of the thread is in view, whatever the follow state says.
    private var showsJumpPill: Bool { !pinned && !nearBottom && !tailVisible && !session.path.isEmpty }

    private func followIfPinned() {
        guard pinned, !userScrolling else { return }
        position.scrollTo(edge: .bottom)
    }

    private static func isUserPhase(_ phase: ScrollPhase) -> Bool {
        phase == .tracking || phase == .interacting || phase == .decelerating
    }

    @ViewBuilder
    private var jumpPill: some View {
        if showsJumpPill {
            Button {
                pinned = true
                withAnimation(reduceMotion ? nil : Motion.standard) { position.scrollTo(edge: .bottom) }
                Haptics.tap()
            } label: {
                HStack(spacing: Space.s) {
                    if session.generating { LiveDot(size: 6) } else { Image(systemName: "arrow.down") }
                    Text(session.generating ? "Writing" : "Latest")
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
            }
            .buttonStyle(.glass)
            .padding(.bottom, Space.m)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            .accessibilityLabel(session.generating ? "Jump to the reply being written" : "Jump to latest")
        }
    }

    /// No title, no settings button: the bar stays quiet. A new chat offers incognito in the corner;
    /// once the first message is sent, that corner becomes the new-chat button. Each is a toolbar
    /// item of its own, so each gets the bar's own button and sits centred in it.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if atHome {
            ToolbarItem(placement: .topBarLeading) { MenuButton() }
        }
        if session.path.isEmpty && !session.persisted {
            ToolbarItem(placement: .topBarTrailing) {
                IncognitoToggle(session: session)
            }
        } else {
            // Under way off the record: said, quietly, where a title would go.
            if session.chat.isIncognito {
                ToolbarItem(placement: .principal) {
                    Label("Incognito", systemImage: "eye.slash")
                        .labelStyle(.titleAndIcon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.qInk2)
                        .accessibilityLabel("Incognito chat. It isn't saved, and goes once you leave it")
                }
            }
            // How full the context is, in a circle of its own beside the new-chat button.
            if app.settings.ui.showContext && !session.path.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ContextRingButton(session: session) { panels.toggle(.context) }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panels.origins[.context] = $0 }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                NewChatButton(projectId: session.chat.folderId)
            }
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: ChatPanel) -> some View {
        switch panel {
        case .context:
            ContextPanel(session: session,
                         openSettings: {
                             panels.close()
                             showSettings = true
                         },
                         startFresh: {
                             panels.close()
                             app.startNewChat(persona: session.persona, projectId: session.chat.folderId)
                         })
        case .attach:
            AttachPanel(session: session, panels: panels)
        case .model:
            ModelPanel(session: session,
                       openModels: {
                           panels.close()
                           showModels = true
                       },
                       openSettings: {
                           panels.close()
                           showSettings = true
                       },
                       close: panels.close)
        }
    }

    // MARK: Behaviour

    /// Where a tail of about `tailChars` of text ending at `end` begins: at least four messages,
    /// at most thirty.
    private func budgetStart(before end: Int) -> Int {
        let path = session.path
        var i = min(end, path.count)
        var chars = 0
        var n = 0
        while i > 0 {
            chars += session.messages[path[i - 1]]?.content.utf8.count ?? 0
            n += 1
            i -= 1
            if (n >= 4 && chars > Self.tailChars) || n >= 30 { break }
        }
        return i
    }

    private func fixWindow() {
        guard windowStartId == nil || !session.path.contains(windowStartId ?? "") else { return }
        let start = budgetStart(before: session.path.count)
        windowStartId = start < session.path.count ? session.path[start] : nil
    }

    /// Once the select sheet has closed, so the message box can take the keyboard.
    private func takeQuote() {
        guard let q = pendingQuote else { return }
        pendingQuote = nil
        session.quote = q
    }

    private func shareMarkdown() {
        guard !session.path.isEmpty else {
            app.toasts.show("Nothing to share yet")
            return
        }
        // An incognito chat is handed over as text, never as a file that would stay on the phone.
        if session.chat.isIncognito {
            shareText = SharedText(text: app.markdown(for: session))
            return
        }
        do {
            share = SharedFile(url: try app.exportMarkdown(session))
        } catch {
            app.toasts.show("Couldn't make the file to share", symbol: "exclamationmark.triangle")
        }
    }

    private func jumpToHighlight() {
        guard let h = session.highlightId else { return }
        session.highlightId = nil
        // A match in a version of the conversation that isn't the one showing (you edited the
        // message since, or took another reply): that version is brought up first.
        session.reveal(h)
        guard let idx = session.path.firstIndex(of: h) else { return }
        // Into the tail, which is laid out in full, so the scroll lands exactly on it.
        if idx < windowStart { windowStartId = session.path[max(0, idx - 2)] }
        pinned = false
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(reduceMotion ? nil : Motion.standard) { position.scrollTo(id: h, anchor: .center) }
            withAnimation(Motion.quick) { flashId = h }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(Motion.standard) { flashId = nil }
        }
    }
}

/// Follows a reply as it's written. Its own view, so only it (not the thread) reads the words as
/// they come.
private struct StreamFollower: View {
    let session: ChatSession
    let follow: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: session.streamContent) { follow() }
            .onChange(of: session.streamReasoning) { follow() }
            .accessibilityHidden(true)
    }
}

/// Scroll bookkeeping that changes every frame and mustn't redraw the view when it does.
private final class ScrollTracker {
    var movedDown = false
}

// MARK: - Top bar

/// Before anything is said: make this chat incognito (never saved or named, nothing read from or
/// written to memory, gone once you leave it), or not. The eye fills in with the accent while it's on.
private struct IncognitoToggle: View {
    let session: ChatSession

    var body: some View {
        let on = session.chat.isIncognito
        Button {
            Haptics.selection()
            withAnimation(Motion.standard) { session.setIncognito(!on) }
        } label: {
            Image(systemName: on ? "eye.slash.fill" : "eye.slash")
                .foregroundStyle(on ? Color.qAccent : Color.qInk)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel("Incognito")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(on ? "Back to a chat that's saved" : "A chat that isn't saved, named or remembered, and goes once you leave it")
    }
}

// MARK: - Empty chat

/// A new chat says only what you need before you start: a greeting, and what's different about
/// this chat (incognito, a project, a persona) if anything.
/// The model lives in the message box. It sits in the middle of the space between the bar and the
/// message box, and gives up its extras when that space is short (the keyboard is up on a small
/// phone, say).
private struct EmptyChatView: View {
    let session: ChatSession
    let openSettings: () -> Void
    @Environment(AppModel.self) private var app
    @State private var shown = false
    /// What the mark says for a moment after it's been written out again.
    @State private var egg: String? = nil
    @State private var eggTask: Task<Void, Never>? = nil
    /// Now and then, the mark's trick ends with a little heart drawn above it.
    @State private var heart = false
    @ScaledMetric(relativeTo: .title) private var greetingSize: CGFloat = 25
    @ScaledMetric(relativeTo: .title2) private var compactGreetingSize: CGFloat = 21
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if app.apiKey == nil {
            EmptyState(title: "Quire needs an OpenRouter key",
                       message: "It's stored in this iPhone's Keychain and sent only with your requests to OpenRouter.") {
                Button { app.push(.section(.connection)) } label: { Label("Add key", systemImage: "key") }
                    .buttonStyle(.glassProminent)
            }
        } else {
            ViewThatFits(in: .vertical) {
                content(compact: false)
                content(compact: true)
            }
            .padding(.horizontal, Space.xxl)
            .animation(Motion.standard, value: session.chat.isIncognito)
            .onAppear { shown = true }
        }
    }

    private func content(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if !compact {
                QuireMark(width: 40, breathing: true, playful: true, onWritten: showEgg)
                    // Drawn well clear above the mark, outside the layout, so nothing moves for it
                    // and nothing covers it.
                    .overlay(alignment: .top) {
                        if heart {
                            AsciiHeart { heart = false }
                                .offset(y: -(AsciiHeart.size.height + 26))
                        }
                    }
                    .padding(.bottom, Space.xxl)
                    // It writes itself out, so its arrival is only a fade.
                    .entrance(shown, role: .decoration, pace: .everyday)
            }

            Text(greeting)
                .displayFont { .system(size: compact ? compactGreetingSize : greetingSize, weight: .semibold, design: $0) }
                .tracking(-0.4)
                .foregroundStyle(Color.qInk)
                .multilineTextAlignment(.center)
                // One clean line, every greeting. Only at the accessibility sizes, where no line
                // could fit, does it wrap rather than shrink out of reach.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .allowsTightening(true)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.8)
                .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
                .entrance(shown, role: .lead, pace: .everyday)

            if let note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .multilineTextAlignment(.center)
                    .padding(.top, Space.m)
                    .transition(.opacity)
                    .entrance(shown, delay: 0.04, pace: .everyday)
            }

            if !compact, session.project != nil || session.persona != nil {
                contextChips
                    .padding(.top, Space.xl)
                    .entrance(shown, delay: 0.07, pace: .everyday)
            }

        }
        .frame(maxWidth: 360)
    }

    private var greeting: String {
        if let egg { return egg }
        guard !session.chat.isIncognito else { return "Off the record." }
        // Shared by every new chat until the app comes back from the background or the hour turns.
        let hour = Calendar.current.component(.hour, from: Date())
        return Greeting.line(seed: "\(app.greetingSeed)-\(hour)", returning: app.chats.contains { $0.id != session.chat.id })
    }

    /// The mark has just written itself out: the greeting says something about it, then goes back.
    private func showEgg() {
        // One time in four, a heart as well.
        let withHeart = !heart && Double.random(in: 0..<1) < 0.25
        egg = Greeting.egg(withHeart: withHeart)
        if withHeart { heart = true }
        eggTask?.cancel()
        eggTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(withHeart ? 5.5 : 4))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.standard) { egg = nil }
        }
    }

    private var note: String? {
        session.chat.isIncognito ? "Not saved, named or remembered. Gone once you leave." : nil
    }

    /// The project and persona this chat starts with. Either opens chat settings, where both change.
    private var contextChips: some View {
        HStack(spacing: Space.s) {
            if let p = session.project {
                chip {
                    HStack(spacing: Space.s) {
                        ProjectTile(project: p, size: 20)
                        Text(p.name)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.qInk)
                            .lineLimit(1)
                        if p.hasInstructions {
                            Image(systemName: "text.quote")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(p.tintColor)
                        }
                    }
                }
                .accessibilityLabel(p.hasInstructions ? "Project \(p.name), following its instructions" : "Project \(p.name)")
            }
            if let persona = session.persona {
                chip {
                    Text("\(persona.icon ?? "◦")  \(persona.name)")
                        .fontWeight(.medium)
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                }
                .accessibilityLabel("Persona \(persona.name)")
            }
        }
        .font(.footnote)
    }

    private func chip<Content: View>(@ViewBuilder _ label: () -> Content) -> some View {
        Button(action: openSettings) {
            label()
                .padding(.leading, Space.s)
                .padding(.trailing, Space.m)
                .frame(minHeight: 32)
                .background(Color.qRaised, in: .capsule)
                .overlay(Capsule().strokeBorder(Color.qRule, lineWidth: 1))
                .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Opens chat settings")
    }
}

extension AnyTransition {
    /// Your message, sent: it rises out of the message box and grows from its trailing corner,
    /// where the send button is, so it reads as the thing you just let go of. Quick, since you'll
    /// see it every time you send.
    static var sent: AnyTransition {
        .asymmetric(insertion: .opacity
                        .combined(with: .offset(y: 24))
                        .combined(with: .scale(scale: 0.94, anchor: .bottomTrailing))
                        .animation(.smooth(duration: 0.24)),
                    removal: .opacity)
    }
}

// MARK: - Small sheets

/// Range-selectable text for copying part of a message, or quoting it in your reply.
struct SelectTextSheet: View {
    let text: String
    /// Quote in Reply, from the selection's menu: the passage goes to the message box as the
    /// sheet closes.
    var onQuote: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text, onQuote: quoting)
                .background(Color.qBase)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if onQuote != nil {
                        Text("Select a passage, then choose Quote in Reply to ask about it.")
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, Space.xl)
                            .padding(.vertical, Space.m)
                            .background(Color.qBase)
                    }
                }
                .navigationTitle("Select text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            UIPasteboard.general.string = text
                            Haptics.tap()
                            dismiss()
                        } label: { Label("Copy all", systemImage: "square.on.square") }
                    }
                }
        }
    }

    private var quoting: ((String) -> Void)? {
        guard let onQuote else { return nil }
        return { passage in
            Haptics.tap()
            onQuote(passage)
            dismiss()
        }
    }
}

/// Words to hand to the share sheet as they are, with no file made for them.
private struct SharedText: Identifiable {
    let id = UUID()
    let text: String
}

/// A reply's sources, listed in a sheet of their own.
private struct SourceList: Identifiable {
    let id = UUID()
    let sources: [Source]
}
