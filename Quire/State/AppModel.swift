import Foundation
import Observation
import SwiftUI
import UIKit

nonisolated enum SettingsSection: String, Hashable, Sendable, CaseIterable {
    case connection, generation, prompts, memory, appearance, data, about
}

/// The island's three places. The one chosen is the root of the main stack; a chat opens over it.
nonisolated enum Place: String, Hashable, Sendable, CaseIterable {
    case chats, projects, images

    var title: String {
        switch self {
        case .chats: "Chats"
        case .projects: "Projects"
        case .images: "Images"
        }
    }

    /// Its mark in the island, filled.
    var mark: Mark {
        switch self {
        case .chats: .chats
        case .projects: .projects
        case .images: .images
        }
    }

    /// Its mark on the circle the island folds into inside a chat, in line: a chat's single bubble
    /// for Chats, as a chat wears in its lists.
    var foldedMark: Mark {
        switch self {
        case .chats: .bubble
        case .projects: .projects
        case .images: .images
        }
    }
}

/// Pages pushed over a place. A chat is never one of them: it opens over everything, beside the
/// island folded into a circle (see `RootView`).
nonisolated enum Route: Hashable, Sendable {
    case project(String)
    /// The archive, a page of its own over Chats.
    case archived
    case settings
    case section(SettingsSection)
    case memory
    case spending
}

/// App-wide state: settings, the API key, the model catalogue, chats, personas, memory, projects
/// and day costs. One instance for the app's lifetime. The open thread and its stream engine live
/// in `ChatSession`.
@Observable
final class AppModel {
    let store: Store
    let toasts = ToastCenter()
    let connectivity = Connectivity()
    let extractor = MemoryExtractor()

    var settings: AppSettings
    /// Mirrors the Keychain. Change it with `setAPIKey(_:)` so the Keychain stays in step.
    private(set) var apiKey: String? = nil

    private(set) var models: [ORModel] = []
    private(set) var modelsById: [String: ORModel] = [:]
    private(set) var catalogueFetchedAt: Double = 0
    private(set) var loadingModels = false
    private(set) var modelsError: String? = nil
    /// Models that appeared since the user last looked (the PWA's "new" badge).
    private(set) var newModelIds: Set<String> = []

    var chats: [Chat] = []
    var costs: [DayCost] = []
    var presets: [Preset] = []
    var memory: [MemoryEntry] = []
    var folders: [Folder] = []

    /// Live sessions by chat id. A session keeps streaming while you browse elsewhere; idle ones
    /// are dropped when another chat opens so memory stays bounded.
    @ObservationIgnored var sessions: [String: ChatSession] = [:]

    /// Navigation, owned here so launch can decide where to land and search hits can deep-link.
    /// `place` is the island's chosen place, the main stack's root; `path` is what's pushed over it.
    var place: Place = .chats
    var path: [Route] = []
    /// The chat in front, over the places, or nil with a place showing. It changes the moment
    /// you ask to go somewhere; the chat sliding in or away only shows it getting there.
    ///
    /// What has to follow from it (the chat setting off, an incognito one let go) is told here and
    /// now, by `frontChanged`, and not left to a view's `onChange`. SwiftUI runs those as it next
    /// draws and can pass one over when things come quickly; one passed over left a chat covering
    /// the screen with nothing in front to take its touches, and all of Quire still (2.0.9).
    var chatInFront: String? = nil {
        didSet { if chatInFront != oldValue { frontChanged(oldValue, chatInFront) } }
    }
    @ObservationIgnored var frontChanged: (_ old: String?, _ new: String?) -> Void = { _, _ in }

    /// Search: a screen of its own over everything, its field grown from the magnifier.
    var searchOpen = false
    /// Words for search to open with.
    @ObservationIgnored var searchSeed = ""
    /// Chats is selecting chats, with its own bar of actions where the island would be.
    var selectingChats = false
    /// Asked of Projects from outside it (holding Projects in the island): make a new one.
    var newProjectAsked = false

    /// Settings rises as a sheet from the gear, with its own stack for the pages inside it.
    var settingsOpen = false
    var settingsPath: [Route] = []

    /// First-launch setup is showing, over everything.
    var setupOpen = false
    /// Quire's picks were applied as this setup began, so they follow the catalogue until it ends
    /// (see `QuirePicks.reconcile`). Not after a restore, or on a setup run again from About,
    /// where the settings are already yours.
    @ObservationIgnored var setupSeeded = false

