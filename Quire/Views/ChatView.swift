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
    @Environment(\.colorScheme) private var colorScheme
    /// The chat layer, which a swipe back moves (see `ChatStage`).
    @Environment(ChatStage.self) private var stage
    @Environment(ChromeState.self) private var chrome

    /// The thread's side of things: where it stands, what its rows read, the pill.
    @State private var thread: ThreadContext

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
    /// Where VoiceOver goes once the context window closes: the ring it came from.
    @AccessibilityFocusState private var ringFocused: Bool

    init(session: ChatSession) {
        self.session = session
        _thread = State(initialValue: ThreadContext(session: session))
    }

    private var density: CGFloat { app.settings.ui.density == "compact" ? Space.xl : Space.xxxl }
    private var readingSize: DynamicTypeSize { ReadingSize(scale: app.settings.ui.fontScale).apply(to: typeSize) }

    var body: some View {
        ZStack {
            Color.qBase
                .ignoresSafeArea()

            if !session.path.isEmpty {
                // Lives outside `.safeAreaInset` so the keyboard and message box moving never
                // resize or shift the collection view's host frame.
                threadView
                    .ignoresSafeArea(.all, edges: .vertical)
                    .transition(.opacity)
            }

            // Everything that lives inside the safe room between the bar and the message box /
            // keyboard: the empty-chat greeting, the Latest pill, Quire's windows, the box itself.
            ZStack {
                // The room itself, sized to it whatever else is here: where it starts is where
                // the thread's first message rests (see `threadView`).
                Color.clear
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGFloat.self) { room in
                        room.frame(in: .named(ChatPanels.space)).minY
                    } action: { y in
                        thread.setRoomTop(y)
                    }

                if session.path.isEmpty {
                    // Outside any scroll view, so it centres in the space between the bar and the
                    // message box rather than in the whole screen.
                    EmptyChatView(session: session, openSettings: { showSettings = true })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                        // A swipe down or a tap over the chat (not the message box) puts the
                        // keyboard away. The thread puts the same recognizers on its own UIKit view.
                        .gesture(KeyboardSwipe { putGridAway() })
                        .gesture(KeyboardTap { putGridAway() })
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                if !session.path.isEmpty {
                    ZStack { jumpPill }
                        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.quick, value: thread.showsPill)
                }
            }
            // While the strip of photos is up over the box, a tap anywhere else puts it away.
            .overlay {
                if chrome.photoRow {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { chrome.photoRow = false }
                        .accessibilityHidden(true)
                }
            }
            // Outside the keyboard's tap and swipe, so working a window never puts the keyboard away.
            .overlay {
                PanelLayer(panels: panels) { panel in
                    panelContent(panel)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { ArrivingBox { composer } }
        }
        .animation(reduceMotion ? nil : Motion.standard, value: session.path.isEmpty)
        // Sources and links open in Safari inside Quire.
        .opensLinksInApp()
        .background {
            BarTapCatcher(active: panels.open != nil,
                          spared: { [panels] in panels.origins[.context].map { [$0] } ?? [] },
                          onTap: panels.closeFromBar)
        }
        // A swipe from anywhere on the chat, left to right, takes it back to the place under it,
        // the chat following the finger and the island unfolding with it.
        .background {
            StackSwipes(pull: .init(direction: 1,
                                    allowed: { [app, panels, chrome, chatId = session.chat.id] in
                                        app.chatInFront == chatId && panels.open == nil && !chrome.photoRow
                                            && !app.settingsOpen && !app.searchOpen
                                    },
                                    changed: { [stage, chrome] x in
                                        // Raised over the keyboard or the grid, the box goes with
                                        // the chat; the grid goes as the keyboard does.
                                        let raised = chrome.boxFocused
                                        if chrome.photoGrid { chrome.photoGrid = false }
                                        stage.drag(x, boxRaised: raised)
                                    },
                                    ended: { [stage, app] x, v in stage.release(x, velocity: v, app: app) },
                                    began: { [stage] in stage.grab() }))
        }
        // A window left open doesn't wait for you to come back to the chat, nor stays open as the
        // chat moves away under a finger. (Whether the box is raised is the chat in front's to say:
        // this also goes under Camera or a picture opened full screen, and comes back.)
        .onAppear {
            thread.putAway = { [chrome] in if chrome.photoGrid { chrome.photoGrid = false } }
            #if DEBUG
            if TestRig.active { TestRig.panels = panels }
            #endif
        }
        .onDisappear {
            panels.close()
            chrome.photoRow = false
        }
        .onChange(of: app.chatInFront) { _, front in
            if front != session.chat.id { panels.close() }
        }
        // The context window, closing, hands VoiceOver back to its ring, as the box's windows do
        // to their buttons.
        .onChange(of: panels.open) { old, open in
            guard open == nil, old == .context, UIAccessibility.isVoiceOverRunning else { return }
            Task {
                // A beat, so VoiceOver has let go of the window before focus moves.
                try? await Task.sleep(for: .milliseconds(120))
                guard panels.open == nil else { return }
                ringFocused = true
            }
        }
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
        // A search hit picked while the chat is open (one there as it opens, the thread takes).
        .onChange(of: session.highlightId) { _, hit in
            if let hit { thread.controller?.showHit(hit) }
        }
    }

    // MARK: Thread

    /// One UIKit collection view whose rows are the SwiftUI messages (`ChatThread`). It runs full
    /// height under the bar, the message box and the keyboard, with no GeometryReader around it
    /// that shrinks as the keyboard rises. Its insets come from two independent measurements: how
    /// far the bar reaches over it at the top, and the message box's own height combined inside
    /// UIKit with the live keyboard frame and home indicator.
    ///
    /// How far the bar reaches is where the room below it starts (measured on the room's own
    /// clear backdrop) less where the thread starts (measured here, inside the thread's reach
    /// under the bar), both in the chat's own space, so the chat sliding in or away changes
    /// neither, and neither moves with the keyboard or the box. Taken from the thread's own frame,
    /// the inset holds however far up the thread really reaches. (1.9.1 took the top of the
    /// screen from a separate probe instead, and on a phone the first message could sit under the
    /// bar at the top of a chat.)
    private var threadView: some View {
        ChatThread(thread: thread,
                   path: session.path,
                   actions: actions,
                   style: ThreadStyle(ui: app.settings.ui, typeSize: readingSize),
                   colorScheme: colorScheme,
                   density: density,
                   reduceMotion: reduceMotion)
            .background(Color.qBase)
            .onGeometryChange(for: CGFloat.self) { whole in
                whole.frame(in: .named(ChatPanels.space)).minY
            } action: { y in
                thread.setThreadTop(y)
            }
    }

    // MARK: Pieces

    private var composer: some View {
        ComposerView(session: session,
                     openModels: { showModels = true },
                     openSettings: { showSettings = true },
                     // The thread holds its end as the keyboard comes up, if it's following.
                     onFocus: {},
                     panels: panels,
                     // Typing, the island's circle steps down out of the box's way.
                     onFocusChange: { [chrome, app, id = session.chat.id] focused in
                         if app.chatInFront == id, chrome.boxFocused != focused { chrome.boxFocused = focused }
                     },
                     // The box's height, for New chat to stretch to as it becomes this box.
                     onBoxHeight: { [chrome, app, id = session.chat.id] height in
                         if app.chatInFront == id, chrome.boxHeight != height { chrome.boxHeight = height }
                     })
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { new in
                thread.setComposerHeight(new)
            }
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

    @ViewBuilder
    private var jumpPill: some View {
        if thread.showsPill {
            Button {
                thread.controller?.jumpToEnd(animated: !reduceMotion)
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

    /// No title, no settings button: the bar stays quiet, and the way back is the island's circle
    /// at the foot. A new chat offers incognito in the corner, as the ghost; once the first message
    /// is sent, that corner becomes the new-chat button. Each is a toolbar item of its own, so each
    /// gets the bar's own button and sits centred in it.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if session.path.isEmpty && !session.persisted {
            ToolbarItem(placement: .topBarTrailing) {
                IncognitoToggle(session: session)
            }
        } else {
            // Under way off the record: said, quietly, where a title would go.
            if session.chat.isIncognito {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: Space.xs + 2) {
                        MarkView(.ghost, size: 17, filled: true)
                            .foregroundStyle(Color.qAccent)
                        Text("Incognito")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.qInk2)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Incognito chat. It isn't saved, and goes once you leave it")
                }
            }
            // How full the context is, in a circle of its own beside the new-chat button.
            if app.settings.ui.showContext && !session.path.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ContextRingButton(session: session) { panels.toggle(.context) }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panels.origins[.context] = $0 }
                        .accessibilityFocused($ringFocused)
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
            AttachPanel(session: session, panels: panels, openSettings: { showSettings = true })
        case .levels:
            ThinkingMenu(session: session, panels: panels, openSettings: { showSettings = true })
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
                       panels: panels)
        }
    }

    // MARK: Behaviour

    /// The photo grid stands in the keyboard's place, and a tap or a swipe down on the chat puts
    /// it away the same way.
    private func putGridAway() {
        if chrome.photoGrid { chrome.photoGrid = false }
    }

    /// Once the select sheet has closed, so the message box can take the keyboard. The quote opens
    /// the box, so it's set in the box's own animation.
    private func takeQuote() {
        guard let q = pendingQuote else { return }
        pendingQuote = nil
        withAnimation(ComposerView.focusAnimation(reduceMotion: reduceMotion)) { session.quote = q }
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
}

