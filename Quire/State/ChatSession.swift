import Foundation
import Observation
import UIKit

/// One open thread and its stream engine. Messages form a tree (`parentId`), and `path` is the
/// branch currently shown, from the root to `chat.activeLeafId`. Regenerating or editing adds a
/// sibling rather than overwriting, so earlier versions are never lost.
@Observable
final class ChatSession {
    unowned let app: AppModel

    private(set) var chat: Chat
    private(set) var messages: [String: Message] = [:]
    private(set) var path: [String] = []
    private(set) var persisted: Bool
    private(set) var generating = false
    /// A passage of the chat being quoted in the next message, shown above the text you type and
    /// set in front of it as a quote when you send. Kept while the chat is open; leaving the chat
    /// lets it go with the rest of the session.
    var quote: String? = nil
    /// Set when the chat is deleted, so late callbacks (cost reconciliation, a sheet closing) can't resurrect it.
    @ObservationIgnored private(set) var deleted = false
    /// A title request is in flight (so the send-time and reply-time attempts don't race).
    @ObservationIgnored private var titling = false

    // Live view of the streaming reply, published at most 20 times a second so the message list
    // doesn't re-render per token.
    private(set) var streamingId: String? = nil
    private(set) var streamContent = ""
    private(set) var streamReasoning = ""
    private(set) var streamCompletionTokens = 0
    private(set) var streamReasoningTokens = 0
    private(set) var streamEstCost: Double = 0
    private(set) var streamFirstTokenAt: Double? = nil
    /// When a 429/5xx retry is waiting: the time it fires and the reason.
    private(set) var retryAt: Double? = nil
    private(set) var retryReason: String? = nil

    /// A message to scroll to and briefly mark when the chat opens (from search or memory).
    var highlightId: String? = nil
    var draft: String

    @ObservationIgnored private var task: Task<Void, Never>? = nil
    @ObservationIgnored private var draftSaveTask: Task<Void, Never>? = nil
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// The background run ended before the reply did: stopped from its card, or by the system.
    @ObservationIgnored private var stoppedFromCard = false
    /// Reasoning traces opened or closed by hand, so a reply built again (scrolled away and back)
    /// shows its trace as it was left, at the height it was measured at.
    @ObservationIgnored var reasoningOpen: [String: Bool] = [:]
    /// Each message's measured height in the thread, so a chat opened again is laid out from what
    /// it measured rather than from guesses.
    @ObservationIgnored let rowHeights = RowHeights()

    init(app: AppModel, chat: Chat, persisted: Bool) {
        self.app = app
        self.chat = chat
        self.persisted = persisted
        self.draft = chat.draft ?? ""
        guard persisted else { return }
        var loaded: [String: Message] = [:]
        var repaired = false
        for var m in app.store.loadMessages(chat.id) {
            // Anything left mid-stream by a killed app becomes interrupted.
            if m.status == .streaming {
                m.status = m.content.isEmpty ? .error : .interrupted
                m.error = MessageError(code: "interrupted", message: "Interrupted before the reply finished")
                repaired = true
            }
            loaded[m.id] = m
        }
        messages = loaded
        var leaf = chat.activeLeafId
        if let l = leaf, loaded[l] == nil { leaf = nil }
        if leaf == nil { leaf = children(of: nil).last.map { deepest(from: $0.id) } }
        path = computePath(to: leaf)
        if repaired { saveMessages() }
    }

    var thread: [Message] { path.compactMap { messages[$0] } }
    var model: ORModel? { app.model(chat.modelId) }
    var persona: Preset? { app.preset(chat.systemPromptId) }
    var project: Project? { app.project(chat.folderId) }

    // MARK: Tree helpers

    func children(of parentId: String?) -> [Message] {
        messages.values.filter { $0.parentId == parentId }.sorted { $0.createdAt < $1.createdAt }
    }

    // Both walks remember where they've been: messages from an imported file could name each
    // other as parents in a ring, and a walk round a ring never ends.
    private func deepest(from id: String) -> String {
        var cur = id
        var seen: Set<String> = [id]
        while let last = children(of: cur).last, seen.insert(last.id).inserted { cur = last.id }
        return cur
    }