    /// Chats given their one catch-up try at a smart title this launch.
    @ObservationIgnored var titleRetried: Set<String> = []
    /// Goes up when everything is erased or replaced from a backup. Work begun before then (a
    /// reply's cost still to be counted, a title on its way) checks it and stands down, so
    /// nothing from before writes itself back afterwards.
    @ObservationIgnored var dataEpoch = 0
    /// The same for memory alone, which can also be cleared on its own.
    @ObservationIgnored var memoryEpoch = 0 { didSet { extractor.forget() } }
    /// Changes each time the app comes back from the background, so new chats share a greeting
    /// until then (or until the hour turns) instead of getting a fresh one every time.
    @ObservationIgnored private(set) var greetingSeed = UUID().uuidString

    private static let staleMs: Double = 6 * 60 * 60 * 1000

    init() {
        let store = Store()
        self.store = store
        settings = store.loadSettings()
        ThemeStore.shared.use(settings.ui.colorTheme)
        apiKey = Keychain.readKey()
        #if DEBUG
        if TestRig.active { apiKey = TestRig.fresh ? nil : "test-key" }
        #endif
        chats = store.loadChats().sorted { $0.updatedAt > $1.updatedAt }
        costs = store.loadCosts()
        presets = store.loadPresets().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        memory = store.loadMemory().sorted { $0.updatedAt > $1.updatedAt }
        folders = store.loadFolders().sorted { $0.order < $1.order }
        if let c = store.loadCatalogue() {
            applyCatalogue(c.models, fetchedAt: c.fetchedAt)
            // A list saved before 2.0.9 doesn't say which levels each model thinks at (nor, before
            // 1.8.5, which always think), so it's fetched again at once rather than when stale.
            if !c.models.contains(where: { $0.reasoningEfforts != nil }) { catalogueFetchedAt = 0 }
        }
        Haptics.enabled = settings.ui.hapticsEnabled
        // Storage trouble is said out loud, once each: a file that couldn't be read whole (the
        // damaged original is kept beside it), or one that couldn't be written.
        store.onProblem = { [weak self] text in
            self?.toasts.show(text, symbol: "exclamationmark.triangle")
        }
        if !store.loadNotes.isEmpty { toasts.show(store.loadNotes.joined(separator: " "), symbol: "exclamationmark.triangle") }
        // Files made for sharing last time and never handed over.
        Exports.sweep()
        beginSetupIfNew()
    }

    func persistSettings() {
        Haptics.enabled = settings.ui.hapticsEnabled
        store.saveSettings(settings)
    }

    var client: OpenRouterClient { OpenRouterClient(apiKey: apiKey, baseURL: settings.proxyBaseUrl) }

    func setAPIKey(_ key: String?) {
        let k = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        apiKey = (k?.isEmpty ?? true) ? nil : k
        // Said if the Keychain won't take it: the key would work until Quire next opened, then be gone.
        if !Keychain.writeKey(apiKey), apiKey != nil {
            toasts.show("The key couldn't be saved to the Keychain. It will work until Quire is closed.", symbol: "exclamationmark.triangle")
        }
        settings.keyMeta = nil
    }

    func refreshKeyMeta() async throws {
        settings.keyMeta = try await client.keyMeta()
    }

    // MARK: Navigation

    /// How long you can be away and come back to the chat you left. Any longer, and Quire opens on
    /// a fresh chat instead, the way you'd turn to a clean page.
    static let resumeWindow: TimeInterval = 30

    /// When the app last went to the background, and the chat on screen then (if it was one).
    /// Kept out of settings so backups never carry them.
    private enum Left {
        static let at = "quire.left.at"
        static let chat = "quire.left.chat"
    }

    /// What's on screen, in a word, for the scene to keep: a saved chat by its id, a chat not yet
    /// begun, or a place. iOS keeps it while the app is merely put away, even if the system ends
    /// it in the background to free memory, and throws it away when you close the app yourself.
    var screen: String {
        if let id = chatInFront { return chat(id) != nil ? "chat:\(id)" : "new" }
        return place.rawValue
    }