// MARK: - Top bar

/// Before anything is said: make this chat incognito (never saved or named, nothing read from or
/// written to memory, gone once you leave it), or not. On, the ghost flies out of the button into
/// the middle of the chat and an X spins into its place, to turn it off again; off, the ghost
/// flies home (see `IncognitoFlight`).
private struct IncognitoToggle: View {
    let session: ChatSession
    @Environment(IncognitoFlight.self) private var flight: IncognitoFlight?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = session.chat.isIncognito
        let away = flight?.away ?? false
        // Out of sight whenever the ghost in the air stands in for it, from the frame it sets off
        // to the frame it's back. With Reduce Motion nothing flies, and it and the X cross-fade.
        let ghostShown = reduceMotion ? !on : !(on || away)
        Button {
            Haptics.selection()
            if !reduceMotion {
                if on { flight?.goOut() } else { flight?.goIn() }
            }
            withAnimation(Motion.standard) { session.setIncognito(!on) }
        } label: {
            ZStack {
                MarkView(.ghost, size: 23)
                    .foregroundStyle(Color.qInk)
                    .opacity(ghostShown ? 1 : 0)
                    // Handed to the ghost in the air and back in a single frame, the two drawn
                    // alike, so the change itself is never seen.
                    .transaction { $0.animation = reduceMotion ? .easeOut(duration: 0.15) : nil }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { flight?.corner = $0 }
                // The X spins in and out on a spring, and fades on a plain ease, since a fade that
                // bounced would flicker the X back after it had gone.
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.qInk)
                    .rotationEffect(.degrees(on || reduceMotion ? 0 : -120))
                    .scaleEffect(on || reduceMotion ? 1 : 0.3)
                    .animation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.45), value: on)
                    .opacity(on ? 1 : 0)
                    .animation(.easeOut(duration: reduceMotion ? 0.15 : (on ? 0.2 : 0.16)), value: on)
            }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if !compact, session.chat.isIncognito {
                // Off the record, the ghost stands where the mark would.
                MiddleGhost()
                    .padding(.bottom, Space.l)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityHidden(true)
            } else if !compact {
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
        guard !session.chat.isIncognito else { return "Incognito chat" }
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
        session.chat.isIncognito ? "Not saved, named or remembered.\nGone once you leave it." : nil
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

/// The ghost in the middle of an empty incognito chat, flown in from the corner (see
/// `IncognitoFlight`): hidden while one is in the air, which lands with its own little bounce and
/// hands over to this one in the same frame, drawn alike. It tells the flight where it stands
/// under a name of its own, so one still fading out as another arrives can't take the newcomer's
/// place away as it goes.
private struct MiddleGhost: View {
    @Environment(IncognitoFlight.self) private var flight: IncognitoFlight?
    @State private var name = UUID()

    var body: some View {
        MarkView(.ghost, size: 48, filled: true)
            .foregroundStyle(Color.qInk)
            .opacity(flight?.away == true ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { flight?.laidOut($0, by: name) }
            .onDisappear { flight?.gone(name) }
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