    private func computePath(to leaf: String?) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        var cur: Message? = nil
        if let leaf { cur = messages[leaf] }
        while let m = cur, seen.insert(m.id).inserted {
            out.append(m.id)
            if let p = m.parentId { cur = messages[p] } else { cur = nil }
        }
        return out.reversed()
    }

    /// Brings a message onto the branch shown, if it's on another (a search hit in a version you
    /// edited away, say). Says whether it's now there to scroll to.
    @discardableResult
    func reveal(_ messageId: String) -> Bool {
        if path.contains(messageId) { return true }
        guard messages[messageId] != nil, !generating else { return false }
        let leaf = deepest(from: messageId)
        path = computePath(to: leaf)
        chat.activeLeafId = leaf
        saveChat()
        return path.contains(messageId)
    }

    func siblingInfo(_ id: String) -> (index: Int, count: Int) {
        guard let m = messages[id] else { return (0, 1) }
        var sibs = siblingIndex()[m.parentId ?? ""] ?? []
        if !sibs.contains(id) {
            siblings = nil
            sibs = siblingIndex()[m.parentId ?? ""] ?? [id]
        }
        return (sibs.firstIndex(of: id) ?? 0, sibs.count)
    }

    /// Every message's siblings in order, by parent, worked out once for as long as no message
    /// comes or goes (each reply's foot asks, and asking each time meant sorting the whole chat
    /// once per reply). Messages only ever change their words in place, never their parent or
    /// when they were made, so the number of them is enough to tell when it's out of date.
    @ObservationIgnored private var siblings: (count: Int, byParent: [String: [String]])? = nil

    private func siblingIndex() -> [String: [String]] {
        if let s = siblings, s.count == messages.count { return s.byParent }
        var byParent: [String: [Message]] = [:]
        for m in messages.values { byParent[m.parentId ?? "", default: []].append(m) }
        let ids = byParent.mapValues { $0.sorted { $0.createdAt < $1.createdAt }.map(\.id) }
        siblings = (messages.count, ids)
        return ids
    }

    // MARK: Settings resolution (global → persona → chat)

    /// Global settings with the persona's on top: what this chat inherits.
    var inheritedSettings: GenerationSettings {
        app.settings.globalSettings.merged(with: persona?.settings)
    }

    var effectiveSettings: GenerationSettings {
        inheritedSettings.merged(with: chat.settingsOverride)
    }

    var inheritedSystemPrompt: String {
        if let p = persona { return p.systemPrompt }
        return app.settings.globalSystemPrompt
    }

    var effectiveSystemPrompt: String {
        if let inline = chat.systemPromptInline, !inline.isEmpty { return inline }
        return inheritedSystemPrompt
    }

    /// The project's instructions as the model reads them, after the chat's own system prompt. They
    /// stay out of `effectiveSystemPrompt` so editing a chat's prompt never copies them into it.
    var projectInstructions: String? {
        guard let p = project, p.hasInstructions else { return nil }
        return "Project instructions (\(p.name)). Follow these in this conversation:\n\(p.trimmedInstructions)"
    }

    var contextTokens: Int {
        var n = Tokens.estimate(effectiveSystemPrompt) + Tokens.estimate(projectInstructions ?? "")
        for m in thread { n += tokens(in: m) + 4 }
        return n
    }

    /// Per-message estimates, kept until a message's text changes, so the context meter doesn't
    /// re-count the whole thread on every frame of a reply.
    @ObservationIgnored private var tokenCounts: [String: (length: Int, tokens: Int)] = [:]

    private func tokens(in m: Message) -> Int {
        let length = m.content.utf8.count
        if let c = tokenCounts[m.id], c.length == length { return c.tokens }
        var t = Tokens.estimate(m.content)
        for a in m.attachments ?? [] { t += Tokens.estimate(a) }
        tokenCounts[m.id] = (length, t)
        return t
    }

    /// Context use including whatever is streaming right now, for the meter.
    var liveContextTokens: Int { contextTokens + (streamingId == nil ? 0 : streamCompletionTokens + streamReasoningTokens) }

    /// What the next request would carry, by kind, estimated from the text. The ring in the bar and
    /// the context window read the same figures, so they always agree. A reply being written counts
    /// as it stands on screen, its thinking included while it thinks.
    var contextUse: ContextUse {
        var u = ContextUse()
        u.instructions = Tokens.estimate(effectiveSystemPrompt) + Tokens.estimate(projectInstructions ?? "")
        for m in thread {
            for a in m.attachments ?? [] { u.attachments += Tokens.estimate(a) }
            if m.id == streamingId {
                u.replies += Tokens.estimate(streamContent) + streamReasoningTokens + 4
            } else if m.role == .user {
                u.yours += textTokens(m) + 4
            } else {
                u.replies += textTokens(m) + 4
            }
        }
        u.memory = memoryTokens
        u.draft = Tokens.estimate(draft) + Tokens.estimate(quote ?? "")
        return u
    }

    /// Per-message text estimates, kept until a message's text changes.
    @ObservationIgnored private var textCounts: [String: (length: Int, tokens: Int)] = [:]

    private func textTokens(_ m: Message) -> Int {
        let length = m.content.utf8.count
        if let c = textCounts[m.id], c.length == length { return c.tokens }
        let t = Tokens.estimate(m.content)
        textCounts[m.id] = (length, t)
        return t
    }

    /// The memory the next request would carry: chosen as a request chooses it, by relevance to
    /// what you're writing (or last wrote), and kept until any of that changes.
    @ObservationIgnored private var memoryCount: (key: String, tokens: Int)? = nil

    private var memoryTokens: Int {
        guard chat.memoryEnabled, app.settings.memory.enabled, !app.memory.isEmpty else { return 0 }
        let lastUser = thread.last(where: { $0.role == .user })?.content ?? ""
        let basis = draft.isEmpty ? lastUser : draft
        let key = "\(app.memory.count)·\(app.memory.map(\.updatedAt).max() ?? 0)·\(app.settings.memory.maxInjectedChars)·\(basis.count)·\(basis.prefix(64))"
        if let m = memoryCount, m.key == key { return m.tokens }
        let plan = MemoryLogic.plan(app.memory, userText: basis, budget: app.settings.memory.maxInjectedChars)
        let tokens = Tokens.estimate(MemoryLogic.block(plan.entries))
        memoryCount = (key, tokens)
        return tokens
    }

    /// The provider's own count of the last reply's prompt, when it gave one: the real figure the
    /// estimate sits beside.
    var lastPromptTokens: Int? {
        thread.last(where: { $0.role == .assistant && $0.usage != nil && $0.id != streamingId })?.usage?.promptTokens
    }

    // MARK: Persistence

    func markDeleted() {
        deleted = true
        stop()
    }

    private func saveMessages() {
        guard persisted, !deleted else { return }
        app.store.saveMessages(chat.id, Array(messages.values))
    }

    private func saveChat() {
        guard persisted, !deleted else { return }
        app.upsertChat(chat)
    }

    /// The one place a chat becomes saved. Never an incognito one: it stays in this session alone.
    private func ensurePersisted() {
        guard !persisted, !chat.isIncognito else { return }
        persisted = true
        app.settings.lastChatId = chat.id
    }

    /// Called by the app model when the chat was edited from elsewhere (list, cost reconciliation).
    func chatDidChangeExternally(_ updated: Chat) {
        var c = updated
        c.activeLeafId = chat.activeLeafId
        c.draft = chat.draft
        // Set while a request is built, and only here: an edit from elsewhere doesn't know of it.
        c.cachedMemoryIds = chat.cachedMemoryIds
        chat = c
    }

    func saveDraft(_ text: String) {
        draft = text
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flushDraft()
        }
    }

    func flushDraft() {
        guard !deleted, (chat.draft ?? "") != draft else { return }
        chat.draft = draft
        if persisted { app.upsertChat(chat) }
    }

    // MARK: Chat-level edits

    func setModel(_ id: String) {
        chat.modelId = id
        if !chat.isIncognito { app.touchRecent(id) }
        saveChat()
    }

    func rename(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != chat.title else { return }
        chat.title = t
        chat.titleAuto = false
        saveChat()
    }

    func setSystemPrompt(_ text: String?) {
        let t = text ?? ""
        chat.systemPromptInline = t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : t
        saveChat()
    }

    /// Switching persona also switches to its pinned model, if it has one.
    func setPersona(_ id: String?) {
        chat.systemPromptId = id
        if let p = app.preset(id), let m = p.modelId { chat.modelId = m }
        saveChat()
    }

    /// Moves the chat into a project (or out, with nil). Its instructions apply from the next reply.
    func setProject(_ id: String?) {
        chat.folderId = id
        saveChat()
    }

    func setMemoryEnabled(_ on: Bool) {
        guard !chat.isIncognito else { return }
        chat.memoryEnabled = on
        saveChat()
    }

    /// Before anything is said, and only then: off the record, or back on it. Incognito takes
    /// memory with it; back on, the chat uses memory as Settings says.
    func setIncognito(_ on: Bool) {
        guard !persisted, messages.isEmpty else { return }
        chat.incognito = on ? true : nil
        chat.memoryEnabled = !on
    }

    func setOverrides(_ o: GenerationSettings) {
        chat.settingsOverride = o.isEmpty ? nil : o
        saveChat()
    }

    func resetOverrides() {
        chat.settingsOverride = nil
        chat.systemPromptInline = nil
        saveChat()
    }

    /// What sits next to the model name in the composer: the effort level or the budget, or nothing
    /// when thinking is off or the model can't think.
    var thinkingLabel: String? {
        guard model?.supportsReasoning == true, let r = effectiveSettings.reasoning else { return nil }
        // A model that always thinks is labelled with the level it's sent, Off included.
        if let level = ReasoningStyle.detect(model).alwaysOnLevel(r) { return level.label }
        switch r.mode {
        case .off: return nil
        case .effort:
            let e = r.effort ?? .medium
            return e == ReasoningEffort.none ? nil : e.label
        case .budget: return r.maxTokens.map { "\(Fmt.tokens($0)) budget" } ?? "Budget"
        }
    }

    /// Quick switch from the composer: thinking off (nil), or effort mode at a level. Stored as this
    /// chat's override, keeping any budget and "hide the trace" choice already made.
    func setThinking(_ effort: ReasoningEffort?) {
        var o = chat.settingsOverride ?? GenerationSettings()
        var r = effectiveSettings.reasoning ?? ReasoningSettings()
        if let effort {
            r.mode = .effort
            r.effort = effort
        } else {
            r.mode = .off
        }
        o.reasoning = r
        setOverrides(o)
    }

    // MARK: Actions

    func send(_ text: String, attachments: [Attachment] = []) {
        guard !generating else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }
        let now = nowMs()
        let user = Message(chatId: chat.id, parentId: path.last, role: .user, content: trimmed,
                           attachments: attachments.isEmpty ? nil : attachments, createdAt: now, status: .complete)
        let asst = Message(chatId: chat.id, parentId: user.id, role: .assistant, content: "", modelId: chat.modelId, createdAt: now + 1, status: .streaming)
        // The opening message names the chat (First message and Smart both start here; Smart then
        // asks for a better name). A chat you've renamed keeps your name.
        let opening = path.isEmpty && chat.titleAuto != false
        if opening && titleMode != .off {
            chat.title = Self.openingTitle(user)
        }
        messages[user.id] = user
        messages[asst.id] = asst
        path += [user.id, asst.id]
        chat.updatedAt = now
        chat.activeLeafId = asst.id
        chat.lastPreview = TextUtil.stripMarkdown(Self.question(trimmed), max: 100)
        draft = ""
        chat.draft = ""
        ensurePersisted()
        saveChat()
        saveMessages()
        if !chat.isIncognito { app.touchRecent(chat.modelId) }
        startGeneration(assistantId: asst.id, modelId: chat.modelId)
        // Name it now from the opening message, rather than after the whole reply has arrived.
        if opening && !trimmed.isEmpty {
            Task { [weak self] in await self?.smartTitle() }
        }
    }

    func stop() { task?.cancel() }

    func regenerate(_ assistantId: String, modelId: String? = nil) {
        guard !generating, let old = messages[assistantId] else { return }
        let mid = modelId ?? chat.modelId
        let asst = Message(chatId: chat.id, parentId: old.parentId, role: .assistant, content: "", modelId: mid, status: .streaming)
        messages[asst.id] = asst
        path = computePath(to: asst.id)
        chat.activeLeafId = asst.id
        if modelId != nil {
            chat.modelId = mid
            if !chat.isIncognito { app.touchRecent(mid) }
        }
        saveChat()
        saveMessages()
        startGeneration(assistantId: asst.id, modelId: mid)
    }

    /// Edit a sent message and resend it. The original stays as a sibling branch.
    func editResend(_ userId: String, text: String) {
        guard !generating, let old = messages[userId], old.role == .user else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !(old.attachments ?? []).isEmpty else { return }
        let now = nowMs()
        var user = Message(chatId: chat.id, parentId: old.parentId, role: .user, content: trimmed,
                           attachments: old.attachments, createdAt: now, status: .complete)
        user.editedFrom = old.id
        let asst = Message(chatId: chat.id, parentId: user.id, role: .assistant, content: "", modelId: chat.modelId, createdAt: now + 1, status: .streaming)
        messages[user.id] = user
        messages[asst.id] = asst
        path = computePath(to: asst.id)
        chat.activeLeafId = asst.id
        chat.updatedAt = now
        saveChat()
        saveMessages()
        startGeneration(assistantId: asst.id, modelId: chat.modelId)
    }

    func retry(_ assistantId: String) {
        guard !generating, var m = messages[assistantId] else { return }
        // The failed attempt's cost stays counted: that money was spent.
        m.content = ""
        m.reasoning = nil
        m.attachments = nil
        m.citations = nil
        m.error = nil
        m.usage = nil
        // The failed attempt's id too, or its figures would be fetched and set against this one.
        m.generationId = nil
        m.status = .streaming
        messages[assistantId] = m
        path = computePath(to: assistantId)
        chat.activeLeafId = assistantId
        saveChat()
        saveMessages()
        startGeneration(assistantId: assistantId, modelId: m.modelId ?? chat.modelId)
    }

    func continueReply(_ assistantId: String) {
        guard !generating, let m = messages[assistantId] else { return }
        if path.last != assistantId { path = computePath(to: assistantId) }
        startGeneration(assistantId: assistantId, modelId: m.modelId ?? chat.modelId, continueMode: true)
    }

    func switchBranch(_ messageId: String, by dir: Int) {
        guard let m = messages[messageId] else { return }
        let sibs = children(of: m.parentId)
        guard let i = sibs.firstIndex(where: { $0.id == messageId }), sibs.indices.contains(i + dir) else { return }
        let leaf = deepest(from: sibs[i + dir].id)
        path = computePath(to: leaf)
        chat.activeLeafId = leaf
        saveChat()
        Haptics.selection()
    }

    /// Delete a message and everything under it. If the shown branch was inside, fall back to the
    /// nearest surviving sibling or parent.
    func delete(_ id: String) {
        guard !generating, let m = messages[id], streamingId != id else { return }
        var doomed: Set<String> = []
        var stack = [id]
        while let cur = stack.popLast() {
            guard doomed.insert(cur).inserted else { continue }
            stack += children(of: cur).map(\.id)
        }
        for d in doomed {
            messages[d] = nil
            rowHeights.entries[d] = nil
            reasoningOpen[d] = nil
        }
        siblings = nil
        var leaf = chat.activeLeafId
        if let l = leaf, doomed.contains(l) { leaf = nil }
        if leaf == nil {
            if let parent = m.parentId { leaf = deepest(from: parent) }
            else { leaf = children(of: nil).last.map { deepest(from: $0.id) } }
        }
        path = computePath(to: leaf)
        chat.activeLeafId = leaf
        saveChat()
        saveMessages()
    }

    /// Copy the branch up to this message into a new chat. Returns the new chat's id.
    func branch(from messageId: String) -> String? {
        let ids = computePath(to: messageId)
        guard !ids.isEmpty, persisted else { return nil }
        var idMap: [String: String] = [:]
        for i in ids { idMap[i] = newID() }
        let newChatId = newID()
        let copies: [Message] = ids.compactMap { (i: String) -> Message? in
            guard var m = messages[i] else { return nil }
            m.id = idMap[i] ?? newID()
            m.chatId = newChatId
            m.parentId = m.parentId.flatMap { idMap[$0] }
            m.editedFrom = nil
            if m.status == .streaming { m.status = .interrupted }
            return m
        }
        let now = nowMs()
        var c = chat
        c.id = newChatId
        c.title = "\(chat.title) (branch)"
        c.createdAt = now
        c.updatedAt = now
        c.pinned = false
        c.archived = false
        c.activeLeafId = idMap[messageId]
        c.draft = ""
        c.totalCostUsd = 0
        c.titleAuto = false
        c.lastPreview = copies.last.map { TextUtil.stripMarkdown($0.content, max: 100) }
        app.insertChat(c, messages: copies)
        return newChatId
    }

    // MARK: Stream engine

    private func startGeneration(assistantId: String, modelId: String, continueMode: Bool = false) {
        generating = true
        app.generationChanged()
        task = Task { [weak self] in
            await self?.generate(assistantId: assistantId, modelId: modelId, continueMode: continueMode)
        }
    }

    /// `stableMemory`: the conversation is cached, so the memories sent with it are picked by how
    /// the chat began rather than by the newest message (see below). `partial`: the unfinished
    /// reply being continued. `prefill`: the model can carry on from a request that ends with its
    /// own unfinished reply.
    private func requestMessages(upTo assistantId: String, partial: String?, stableMemory: Bool, prefill: Bool) -> [JSONValue] {
        var history: [Message] = []
        for id in path {
            if id == assistantId { break }
            guard let m = messages[id] else { continue }
            if m.role == .assistant && m.content.isEmpty { continue }
            history.append(m)
        }
        var system: [String] = []
        let sp = effectiveSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sp.isEmpty { system.append(sp) }
        if let pi = projectInstructions { system.append(pi) }
        // Kept only while the conversation is cached; caching turned off lets the set follow each
        // message again, and turned back on starts a fresh one.
        if !stableMemory && chat.cachedMemoryIds != nil { chat.cachedMemoryIds = nil }
        if chat.memoryEnabled && app.settings.memory.enabled {
            // When they don't all fit, the memories that best match a message are sent. Matched to
            // the newest message, the set can change with every reply, and it sits at the very
            // start of the request: a cached conversation would then be saved again in full each
            // time instead of read back. So while it's cached, they're matched to the chat's first
            // message, which never changes.
            // The list changes too: a fact noted after any reply, in this chat or another, would
            // join the set and change the start of the request just the same. So while it's cached,
            // the chat keeps the facts it was first sent with. One you delete or turn off still
            // leaves at once: the set is then chosen again, and the conversation saved again.
            // A fact you pin is always sent, so pinning one chooses the set again too.
            var entries: [MemoryEntry]? = nil
            if stableMemory, let ids = chat.cachedMemoryIds {
                let live = app.memory.filter { !$0.disabled }
                let kept = ids.compactMap { id in live.first { $0.id == id } }
                let pinnedLeftOut = live.contains { $0.pinned && !ids.contains($0.id) }
                if kept.count == ids.count && !pinnedLeftOut { entries = kept }
            }
            if entries == nil {
                let matchTo = stableMemory ? history.first(where: { $0.role == .user }) : history.last(where: { $0.role == .user })
                let chosen = MemoryLogic.plan(app.memory, userText: matchTo?.content ?? "", budget: app.settings.memory.maxInjectedChars).entries
                if stableMemory { chat.cachedMemoryIds = chosen.map(\.id) }
                entries = chosen
            }
            // In the order they were first noted, not by how well each matches this message: the
            // block then reads the same from one reply to the next while the same facts are in it,
            // so the start of the conversation stays the same and can be read from a cache.
            let block = MemoryLogic.block((entries ?? []).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) })
            if !block.isEmpty { system.append(block) }
        }
        var out: [JSONValue] = []
        if !system.isEmpty { out.append(["role": "system", "content": .string(system.joined(separator: "\n\n"))]) }
        for m in history { out.append(Self.param(for: m)) }
        if let partial, !partial.isEmpty {
            out.append(["role": "assistant", "content": .string(partial)])
            // Claude models from Opus 4.6 and Sonnet 4.6 on turn away a request that ends with the
            // model's own words, so a Claude reply is continued by asking for the rest of it.
            if !prefill {
                out.append(["role": "user", "content": "Your reply above was cut off. Write the rest of it from the exact point where it stopped. What you write is joined straight onto the end of it, so pick up mid-sentence, or inside a code block, just as it left off."])
            }
        }
        return out
    }

    /// This chat is the one in front of you (not one still streaming behind another screen).
    private var isOnScreen: Bool {
        guard !app.settingsOpen, !app.menuOpen, !app.searchOpen, UIApplication.shared.applicationState == .active else { return false }
        return app.chatInFront == chat.id
    }

    /// An unfinished reply up to the end of its last whole word: through its last space or line
    /// break, so a word cut in half is written again whole rather than finished from its middle.
    /// A last stretch longer than any word is kept as it is, and so is one with a character from
    /// U+0E00 on (Thai, Chinese, Japanese and the other scripts written without spaces, or an
    /// emoji), where it could be a whole line rather than a word. Vietnamese letters, quotes and
    /// dashes, between U+1E00 and U+2BFF, still count as part of a word.
    static func wholeWords(_ s: String) -> String {
        guard let last = s.lastIndex(where: { $0.isWhitespace }) else { return s }
        let cut = s.index(after: last)
        let tail = s[cut...]
        let unspaced = tail.unicodeScalars.contains { $0.value >= 0x0E00 && !(0x1E00..<0x2C00).contains($0.value) }
        if tail.count > 40 || unspaced { return s }
        return String(s[..<cut])
    }

    /// A model's image, kept as an attachment on its reply.
    static func drawnImage(_ url: String, number: Int) -> Attachment {
        var mime = "image/png"
        if url.hasPrefix("data:"), let semi = url.firstIndex(where: { $0 == ";" || $0 == "," }) {
            mime = String(url[url.index(url.startIndex, offsetBy: 5)..<semi])
        }
        let ext = mime.split(separator: "/").last.map(String.init) ?? "png"
        return Attachment(kind: .image, mime: mime, name: "image-\(number).\(ext)", size: url.utf8.count * 3 / 4, dataUrl: url)
    }

    /// File attachments are sent as `{type: file, file: {filename, file_data}}`, images as `image_url`.
    /// A file of plain text (a long paste, Markdown, code) goes in as text instead, inside a
    /// `<document>` tag with its name, so every model reads it and no file parser is involved.
    /// Only your own messages carry them; a model's images stay in the chat but go back as text.
    static func param(for m: Message) -> JSONValue {
        guard m.role == .user, let atts = m.attachments, !atts.isEmpty else {
            return ["role": .string(m.role.rawValue), "content": .string(m.content)]
        }
        var parts: [JSONValue] = []
        if !m.content.isEmpty { parts.append(["type": "text", "text": .string(m.content)]) }
        for a in atts {
            if a.kind == .image { parts.append(["type": "image_url", "image_url": ["url": .string(a.dataUrl)]]) }
            else if let text = a.inlineText {
                parts.append(["type": "text", "text": .string("<document name=\"\(a.name)\">\n\(text)\n</document>")])
            }
            else { parts.append(["type": "file", "file": ["filename": .string(a.name), "file_data": .string(a.dataUrl)]]) }
        }
        return ["role": .string(m.role.rawValue), "content": .array(parts)]
    }

    /// Two counts that may each be missing: their sum where either is known.
    private static func sum(_ a: Int?, _ b: Int?) -> Int? {
        (a == nil && b == nil) ? nil : (a ?? 0) + (b ?? 0)
    }

    private static func estimatePrompt(_ msgs: [JSONValue]) -> Int {
        var n = 0
        for m in msgs {
            n += 4
            if let s = m["content"]?.stringValue { n += Tokens.estimate(s); continue }
            for p in m["content"]?.arrayValue ?? [] {
                switch p["type"]?.stringValue ?? "" {
                case "text": n += Tokens.estimate(p["text"]?.stringValue ?? "")
                case "image_url": n += 1000
                default: n += 2000
                }
            }
        }
        return n
    }

    private func generate(assistantId: String, modelId: String, continueMode: Bool) async {
        defer {
            generating = false
            task = nil
            app.generationChanged()
        }
        guard let apiKey = app.apiKey, !apiKey.isEmpty else {
            finishWithError(assistantId, MessageError(code: "401", message: "No API key set. Add one in Settings → Connection."))
            return
        }
        guard app.connectivity.online else {
            finishWithError(assistantId, MessageError(code: "offline", message: "You're offline. The message is kept; retry when you're back online."))
            return
        }
        let client = OpenRouterClient(apiKey: apiKey, baseURL: app.settings.proxyBaseUrl)
        let model = app.model(modelId)
        let settings = effectiveSettings
        // Where the reply may come from a Claude model, this one or a fallback, it's continued by
        // asking for the rest rather than from its own unfinished words.
        let prefill = !([modelId] + (settings.fallbackModels ?? [])).contains { RequestBuilder.isClaude($0) }
        let existing = messages[assistantId]
        let original = continueMode ? (existing?.content ?? "") : ""
        // Asked for the rest, a model starts on a whole word, so the reply is sent, and joined
        // onto, up to the end of its last one (see `wholeWords`).
        let base = prefill ? original : Self.wholeWords(original)
        let msgs = requestMessages(upTo: assistantId, partial: continueMode ? base : nil,
                                   stableMemory: RequestBuilder.caches(modelId: modelId, settings: settings),
                                   prefill: prefill)
        // The chat's id keeps its turns on one provider, so what it has cached is used. Not for an
        // incognito chat, whose turns are better left unlinked.
        let body = RequestBuilder.body(modelId: modelId, model: model, settings: settings, messages: msgs,
                                       session: chat.isIncognito ? nil : chat.id)
        let lastUser = thread.last(where: { $0.role == .user && $0.id != assistantId })

        let promptEst = Self.estimatePrompt(msgs)
        let pPrompt = Pricing.parse(model?.pricing.prompt)
        let pComp = Pricing.parse(model?.pricing.completion)
        let pReasonRaw = Pricing.parse(model?.pricing.internalReasoning)
        let pReason = pReasonRaw > 0 ? pReasonRaw : pComp

        let baseReason = continueMode ? (existing?.reasoning ?? "") : ""
        var content = base
        // The reply as it reads so far: until something new arrives, a continued one keeps the
        // words it was sent without.
        var shown: String { content == base ? original : content }
        var reasoning = baseReason
        // This request's own id, whatever an earlier attempt or the first part of a continued
        // reply was given: it's this one whose figures are looked up afterwards.
        var generationId: String? = nil
        var usage: StreamUsage? = nil
        // A continued reply is a second request, billed on top of the first. What the message
        // already carries is added to, never set against.
        let prior = continueMode ? existing?.usage : nil
        // Erasing everything (or replacing it from a backup) while this is under way: its cost
        // then belongs to nothing, and mustn't write the costs file back.
        let epoch = app.dataEpoch
        var finish: String? = nil
        // Images the model draws go on the reply as attachments the moment they arrive.
        let baseImages = continueMode ? (existing?.attachments ?? []) : []
        var drawn: [Attachment] = []
        // Sources from web search, in the order they first came, each once.
        var sources: [Citation] = continueMode ? (existing?.citations ?? []) : []
        func cite(_ list: [Citation]) {
            for c in list where !sources.contains(where: { $0.url == c.url }) { sources.append(c) }
        }
        // Asked for the rest of a reply that ends in a space, the model may start with another; one is enough.
        func add(_ t: String) {
            if content == base, !prefill, base.hasSuffix(" ") {
                content += t.drop(while: { $0 == " " })
            } else {
                content += t
            }
        }
        func attach(_ urls: [String]) {
            for u in urls { drawn.append(Self.drawnImage(u, number: baseImages.count + drawn.count + 1)) }
            let all = baseImages + drawn
            update(assistantId) { $0.attachments = all }
        }

        update(assistantId) {
            $0.status = .streaming
            $0.modelId = modelId
            $0.settingsSnapshot = settings
            $0.requestSnapshot = Self.snapshot(body)
        }
        streamingId = assistantId
        streamContent = shown
        streamReasoning = reasoning
        streamCompletionTokens = 0
        streamReasoningTokens = 0
        streamEstCost = 0
        streamFirstTokenAt = nil
        retryAt = nil
        retryReason = nil

        // Leaving Quire mid-reply: a continued-processing task, when the system gives one, lets the
        // reply carry on in the background, with a card you can stop it from (see
        // `BackgroundReplies`). Without one, a reply still gets the ~30 seconds iOS allows after
        // backgrounding; if those run out, the stream is cancelled and the partial reply kept.
        stoppedFromCard = false
        let run = BackgroundReplies.shared.begin(chat: chat.isIncognito ? nil : chat.title, model: app.modelName(modelId)) { [weak self] in
            self?.stoppedFromCard = true
            self?.task?.cancel()
        }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "quire.reply") { [weak self] in
            if !BackgroundReplies.shared.isRunning(run) { self?.task?.cancel() }
            self?.endBackgroundTask()
        }
        defer {
            endBackgroundTask()
            BackgroundReplies.shared.end(run, success: false)
        }

        var lastPublish = Date.distantPast
        var lastPersist = Date()
        func publish(force: Bool = false) {
            let now = Date()
            if force || now.timeIntervalSince(lastPublish) > 0.05 {
                lastPublish = now
                let ct = Tokens.estimate(String(content.dropFirst(base.count)))
                let rt = Tokens.estimate(String(reasoning.dropFirst(baseReason.count)))
                streamContent = shown
                streamReasoning = reasoning
                streamCompletionTokens = ct
                streamReasoningTokens = rt
                streamEstCost = Double(promptEst) * pPrompt + Double(ct) * pComp + Double(rt) * pReason
                BackgroundReplies.shared.progress(run, written: content.utf8.count + reasoning.utf8.count,
                                                  words: ct * 3 / 4, thinking: ct == 0)
            }
            if now.timeIntervalSince(lastPersist) > 1.5 {
                lastPersist = now
                let c = shown
                let r = reasoning
                let g = generationId
                update(assistantId) {
                    $0.content = c
                    $0.reasoning = r.isEmpty ? nil : r
                    $0.generationId = g
                }
                saveMessages()
            }
        }

        var attempt = 0
        var finalError: ErrorInfo? = nil
        var aborted = false
        retryLoop: while true {
            do {
                if settings.stream ?? true {
                    try await client.stream(body: body) { ev in
                        if generationId == nil, let id = ev.id { generationId = id }
                        if let t = ev.content { add(t) }
                        if let r = ev.reasoning { reasoning += r }
                        if let f = ev.finishReason { finish = f }
                        if let u = ev.usage { usage = u }
                        if let imgs = ev.images, !imgs.isEmpty { attach(imgs) }
                        if let c = ev.citations { cite(c) }
                        if ev.content != nil || ev.reasoning != nil || ev.images != nil {
                            if streamFirstTokenAt == nil {
                                streamFirstTokenAt = nowMs()
                                // A soft tick as the reply starts, if you're looking at it.
                                if isOnScreen { Haptics.soft() }
                            }
                            publish()
                        }
                    }
                } else {
                    let r = try await client.complete(body: body)
                    if !r.id.isEmpty { generationId = r.id }
                    add(r.content)
                    reasoning += r.reasoning
                    finish = r.finishReason
                    usage = r.usage
                    if !r.images.isEmpty { attach(r.images) }
                    cite(r.citations)
                    streamFirstTokenAt = nowMs()
                }
                break retryLoop
            } catch {
                let info = ErrorInfo(error)
                if info.aborted { aborted = true; break retryLoop }
                let retriable = [429, 408, 502, 503, 504].contains(info.status) && content == base && attempt < 3
                guard retriable else { finalError = info; break retryLoop }
                attempt += 1
                // A fresh attempt: nothing of the failed one's (its id, any thinking it had begun).
                generationId = nil
                reasoning = baseReason
                usage = nil
                // As long as the server asks, within reason: a minute at most, so a wild header
                // can't hold the chat "writing" for an hour.
                let wait = min(60, max((info.retryAfterMs ?? 0) / 1000, 1.5 * pow(2, Double(attempt - 1))))
                retryAt = nowMs() + wait * 1000
                retryReason = info.message
                do { try await Task.sleep(for: .seconds(wait)) } catch { aborted = true; break retryLoop }
                retryAt = nil
                retryReason = nil
            }
        }
        publish(force: true)
        // A Claude reply that ended without an error but with nothing new to read. A safety check
        // turning the request down can end this way (Claude Opus 5.5 declines some requests).
        let blank = finalError == nil && !aborted && RequestBuilder.isClaude(modelId)
            && content == base && drawn.isEmpty && finish != "length"
        BackgroundReplies.shared.end(run, success: finalError == nil && !aborted && !blank)

        // Final accounting: usage from the stream when present, otherwise an estimate. The
        // authoritative /generation figure replaces it a few seconds later.
        let completionTokens = usage?.completionTokens ?? Tokens.estimate(String(content.dropFirst(base.count)))
        let newReasoning = String(reasoning.dropFirst(baseReason.count))
        let reasoningTokens: Int? = usage?.reasoningTokens ?? (newReasoning.isEmpty ? nil : Tokens.estimate(newReasoning))
        let promptTokens = usage?.promptTokens ?? promptEst
        let est = Double(promptTokens) * pPrompt + Double(completionTokens) * pComp + Double(reasoningTokens ?? 0) * pReason
        // A request that ended before anything at all came back (no figures, not even an id: a
        // refusal, no credit, no connection) wasn't billed, so no estimate is counted for it.
        let unbilled = (finalError != nil || aborted) && usage == nil && generationId == nil
        // What OpenRouter charged, where it said; otherwise the estimate.
        let cost: Double = unbilled ? 0 : (usage?.cost ?? est)
        let priorReasoning = prior?.reasoningTokens
        let finalUsage = Usage(promptTokens: (unbilled ? 0 : promptTokens) + (prior?.promptTokens ?? 0),
                               completionTokens: completionTokens + (prior?.completionTokens ?? 0),
                               reasoningTokens: (reasoningTokens == nil && priorReasoning == nil) ? nil : (reasoningTokens ?? 0) + (priorReasoning ?? 0),
                               costUsd: cost + (prior?.costUsd ?? 0), authoritative: false, estimated: usage?.cost == nil,
                               webSearchCostUsd: usage?.webSearchCost ?? prior?.webSearchCostUsd,
                               cachedTokens: Self.sum(usage?.cachedTokens, prior?.cachedTokens))

        let status: MessageStatus
        var err: MessageError? = nil
        if let fe = finalError {
            status = content.isEmpty && drawn.isEmpty ? .error : .interrupted
            err = MessageError(code: fe.code, message: fe.message)
        } else if aborted {
            status = content.isEmpty && reasoning.isEmpty ? .error : .interrupted
            let bg = UIApplication.shared.applicationState == .background
            err = MessageError(code: "interrupted", message: stoppedFromCard ? "Stopped while Quire was in the background"
                                                    : bg ? "Interrupted when the app was in the background too long" : "Stopped")
        } else if blank {
            // Shown as a failed reply, with Retry and another model on offer. A continued reply
            // keeps what it had, with Continue still on offer.
            status = continueMode && !original.isEmpty ? .interrupted : .error
            err = MessageError(code: "empty", message: "No reply came back. The model may have declined the request; try again, or regenerate with another model.")
        } else {
            status = .complete
            if finish == "length" { err = MessageError(code: "length", message: "Reply hit the max output token limit") }
        }
        let finalContent = shown
        let finalReasoning = reasoning
        let finalGenerationId = generationId
        let finalSources = sources
        update(assistantId) {
            $0.citations = finalSources.isEmpty ? nil : finalSources
            $0.content = finalContent
            $0.reasoning = finalReasoning.isEmpty ? nil : finalReasoning
            $0.generationId = finalGenerationId
            $0.usage = finalUsage
            $0.status = status
            $0.error = err
        }
        streamingId = nil
        streamContent = ""
        streamReasoning = ""
        retryAt = nil
        retryReason = nil

        let now = nowMs()
        chat.updatedAt = now
        let preview = finalContent.isEmpty ? (drawn.isEmpty ? (err?.message ?? "") : (drawn.count == 1 ? "Image" : "\(drawn.count) images")) : finalContent
        chat.lastPreview = TextUtil.stripMarkdown(preview, max: 100)
        chat.tokenEstimate = contextTokens
        saveChat()
        saveMessages()
        if app.dataEpoch == epoch {
            app.applyCostDelta(chatId: chat.id, delta: cost, countMessage: !unbilled)
            // Messages not yet in a backup. An incognito chat's never will be, and aren't counted.
            if !chat.isIncognito { app.settings.messagesSinceExport = (app.settings.messagesSinceExport ?? 0) + 2 }
        }
        if status == .complete && !deleted { app.replyFinished(chatId: chat.id, title: chat.title, preview: chat.lastPreview ?? "") }

        if status == .complete {
            if !deleted && isOnScreen { Haptics.soft() }
            if !deleted && UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: "Reply finished")
            }
        } else if finalError != nil || blank, !deleted, isOnScreen {
            Haptics.warning()
        }

        let webSearchCost = usage?.webSearchCost ?? prior?.webSearchCostUsd
        let cachedTokens = Self.sum(usage?.cachedTokens, prior?.cachedTokens)
        if let gid = finalGenerationId, status != .error {
            // Through the app, not this session: the figure takes a few seconds to come, and by
            // then you may be in another chat and this session let go. It's applied all the same.
            let chatId = chat.id
            Task { [weak app] in
                guard let g = await client.generationWithRetry(id: gid) else { return }
                let p = g.nativeTokensPrompt > 0 ? g.nativeTokensPrompt : (g.tokensPrompt > 0 ? g.tokensPrompt : promptTokens)
                let c = g.nativeTokensCompletion > 0 ? g.nativeTokensCompletion : (g.tokensCompletion > 0 ? g.tokensCompletion : completionTokens)
                let r: Int? = g.nativeTokensReasoning > 0 ? g.nativeTokensReasoning : reasoningTokens
                // This request's true figures, on top of the earlier part's when it was a continuation.
                let authoritative = Usage(
                    promptTokens: p + (prior?.promptTokens ?? 0),
                    completionTokens: c + (prior?.completionTokens ?? 0),
                    reasoningTokens: (r == nil && priorReasoning == nil) ? nil : (r ?? 0) + (priorReasoning ?? 0),
                    costUsd: g.totalCost + (prior?.costUsd ?? 0), authoritative: true, estimated: false, webSearchCostUsd: webSearchCost,
                    cachedTokens: cachedTokens)
                app?.reconcile(chatId: chatId, messageId: assistantId, usage: authoritative, epoch: epoch)
            }
        }
        if status == .complete, let lastUser {
            // Belt and braces: a chat that reached its first reply still unnamed takes its opening line.
            if titleMode != .off, chat.titleAuto != false, chat.title == "New chat", let opening = openingExchange {
                chat.title = Self.openingTitle(opening.user)
                saveChat()
            }
            if chat.titleAuto != false && !continueMode {
                Task { [weak self] in await self?.smartTitle() }
            }
            if chat.memoryEnabled, let final = messages[assistantId] {
                app.extractor.schedule(app: app, chatId: chat.id, user: lastUser, assistant: final)
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// A reply that couldn't even start. One that already has words (you asked to continue it
    /// while offline, say) stays an interrupted reply, with Continue still on offer: marked as an
    /// error, its only way on would be Retry, which starts it again from nothing.
    private func finishWithError(_ id: String, _ e: MessageError) {
        update(id) {
            $0.status = $0.content.isEmpty ? .error : .interrupted
            $0.error = e
        }
        saveMessages()
        Haptics.warning()
    }

    private func update(_ id: String, _ mutate: (inout Message) -> Void) {
        guard var m = messages[id] else { return }
        mutate(&m)
        messages[id] = m
    }

    func applyAuthoritative(_ id: String, _ usage: Usage) {
        guard !deleted, let m = messages[id] else { return }
        let prev = m.usage?.costUsd ?? 0
        update(id) { $0.usage = usage }
        saveMessages()
        app.applyCostDelta(chatId: chat.id, delta: (usage.costUsd ?? 0) - prev)
    }

    /// An incognito chat is never named, by the titles model or from its opening line.
    private var titleMode: ChatTitleMode { chat.isIncognito ? .off : (app.settings.chatTitles ?? .smart) }

    /// What a chat is called before (or instead of) a smart title: its opening message, or the name
    /// of what was attached when there were no words.
    private static func openingTitle(_ user: Message) -> String {
        let text = question(user.content.trimmingCharacters(in: .whitespacesAndNewlines))
        return TextUtil.stripMarkdown(text.isEmpty ? (user.attachments?.first?.name ?? "New chat") : text, max: 48)
    }

    /// What you asked, without the passage you quoted in front of it (when you asked anything).
    private static func question(_ text: String) -> String {
        let body = LeadingQuote.split(text).body
        return body.isEmpty ? text : body
    }

    /// The exchange a chat is named from: its opening message and the reply to it, on the branch
    /// you're on.
    private var openingExchange: (user: Message, reply: String)? {
        guard let first = path.first, let user = messages[first], user.role == .user else { return nil }
        let reply = path.count > 1 ? (messages[path[1]]?.content ?? "") : ""
        return (user, reply)
    }

    /// Whether the chat still has a name it was given automatically, and the titles model hasn't
    /// had its say yet (so a smart title may replace it). A chat you renamed, or one already named
    /// by the model, is never asked about again.
    private var hasPlaceholderTitle: Bool {
        guard chat.titleAuto != false, chat.titled != true else { return false }
        if chat.title == "New chat" { return true }
        guard let opening = openingExchange else { return false }
        return chat.title == Self.openingTitle(opening.user)
    }

    /// Called when a chat is opened: one that never got its smart title (the app was in the background,
    /// the network dropped, the first reply failed) gets one more try, once per launch at most, so
    /// a chat that can't be named doesn't spend a call every time you look at it.
    func ensureSmartTitle() {
        guard titleMode == .smart, !generating, hasPlaceholderTitle, !app.titleRetried.contains(chat.id),
              let opening = openingExchange, !opening.reply.isEmpty else { return }
        app.titleRetried.insert(chat.id)
        Task { [weak self] in await self?.smartTitle() }
    }

    /// A short title for the chat, written by the titles model (then this chat's own model, which has
    /// just been shown to work, if that one fails). It's always written from the chat's opening
    /// exchange, whichever reply has just finished, so a first reply that failed or was stopped
    /// doesn't leave the chat unnamed. Reasoning is kept to the minimum the model allows, so the
    /// answer isn't spent on thinking. Never touches a chat you've renamed; if every attempt fails,
    /// the opening line stays, and it tries again next time.
    private func smartTitle() async {
        guard !chat.isIncognito, titleMode == .smart, !titling, hasPlaceholderTitle, let opening = openingExchange else { return }
        titling = true
        defer { titling = false }
        let userText = opening.user.content.isEmpty
            ? "(Sent \(opening.user.attachments?.count ?? 1) attachment(s): \(opening.user.attachments?.map(\.name).joined(separator: ", ") ?? ""))"
            : opening.user.content
        var exchange = "User: \(userText.prefix(2000))"
        if !opening.reply.isEmpty { exchange += "\n\nAssistant: \(opening.reply.prefix(1500))" }
        var candidates = [app.settings.memory.extractionModelId]
        if chat.modelId != candidates[0] { candidates.append(chat.modelId) }
        for modelId in candidates {
            let model = app.model(modelId)
            var body: [String: JSONValue] = [
                "model": .string(modelId),
                "messages": [
                    ["role": "system", "content": "Reply with only a title for this conversation: two to six words, in sentence case."],
                    ["role": "user", "content": .string(exchange)],
                ],
                "max_tokens": 40,
            ]
            // Claude models from Opus 4.7 on take no temperature: one the catalogue doesn't list it
            // for is sent none, as a reply would be.
            if !RequestBuilder.isClaude(modelId) || RequestBuilder.supports(model, "temperature") { body["temperature"] = 0.3 }
            if let quiet = RequestBuilder.quietReasoning(for: model) {
                body["reasoning"] = quiet
                // Room for whatever thinking the model insists on, before the title itself.
                body["max_tokens"] = 1200
            }
            // Routed as your chats are: the same providers refused, data collection denied if you
            // deny it. The opening of a conversation is still the conversation.
            if let routing = RequestBuilder.provider(app.settings.globalSettings.provider) { body["provider"] = routing }
            for attempt in 0..<2 {
                guard !deleted else { return }
                do {
                    let epoch = app.dataEpoch
                    let r = try await app.client.complete(body: body)
                    // Naming a chat costs a little; it's counted with the day, outside any chat.
                    if app.dataEpoch == epoch { app.applyCostDelta(chatId: "", delta: r.usage?.cost ?? 0) }
                    guard let title = Self.cleanTitle(r.content) else { break }
                    // The chat may have been renamed (or deleted) while we waited.
                    guard !deleted, hasPlaceholderTitle else { return }
                    // Named now, even if the model's answer is the opening line itself.
                    chat.title = title
                    chat.titled = true
                    saveChat()
                    return
                } catch {
                    // One more go after a moment for a hiccup; the next model otherwise.
                    if attempt == 0 { try? await Task.sleep(for: .seconds(1.5)) }
                }
            }
        }
    }

    /// The model's answer, reduced to a title: the first real line, without a "Title:" label,
    /// quotes, markdown or any thinking it left in.
    private static func cleanTitle(_ raw: String) -> String? {
        var text = raw
        while let open = text.range(of: "<think>"), let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var title = line
        for prefix in ["title:", "**title:**", "title -"] where title.lowercased().hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’.*#`_?!:…").union(.whitespaces))
        guard !title.isEmpty, title.count <= 80 else { return nil }
        return String(title.prefix(60))
    }

    private static func snapshot(_ body: [String: JSONValue]) -> String {
        var b = body
        if let msgs = body["messages"]?.arrayValue {
            b["messages"] = .array(msgs.map { (m: JSONValue) -> JSONValue in
                if m["content"]?.stringValue != nil { return m }
                let parts = m["content"]?.arrayValue ?? []
                let text = parts.map { (p: JSONValue) -> String in
                    p["type"]?.stringValue == "text" ? (p["text"]?.stringValue ?? "") : "[\(p["type"]?.stringValue ?? "part")]"
                }.joined(separator: "\n")
                return ["role": m["role"] ?? "user", "content": .string(text)]
            })
        }
        return JSONValue.object(b).text(pretty: true)
    }
}

/// A thrown error, reduced to what the UI shows and what the retry logic needs.
struct ErrorInfo {
    var status = 0
    var code = "unknown"
    var message = ""
    var retryAfterMs: Double? = nil
    var aborted = false

    init(_ error: Error) {
        if error is CancellationError {
            aborted = true; code = "aborted"; message = "Stopped"
            return
        }
        if let e = error as? ORError {
            status = e.status
            code = e.status != 0 ? String(e.status) : e.code
            var msg = e.message
            if e.status == 403, let reasons = e.metadata?["reasons"]?.arrayValue?.compactMap(\.stringValue), !reasons.isEmpty {
                msg += " (\(reasons.joined(separator: ", ")))"
            }
            if e.status == 403, let flagged = e.metadata?["flagged_input"]?.stringValue { msg += "\nFlagged input: \(flagged)" }
            if let provider = e.metadata?["provider_name"]?.stringValue { msg += " [\(provider)]" }
            message = msg
            retryAfterMs = e.retryAfterMs
            return
        }
        if let u = error as? URLError {
            if u.code == .cancelled {
                aborted = true; code = "aborted"; message = "Stopped"
                return
            }
            code = "network"
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                message = "You're offline. The message is kept; retry when you're back online."
            case .timedOut:
                message = "The request timed out."
            default:
                message = "Network error: \(u.localizedDescription)"
            }
            return
        }
        message = error.localizedDescription
    }
}

/// A chat's context by kind, in estimated tokens. See `ChatSession.contextUse`.
nonisolated struct ContextUse: Equatable, Sendable {
    nonisolated enum Kind: CaseIterable, Sendable {
        case instructions, memory, yours, replies, attachments, draft

        var name: String {
            switch self {
            case .instructions: "Instructions"
            case .memory: "Memory"
            case .yours: "Your messages"
            case .replies: "Replies"
            case .attachments: "Images and files"
            case .draft: "Not sent yet"
            }
        }
    }

    var instructions = 0, memory = 0, yours = 0, replies = 0, attachments = 0, draft = 0

    var total: Int { instructions + memory + yours + replies + attachments + draft }

    subscript(kind: Kind) -> Int {
        switch kind {
        case .instructions: instructions
        case .memory: memory
        case .yours: yours
        case .replies: replies
        case .attachments: attachments
        case .draft: draft
        }
    }
}