    /// Where a launch lands. Only a launch decides: coming back to an app that's still open never
    /// moves you.
    ///
    /// If iOS kept the scene (`saved` isn't empty), you never closed Quire, even if the system
    /// ended it in the background: you're put back where you were. If you closed it yourself,
    /// you're back on the chat you left when it's been under half a minute; otherwise a fresh
    /// chat is waiting, over Chats.
    func land(restoring saved: String) {
        path = []
        chatInFront = nil
        // "list" is what the scene kept before 1.6, for the chat list it was then.
        if saved == "list" { place = .chats; return }
        if let p = Place(rawValue: saved) { place = p; return }
        place = .chats
        if saved.hasPrefix("chat:"), let c = chat(String(saved.dropFirst(5))), !c.archived {
            openChat(c.id)
            return
        }
        if saved.isEmpty {
            let defaults = UserDefaults.standard
            let leftAt = defaults.double(forKey: Left.at)
            let recent = leftAt > 0 && Date().timeIntervalSince1970 - leftAt < Self.resumeWindow
            if recent, let id = defaults.string(forKey: Left.chat), let c = chat(id), !c.archived {
                openChat(id)
                return
            }
        }
        chatInFront = newChat().chat.id
    }

    /// The saved chat on screen, if a chat is what's on screen.
    private var chatOnScreen: String? {
        guard !settingsOpen, !searchOpen, let id = chatInFront, chat(id) != nil else { return nil }
        return id
    }

    /// Opens a chat in front, from anywhere: a list, search, a toast, a notification.
    func openChat(_ id: String, highlight: String? = nil) {
        // Not one that's gone (deleted, or incognito and cleared), say from an old notification.
        guard chat(id) != nil || sessions[id] != nil else { return }
        // Loaded before it's shown, so it arrives drawn on its first frame rather than blank.
        let s = session(for: id)
        if let highlight { s?.highlightId = highlight }
        chatInFront = id
        searchOpen = false
        selectingChats = false
        closeSettings()
    }

    /// Opens a fresh chat in front.
    func startNewChat(persona: Preset? = nil, incognito: Bool = false, projectId: String? = nil) {
        let s = newChat(persona: persona, incognito: incognito, projectId: projectId)
        chatInFront = s.chat.id
        searchOpen = false
        selectingChats = false
        closeSettings()
    }

    /// A fresh chat with words already in its message box, for you to send or change (search's
    /// "Ask about this in a new chat").
    func startNewChat(asking text: String) {
        startNewChat()
        if let id = chatInFront { sessions[id]?.saveDraft(text) }
    }

    /// Back from the chat in front to the place under it.
    func closeChat() { if chatInFront != nil { chatInFront = nil } }

    func openSearch(_ seed: String = "") {
        searchSeed = seed
        searchOpen = true
    }

    func closeSearch() { if searchOpen { searchOpen = false } }

    /// One of the island's places, from its root, with any chat in front let go.
    func openPlace(_ place: Place) {
        chatInFront = nil
        self.place = place
        path = []
        searchOpen = false
        selectingChats = false
    }

    /// Settings pages always open in the settings sheet, so one asked for from a chat or a place
    /// never lands under what's in front. A project's page belongs to Projects: asked for from
    /// anywhere, it opens there, with the chat in front stepping back to show it.
    func push(_ route: Route) {
        switch route {
        case .project:
            if settingsOpen { closeSettings() }
            chatInFront = nil
            searchOpen = false
            selectingChats = false
            place = .projects
            path = [route]
        case .archived:
            if settingsOpen { closeSettings() }
            chatInFront = nil
            searchOpen = false
            selectingChats = false
            place = .chats
            path = [route]
        case .settings, .section, .memory, .spending:
            openSettings()
            settingsPath.append(route)
        }
    }

    /// Opens at the top of settings, wherever it was left last time.
    func openSettings() {
        guard !settingsOpen else { return }
        settingsPath = []
        settingsOpen = true
    }

    func closeSettings() { if settingsOpen { settingsOpen = false } }

    /// A reply finished in a chat that isn't the one on screen (replies keep streaming while you
    /// browse): say so, with a way straight back to it.
    func replyFinished(chatId: String, title: String, preview: String = "") {
        // Unless it's the chat in front (under settings or search or not, it's what you come back
        // to), its row shows a dot until you open it. Marking the one in front would leave a dot
        // nothing clears, since closing settings doesn't bring the chat back on screen anew.
        let incognito = sessions[chatId]?.chat.isIncognito == true
        // A chat that's gone (deleted, or incognito and cleared) has nothing to announce.
        guard incognito || chat(chatId) != nil else { return }
        let inFront = chatInFront == chatId
        if !inFront && !incognito { patchChat(chatId) { $0.unread = true } }
        // Away from Quire: a notification, if you asked for one, whichever chat it was.
        guard UIApplication.shared.applicationState == .active else {
            if settings.ui.notifyReplies {
                // An incognito chat says only that a reply is ready, never what it's about.
                ReplyNotices.post(chatId: chatId, title: incognito ? "" : title, body: incognito ? "" : preview)
            }
            return
        }
        // Looking right at it, no toast; with settings or search over it, one says it's ready.
        if inFront && !settingsOpen && !searchOpen { return }
        let name = title.count > 32 ? String(title.prefix(31)) + "…" : title
        Haptics.success()
        // An incognito chat has no name to give, and shouldn't be given one here.
        toasts.show(incognito ? "Reply ready in your incognito chat" : "Reply ready in “\(name)”", symbol: "text.bubble",
                    action: (label: "Open", run: { [weak self] in self?.openChat(chatId) }), tapRunsAction: true)
    }

    /// The chat in front is an incognito one.
    var incognitoInFront: Bool {
        guard let id = chatInFront else { return false }
        return sessions[id]?.chat.isIncognito == true
    }

    /// An incognito chat lasts only while it's in front: once you've left it, by any way at all (a
    /// new chat, another one, back to a place), it's stopped and let go, with nothing that was said
    /// in it written anywhere. (What its replies cost is added to the day's spending like any
    /// other: an amount, with nothing to say what it was for.) Called whenever what's in front
    /// changes. A chat still sliding away holds its own session, so it goes on drawing until it's gone.
    func clearIncognito() {
        let gone = sessions.filter { $0.value.chat.isIncognito && $0.key != chatInFront }
        guard !gone.isEmpty else { return }
        var said = false
        for (id, s) in gone {
            if !s.messages.isEmpty { said = true }
            s.markDeleted()
            sessions[id] = nil
        }
        generationChanged()
        if said { toasts.show("Incognito chat cleared", symbol: Self.ghostSymbol) }
    }

    /// Toasts take a symbol's name; this one stands for Quire's ghost, which no symbol draws.
    static let ghostSymbol = "quire.ghost"

    func markRead(_ id: String) {
        guard chat(id)?.unread == true else { return }
        patchChat(id) { $0.unread = nil }
    }

    // MARK: Sessions

    func session(for id: String) -> ChatSession? {
        if let s = sessions[id] {
            noteOpened(id)
            return s
        }
        guard let chat = chats.first(where: { $0.id == id }) else { return nil }
        evictIdleSessions(keeping: id)
        let s = ChatSession(app: self, chat: chat, persisted: true)
        sessions[id] = s
        noteOpened(id)
        settings.lastChatId = id
        return s
    }

    @discardableResult
    func newChat(persona: Preset? = nil, incognito: Bool = false, modelId: String? = nil, projectId: String? = nil) -> ChatSession {
        evictIdleSessions(keeping: nil)
        let project = self.project(projectId)
        // Memory on unless it's incognito: whether memory is used at all is Settings' to say, so
        // with Memory off there these are ordinary chats, and they join in if it's turned on.
        var chat = Chat(modelId: modelId ?? persona?.modelId ?? project?.modelId ?? settings.defaultModelId,
                        memoryEnabled: !incognito)
        if incognito { chat.incognito = true }
        chat.systemPromptId = persona?.id
        chat.folderId = project?.id
        let s = ChatSession(app: self, chat: chat, persisted: false)
        sessions[chat.id] = s
        noteOpened(chat.id)
        return s
    }

    /// The chats opened most recently, newest last.
    @ObservationIgnored private var opened: [String] = []
    /// How many chats stay loaded besides the one in front, so going back and forth between a few
    /// doesn't read each from disk again.
    private static let keptSessions = 3

    private func noteOpened(_ id: String) {
        opened.removeAll { $0 == id }
        opened.append(id)
        if opened.count > 32 { opened.removeFirst(opened.count - 32) }
    }

    /// Lets go of chats not being looked at, but for the last few. Not an incognito one: it lives
    /// only in its session, so it goes when it's cleared (see `clearIncognito`), stopped and with a
    /// word, never quietly.
    private func evictIdleSessions(keeping id: String?) {
        let recent = Set(opened.suffix(Self.keptSessions))
        for (k, s) in sessions where k != id && !recent.contains(k) && !s.generating && !s.chat.isIncognito {
            s.flushDraft()
            sessions[k] = nil
        }
    }

    var isAnyGenerating: Bool { sessions.values.contains { $0.generating } }

    /// The screen stays on while any reply is being written, so a long one (or a model thinking
    /// for minutes) isn't cut off by the phone locking itself; it sleeps as usual again the moment
    /// none is. Called as a reply starts and from the one place every reply ends.
    func generationChanged() {
        let awake = isAnyGenerating
        if UIApplication.shared.isIdleTimerDisabled != awake { UIApplication.shared.isIdleTimerDisabled = awake }
    }

    // MARK: Chats

    /// Insert or replace a chat in the list and persist it. Never an incognito one.
    func upsertChat(_ chat: Chat) {
        guard !chat.isIncognito else { return }
        if let i = chats.firstIndex(where: { $0.id == chat.id }) { chats[i] = chat } else { chats.append(chat) }
        chats.sort { $0.updatedAt > $1.updatedAt }
        store.saveChats(chats)
    }

    func chat(_ id: String) -> Chat? { chats.first(where: { $0.id == id }) }

    func patchChat(_ id: String, _ mutate: (inout Chat) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        mutate(&chats[i])
        let updated = chats[i]
        sessions[id]?.chatDidChangeExternally(updated)
        chats.sort { $0.updatedAt > $1.updatedAt }
        store.saveChats(chats)
    }

    func patchChats(_ ids: Set<String>, _ mutate: (inout Chat) -> Void) {
        for i in chats.indices where ids.contains(chats[i].id) {
            mutate(&chats[i])
            sessions[chats[i].id]?.chatDidChangeExternally(chats[i])
        }
        chats.sort { $0.updatedAt > $1.updatedAt }
        store.saveChats(chats)
    }

    func deleteChats(_ ids: Set<String>) {
        for id in ids {
            sessions[id]?.markDeleted()
            sessions[id] = nil
            store.deleteMessages(id)
        }
        extractor.forget(ids)
        chats.removeAll { ids.contains($0.id) }
        store.saveChats(chats)
        // A deleted chat in front goes, back to the place under it.
        if let id = chatInFront, ids.contains(id) { chatInFront = nil }
    }

    /// Add a complete chat (from duplicate or branch) and its messages.
    func insertChat(_ chat: Chat, messages: [Message]) {
        guard !chat.isIncognito else { return }
        store.saveMessages(chat.id, messages)
        upsertChat(chat)
    }

    func duplicateChat(_ id: String) -> String? {
        guard let src = chat(id) else { return nil }
        sessions[id]?.flushDraft()
        let msgs = sessions[id].map { Array($0.messages.values) } ?? store.loadMessages(id)
        var idMap: [String: String] = [:]
        for m in msgs { idMap[m.id] = newID() }
        let now = nowMs()
        var copy = src
        copy.id = newID()
        copy.title = "\(src.title) (copy)"
        copy.createdAt = now
        copy.updatedAt = now
        copy.pinned = false
        copy.draft = ""
        copy.totalCostUsd = 0
        copy.activeLeafId = src.activeLeafId.flatMap { idMap[$0] }
        let newMsgs: [Message] = msgs.map { (m: Message) -> Message in
            var n = m
            n.id = idMap[m.id] ?? newID()
            n.chatId = copy.id
            n.parentId = m.parentId.flatMap { idMap[$0] }
            n.editedFrom = m.editedFrom.flatMap { idMap[$0] }
            return n
        }
        insertChat(copy, messages: newMsgs)
        return copy.id
    }

    // MARK: Projects

    /// Most recently active first: a project rises when any chat in it moves.
    var projects: [Project] {
        let latest = latestActivity
        return folders.sorted { (latest[$0.id] ?? $0.createdAt) > (latest[$1.id] ?? $1.createdAt) }
    }

    /// The newest `updatedAt` among each project's chats, in one pass.
    private var latestActivity: [String: Double] {
        var out: [String: Double] = [:]
        for c in chats {
            guard let id = c.folderId else { continue }
            out[id] = max(out[id] ?? 0, c.updatedAt)
        }
        return out
    }

    func project(_ id: String?) -> Project? {
        guard let id else { return nil }
        return folders.first(where: { $0.id == id })
    }

    /// The project a chat is in, if it still exists (a deleted one leaves no dangling links, but
    /// a backup from elsewhere might).
    func project(of chat: Chat) -> Project? { project(chat.folderId) }

    func chats(inProject id: String, archived: Bool = false) -> [Chat] {
        chats.filter { $0.folderId == id && $0.archived == archived }
    }

    @discardableResult
    func createProject(_ draft: Project) -> Project {
        var p = draft
        p.order = (folders.map(\.order).max() ?? -1) + 1
        p.createdAt = nowMs()
        folders.append(p)
        store.saveFolders(folders)
        return p
    }

    func updateProject(_ p: Project) {
        guard let i = folders.firstIndex(where: { $0.id == p.id }) else { return }
        folders[i] = p
        store.saveFolders(folders)
    }

    /// Removes a project. Its chats either go with it or move back to the main list.
    func deleteProject(_ id: String, deletingChats: Bool) {
        let inside = Set(chats.filter { $0.folderId == id }.map(\.id))
        if !inside.isEmpty {
            if deletingChats { deleteChats(inside) } else { patchChats(inside) { $0.folderId = nil } }
        }
        folders.removeAll { $0.id == id }
        store.saveFolders(folders)
        if let i = path.firstIndex(of: .project(id)) { path = Array(path.prefix(upTo: i)) }
    }

    /// Puts a deleted project back, with the chats it had (the undo after a delete that kept them).
    func restoreProject(_ p: Project, chatIds: Set<String>) {
        guard project(p.id) == nil else { return }
        folders.append(p)
        store.saveFolders(folders)
        let still = chatIds.filter { id in chats.contains { $0.id == id && $0.folderId == nil } }
        if !still.isEmpty { patchChats(Set(still)) { $0.folderId = p.id } }
    }

    /// Moves chats into a project (or out of any, with nil).
    func moveChats(_ ids: Set<String>, toProject id: String?) {
        guard !ids.isEmpty else { return }
        patchChats(ids) { $0.folderId = id }
    }

    // MARK: Personas

    func preset(_ id: String?) -> Preset? {
        guard let id else { return nil }
        return presets.first(where: { $0.id == id })
    }

    func savePreset(_ p: Preset) {
        if let i = presets.firstIndex(where: { $0.id == p.id }) { presets[i] = p } else { presets.append(p) }
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        store.savePresets(presets)
    }

    func deletePreset(_ id: String) {
        presets.removeAll { $0.id == id }
        store.savePresets(presets)
    }

    @discardableResult
    func duplicatePreset(_ p: Preset) -> Preset {
        var copy = p
        copy.id = newID()
        copy.name = "\(p.name) (copy)"
        copy.createdAt = nowMs()
        savePreset(copy)
        return copy
    }

    // MARK: Memory

    func addMemory(_ text: String, category: MemoryCategory) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        memory.insert(MemoryEntry(text: t, category: category), at: 0)
        store.saveMemory(memory)
    }

    func updateMemory(_ id: String, _ mutate: (inout MemoryEntry) -> Void) {
        guard let i = memory.firstIndex(where: { $0.id == id }) else { return }
        mutate(&memory[i])
        memory[i].updatedAt = nowMs()
        store.saveMemory(memory)
    }

    func deleteMemory(_ id: String) {
        memory.removeAll { $0.id == id }
        store.saveMemory(memory)
    }

    func clearMemory() {
        memoryEpoch += 1
        memory = []
        store.saveMemory(memory)
    }

    /// Replace the list after an extraction pass.
    func setMemory(_ list: [MemoryEntry]) {
        memory = list.sorted { $0.updatedAt > $1.updatedAt }
        store.saveMemory(memory)
    }

    // MARK: Costs

    var todayCost: Double { costs.first(where: { $0.day == dayKey() })?.costUsd ?? 0 }

    /// Apply a cost change to a chat and to today's total. Deltas, not absolutes, so an estimate
    /// later replaced by the authoritative figure never double-counts.
    func applyCostDelta(chatId: String, delta: Double, countMessage: Bool = false) {
        guard delta.isFinite, delta != 0 || countMessage else { return }
        if delta != 0 {
            if chat(chatId) != nil {
                patchChat(chatId) { $0.totalCostUsd = max(0, $0.totalCostUsd + delta) }
            } else if let s = sessions[chatId], s.chat.isIncognito {
                // An incognito chat isn't in the list: its running total is kept on its session.
                var c = s.chat
                c.totalCostUsd = max(0, c.totalCostUsd + delta)
                s.chatDidChangeExternally(c)
            }
        }
        let day = dayKey()
        if let i = costs.firstIndex(where: { $0.day == day }) {
            costs[i].costUsd = max(0, costs[i].costUsd + delta)
            if countMessage { costs[i].messages += 1 }
        } else {
            costs.append(DayCost(day: day, costUsd: max(0, delta), messages: countMessage ? 1 : 0))
        }
        store.saveCosts(costs)
    }

    /// OpenRouter's own figures for a reply, which arrive a few seconds after it ends. Applied to
    /// the chat's open session if there is one, and otherwise to the message where it's kept, so
    /// the figure lands even when you've moved on to another chat by then.
    func reconcile(chatId: String, messageId: String, usage: Usage, epoch: Int) {
        guard dataEpoch == epoch else { return }
        if let s = sessions[chatId] {
            s.applyAuthoritative(messageId, usage)
            return
        }
        guard chat(chatId) != nil else { return }
        var messages = store.loadMessages(chatId)
        guard let i = messages.firstIndex(where: { $0.id == messageId }) else { return }
        let previous = messages[i].usage?.costUsd ?? 0
        messages[i].usage = usage
        store.saveMessages(chatId, messages)
        applyCostDelta(chatId: chatId, delta: (usage.costUsd ?? 0) - previous)
    }

    // MARK: Backup reminder

    /// The PWA's nudge: after 200 messages, or 30 days since the last export with anything new.
    var exportNudgeDue: Bool {
        if let snooze = settings.exportNudgeSnoozedUntil, nowMs() < snooze { return false }
        let since = settings.messagesSinceExport ?? 0
        if since >= 200 { return true }
        let last = settings.lastExportAt ?? 0
        if last > 0 && since > 0 && nowMs() - last > 30 * 86_400_000 { return true }
        if last == 0 && since >= 60 { return true }
        return false
    }

    func snoozeExportNudge() {
        settings.exportNudgeSnoozedUntil = nowMs() + 7 * 86_400_000
    }

    // MARK: Model catalogue

    func model(_ id: String?) -> ORModel? {
        guard let id else { return nil }
        return modelsById[id]
    }

    func modelName(_ id: String?) -> String {
        if let m = model(id) { return m.shortName }
        return shortId(id ?? "")
    }

    private func applyCatalogue(_ list: [ORModel], fetchedAt: Double) {
        models = list
        modelsById = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        catalogueFetchedAt = fetchedAt
        reconcileDefaults()
        if setupSeeded { QuirePicks.reconcile(&settings, with: list) }
    }

    func refreshModels(force: Bool = false) async {
        if loadingModels { return }
        if !force, catalogueFetchedAt > 0, nowMs() - catalogueFetchedAt < Self.staleMs { return }
        loadingModels = true
        modelsError = nil
        defer { loadingModels = false }
        do {
            var list = try await client.models()
            guard !list.isEmpty else { throw ORError(status: 0, code: "empty", message: "OpenRouter returned an empty model list.") }
            list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let fetchedAt = nowMs()
            let seen = Set(settings.seenModelIds ?? [])
            if seen.isEmpty {
                settings.seenModelIds = list.map(\.id)
            } else {
                newModelIds.formUnion(list.map(\.id).filter { !seen.contains($0) })
            }
            applyCatalogue(list, fetchedAt: fetchedAt)
            store.saveCatalogue(Catalogue(fetchedAt: fetchedAt, models: list))
            settings.lastSyncedModelsAt = fetchedAt
        } catch {
            modelsError = error.localizedDescription
        }
    }

    func acknowledgeNewModels() {
        settings.seenModelIds = models.map(\.id)
        newModelIds = []
    }

    func clearModelCache() async {
        store.deleteCatalogue()
        catalogueFetchedAt = 0
        await refreshModels(force: true)
    }

    /// If a default model's guessed id isn't in the catalogue, adopt the newest model whose name
    /// matches the hint. Only touches a setting still at a default: the current one, or (once
    /// only, for settings that came from the web app) one of its older defaults. After that first
    /// pass those older ids are a choice like any other, so picking one yourself sticks.
    private func reconcileDefaults() {
        guard !models.isEmpty else { return }
        let migrating = settings.modelDefaultsSettled != true
        defer { if migrating { settings.modelDefaultsSettled = true } }
        func resolve(_ h: ModelHint) -> String? {
            if modelsById[h.id] != nil { return h.id }
            return models
                .filter { $0.name.range(of: h.pattern, options: [.regularExpression, .caseInsensitive]) != nil
                    || $0.id.range(of: h.pattern, options: [.regularExpression, .caseInsensitive]) != nil }
                .max(by: { $0.created < $1.created })?.id
        }
        func isDefault(_ id: String, _ h: ModelHint) -> Bool { id == h.id || (migrating && h.previous.contains(id)) }
        if let chat = resolve(DefaultModels.chat), isDefault(settings.defaultModelId, DefaultModels.chat), settings.defaultModelId != chat {
            settings.defaultModelId = chat
        }
        if let ext = resolve(DefaultModels.extraction), isDefault(settings.memory.extractionModelId, DefaultModels.extraction), settings.memory.extractionModelId != ext {
            settings.memory.extractionModelId = ext
        }
    }

    func toggleFavourite(_ id: String) {
        if let i = settings.favouriteModelIds.firstIndex(of: id) { settings.favouriteModelIds.remove(at: i) }
        else { settings.favouriteModelIds.append(id) }
        Haptics.selection()
    }

    func touchRecent(_ id: String) {
        settings.recentModelIds = Array(([id] + settings.recentModelIds.filter { $0 != id }).prefix(8))
    }

    // MARK: First-launch setup

    /// Nothing in it yet: no chats, memory, personas or projects. Only then does setup offer to
    /// restore a backup without asking first, since there's nothing here for it to replace.
    var isEmpty: Bool { chats.isEmpty && memory.isEmpty && presets.isEmpty && folders.isEmpty }

    /// Opens setup on a Quire with nothing in it, as a new install or erasing everything leaves
    /// it, with Quire's picks applied the first time so the card shows them as they are.
    func beginSetupIfNew() {
        switch SetupRecord.decide(stage: SetupRecord.stage, hasKey: apiKey != nil, hasChats: !chats.isEmpty,
                                   hasSettings: store.hadSettings) {
        case .none:
            return
        case .markDone:
            SetupRecord.set(.done)
        case .open(let seed):
            if seed {
                QuirePicks.apply(to: &settings)
                SetupRecord.set(.started)
            }
            setupSeeded = true
            QuirePicks.reconcile(&settings, with: models)
            store.saveSettings(settings)
            setupOpen = true
        }
    }

    /// Setup again, from About: over everything, with your settings as they are.
    func runSetupAgain() {
        closeSettings()
        searchOpen = false
        setupSeeded = false
        setupOpen = true
    }

    /// Setup is over, and from now on Quire opens as it always does.
    func finishSetup() {
        SetupRecord.set(.done)
        setupSeeded = false
        setupOpen = false
    }

    // MARK: Lifecycle

    /// Chats kept by builds up to 2.0.8 are made smaller, once, in the background (see
    /// `Store.shrinkChats`). Said only when it gave back enough to notice.
    func shrinkOldChats() {
        store.shrinkChats { [weak self] bytes in
            guard bytes >= 5_000_000 else { return }
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            self?.toasts.show("Your chats take up \(size) less space now", symbol: "internaldrive")
        }
    }

    /// Forgets which chat you were last in (when everything is erased).
    func forgetLeaving() {
        UserDefaults.standard.removeObject(forKey: Left.at)
        UserDefaults.standard.removeObject(forKey: Left.chat)
    }

    /// Notes when you left and what you were on, for the next launch's half-minute rule. Also
    /// called as the app goes inactive, since closing it from the app switcher may never take it
    /// as far as the background.
    func noteLeaving() {
        let defaults = UserDefaults.standard
        defaults.set(Date().timeIntervalSince1970, forKey: Left.at)
        defaults.set(chatOnScreen, forKey: Left.chat)
    }

    @ObservationIgnored private var flushBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    func didEnterBackground() {
        greetingSeed = UUID().uuidString
        noteLeaving()
        for s in sessions.values { s.flushDraft() }
        extractor.finish(app: self)
        persistSettings()
        let store = self.store
        endFlushBackgroundTask()
        flushBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "quire.flush") { [weak self] in
            self?.endFlushBackgroundTask()
        }
        Task { [weak self] in
            await store.flush()
            self?.endFlushBackgroundTask()
        }
    }

    private func endFlushBackgroundTask() {
        guard flushBackgroundTask != .invalid else { return }
        let id = flushBackgroundTask
        flushBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }
}

/// "deepseek/deepseek-v4-flash" → "deepseek-v4-flash", for ids the catalogue doesn't know.
func shortId(_ id: String) -> String {
    guard let slash = id.firstIndex(of: "/") else { return id.isEmpty ? "No model" : id }
    return String(id[id.index(after: slash)...])
}
