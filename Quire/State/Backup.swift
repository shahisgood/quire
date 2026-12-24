import Foundation

/// The PWA's backup format, unchanged: `{ app: "quire", version: 1, chats, messages, folders,
/// presets, memory, dayCosts, settings }`. A backup from the web app imports here and the reverse.
nonisolated struct BackupBundle: Codable, Sendable {
    var app: String = "quire"
    var version: Int = 1
    var exportedAt: Double = nowMs()
    var chats: [Chat] = []
    var messages: [Message] = []
    var folders: [Folder] = []
    var presets: [Preset] = []
    var memory: [MemoryEntry] = []
    var dayCosts: [DayCost] = []
    var settings: AppSettings? = nil
    /// What reading a file found, never written to one: whether it has the two lists every backup
    /// has, and how many entries in its lists couldn't be read and were left out.
    var hasLists = true
    var unreadable = 0

    private enum CodingKeys: String, CodingKey {
        case app, version, exportedAt, chats, messages, folders, presets, memory, dayCosts, settings
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = c.lenient(.app, "")
        version = c.lenient(.version, 1)
        exportedAt = c.lenient(.exportedAt, 0)
        // An entry that can't be read costs only itself, never the rest of the file: a backup is
        // often all that's left of what someone had.
        let chatList = c.lossyList(.chats, of: Chat.self)
        let messageList = c.lossyList(.messages, of: Message.self)
        let folderList = c.lossyList(.folders, of: Folder.self)
        let presetList = c.lossyList(.presets, of: Preset.self)
        let memoryList = c.lossyList(.memory, of: MemoryEntry.self)
        let costList = c.lossyList(.dayCosts, of: DayCost.self)
        hasLists = chatList != nil && messageList != nil
        chats = chatList?.kept ?? []
        messages = messageList?.kept ?? []
        folders = folderList?.kept ?? []
        presets = presetList?.kept ?? []
        memory = memoryList?.kept ?? []
        dayCosts = costList?.kept ?? []
        let lost = [chatList?.lost, messageList?.lost, folderList?.lost, presetList?.lost, memoryList?.lost, costList?.lost]
        unreadable = lost.reduce(0) { $0 + ($1 ?? 0) }
        settings = c.lenient(.settings, nil)
    }

    /// A backup from a file's contents, or why it isn't one. It's a JSON object, from this app or
    /// the web app, with its chats and messages in lists.
    static func read(_ data: Data) throws -> BackupBundle {
        let b: BackupBundle
        do {
            b = try JSONDecoder().decode(BackupBundle.self, from: data)
        } catch let error as DecodingError {
            if case .dataCorrupted = error { throw BackupError.notJSON }
            throw BackupError.notQuire
        } catch {
            throw BackupError.notQuire
        }
        if b.app == "quire-presets" { throw BackupError.personas }
        guard b.app == "quire", b.hasLists else { throw BackupError.notQuire }
        return b
    }
}

/// Reading a file picked in Files.
nonisolated enum PickedFile {
    /// Its contents, read off the main thread. The read goes through a file coordinator, which has
    /// the file's provider (iCloud Drive, another app's storage) put it on this iPhone first, so a
    /// file that's only in the cloud is fetched rather than failing to open.
    @concurrent
    static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var problem: NSError?
        var contents: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { readable in
            contents = Result { try Data(contentsOf: readable) }
        }
        if let problem { throw problem }
        return try contents.get()
    }

    /// A backup from a picked file, read and checked off the main thread, since a large one takes
    /// a while and the page should go on answering meanwhile.
    @concurrent
    static func backup(_ url: URL) async throws -> BackupBundle {
        let data = try await read(url)
        return try BackupBundle.read(data)
    }
}

/// The PWA's personas file: `{ app: "quire-presets", presets }`.
nonisolated struct PresetsFile: Codable, Sendable {
    var app: String = "quire-presets"
    var presets: [Preset]
}

struct ImportResult {
    var chats: Int
    var messages: Int
    var memory: Int
    var presets: Int
    /// The file's settings were taken (only ever when replacing).
    var tookSettings = false
    /// The file named a server of its own to send requests to, which was not adopted.
    var skippedBaseURL: String? = nil
    /// The file carried an API key that was left aside because this iPhone already has one.
    var skippedKey = false
    /// Entries in the file that couldn't be read, and so weren't imported.
    var unreadable = 0
}

nonisolated enum BackupError: LocalizedError {
    case notJSON, notQuire, notPersonas, personas
    var errorDescription: String? {
        switch self {
        case .notJSON: "That file isn't valid JSON."
        case .notQuire: "That file isn't a Quire backup."
        case .notPersonas: "That file isn't a Quire personas file."
        case .personas: "That's a file of personas, not a backup. Import it in Personas, from the ⋯ menu."
        }
    }
}

extension AppModel {
    /// A file for the share sheet, in the place exports are kept until they've been handed over.
    private func writeTemp(_ data: Data, name: String) throws -> URL {
        try Exports.write(data, named: name)
    }

    static func slug(_ s: String) -> String {
        let t = s.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String((t.isEmpty ? "chat" : t).prefix(40))
    }

    /// Every message of a chat: from its live session if open, else from disk.
    func allMessages(_ chatId: String) -> [Message] {
        if let s = sessions[chatId] { return Array(s.messages.values) }
        return store.loadMessages(chatId)
    }

    /// A full backup, to a temporary file for the share sheet.
    func exportBackup(includeKey: Bool) async throws -> URL {
        for s in sessions.values { s.flushDraft() }
        await store.flush()
        var b = BackupBundle()
        b.chats = chats
        b.messages = chats.flatMap { allMessages($0.id) }.map(Self.forWebApp)
        b.folders = folders
        b.presets = presets
        b.memory = memory
        b.dayCosts = costs
        var s = settings
        s.apiKey = includeKey ? apiKey : nil
        // Without the key, nothing about the key either (its name, what it has spent).
        if !includeKey { s.keyMeta = nil }
        b.settings = s
        return try writeTemp(try JSONEncoder().encode(b), name: "quire-backup-\(dayKey()).json")
    }

    /// A message as the web app keeps it, with the lowercase copy of your words it searches by.
    private static func forWebApp(_ m: Message) -> Message {
        var m = m
        m.lc = m.role == .user ? m.content.lowercased() : nil
        return m
    }

    /// A backup has actually been handed on (saved, sent, AirDropped), not merely made: now the
    /// "last exported" time moves and the reminder starts over.
    func noteBackedUp() {
        settings.lastExportAt = nowMs()
        settings.messagesSinceExport = 0
        settings.exportNudgeSnoozedUntil = nil
    }

    /// Selected chats as a backup bundle. Unlike the PWA, this carries only those chats (and the
    /// personas they use): no memory, no settings, so sharing a chat never leaks anything else.
    /// That includes the record each reply keeps of the exact request behind it, which holds the
    /// system prompt and whatever memory was sent along: it stays here, out of the file.
    func exportChats(_ ids: Set<String>) async throws -> URL {
        for s in sessions.values where ids.contains(s.chat.id) { s.flushDraft() }
        await store.flush()
        var b = BackupBundle()
        // Which memories a cached chat was sent with means nothing outside this phone.
        b.chats = chats.filter { ids.contains($0.id) }.map { c in
            var c = c
            c.cachedMemoryIds = nil
            return c
        }
        b.messages = b.chats.flatMap { allMessages($0.id) }.map { m in
            var m = m
            m.requestSnapshot = nil
            m.settingsSnapshot = nil
            return Self.forWebApp(m)
        }
        let used = Set(b.chats.compactMap(\.systemPromptId))
        b.presets = presets.filter { used.contains($0.id) }
        let name = b.chats.count == 1 ? Self.slug(b.chats[0].title) : "quire-\(b.chats.count)-chats"
        return try writeTemp(try JSONEncoder().encode(b), name: "\(name).json")
    }

    /// A backup already read and checked (`PickedFile.backup`), merged with what's here or put
    /// in its place.
    func importBackup(_ b: BackupBundle, replace: Bool) async -> ImportResult {
        // Stopped for good: a reply cut off here must not save itself over what's being imported.
        for s in sessions.values { s.markDeleted() }
        sessions = [:]
        if replace { dataEpoch += 1 }
        memoryEpoch += 1
        path = []
        // The chat in front may not survive the import: back to Chats, where what came in is.
        chatInFront = nil
        place = .chats
        await store.flush()

        var byChat: [String: [Message]] = [:]
        for var m in b.messages {
            m.lc = nil
            byChat[m.chatId, default: []].append(m)
        }

        var addedMemory = 0
        if replace {
            for c in chats { store.deleteMessages(c.id) }
            chats = b.chats
            costs = b.dayCosts
            folders = b.folders.sorted { $0.order < $1.order }
            presets = b.presets
            memory = b.memory
            addedMemory = b.memory.count
        } else {
            for c in b.chats {
                if let i = chats.firstIndex(where: { $0.id == c.id }) { chats[i] = c } else { chats.append(c) }
                var merged: [String: Message] = [:]
                for m in store.loadMessages(c.id) { merged[m.id] = m }
                for m in byChat[c.id] ?? [] { merged[m.id] = m }
                byChat[c.id] = Array(merged.values)
            }
            for f in b.folders {
                if let i = folders.firstIndex(where: { $0.id == f.id }) { folders[i] = f } else { folders.append(f) }
            }
            for p in b.presets {
                if let i = presets.firstIndex(where: { $0.id == p.id }) { presets[i] = p } else { presets.append(p) }
            }
            var known = Set(memory.map { $0.text.lowercased() })
            for var e in b.memory where known.insert(e.text.lowercased()).inserted {
                e.id = newID()
                memory.append(e)
                addedMemory += 1
            }
            for d in b.dayCosts where !costs.contains(where: { $0.day == d.day }) { costs.append(d) }
        }

        // Only the chats the file itself lists: messages in it that point at some other chat of
        // yours (a damaged or doctored file) must not replace that chat's own.
        let imported = Set(b.chats.map(\.id))
        for (chatId, msgs) in byChat where imported.contains(chatId) { store.saveMessages(chatId, msgs) }
        chats.sort { $0.updatedAt > $1.updatedAt }
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        memory.sort { $0.updatedAt > $1.updatedAt }
        store.saveChats(chats)
        store.saveCosts(costs)
        store.saveFolders(folders)
        store.savePresets(presets)
        store.saveMemory(memory)

        var result = ImportResult(chats: b.chats.count, messages: b.messages.count, memory: addedMemory, presets: b.presets.count)
        result.unreadable = b.unreadable
        // Settings come across only when replacing. Merging a file in (an old backup of your own,
        // a chat someone sent you) adds what it holds and leaves how this Quire is set up alone.
        if replace, var s = b.settings {
            // Never from a file: the server requests go to. Otherwise a file could send your key,
            // and everything you write, somewhere of its choosing.
            let theirs = (s.proxyBaseUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ours = (settings.proxyBaseUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !theirs.isEmpty && theirs != ours { result.skippedBaseURL = theirs }
            s.proxyBaseUrl = settings.proxyBaseUrl
            // The file's key only where there's none: a file never swaps out the key in use.
            if let key = s.apiKey, !key.isEmpty {
                if apiKey == nil { setAPIKey(key) } else if key != apiKey { result.skippedKey = true }
            }
            s.apiKey = nil
            s.keyMeta = settings.keyMeta
            // The web app couldn't use haptics on iOS, so its "off" says nothing about a preference here.
            s.ui.hapticsEnabled = settings.ui.hapticsEnabled
            s.lastChatId = settings.lastChatId
            // This iPhone's own record of when it was last backed up.
            s.lastExportAt = settings.lastExportAt
            s.messagesSinceExport = settings.messagesSinceExport
            s.exportNudgeSnoozedUntil = settings.exportNudgeSnoozedUntil
            settings = s
            result.tookSettings = true
        } else if let key = b.settings?.apiKey, !key.isEmpty, key != apiKey {
            // Merging never takes a key from a file (a merge is also how a file from someone
            // else comes in). Said, so a key you meant to bring across isn't quietly missing.
            result.skippedKey = true
        }
        await store.flush()
        store.shrinkChatsAgain()
        return result
    }

    // MARK: Personas file

    func exportPresets() throws -> URL {
        try writeTemp(try JSONEncoder().encode(PresetsFile(presets: presets)), name: "quire-personas.json")
    }

    /// Import personas; an id that already exists gets a fresh one so nothing is overwritten.
    func importPresets(_ data: Data) throws -> Int {
        guard let probe = JSONValue.parse(data) else { throw BackupError.notJSON }
        guard probe["presets"]?.arrayValue != nil else { throw BackupError.notPersonas }
        let file = try JSONDecoder().decode(PresetsFile.self, from: data)
        for var p in file.presets {
            if presets.contains(where: { $0.id == p.id }) { p.id = newID() }
            savePreset(p)
        }
        return file.presets.count
    }

    // MARK: One chat as Markdown

    func markdown(for session: ChatSession) -> String {
        let chat = session.chat
        let date = Date(timeIntervalSince1970: chat.createdAt / 1000).formatted(date: .abbreviated, time: .shortened)
        var lines = ["# \(chat.title)", "", "_\(date) · \(chat.modelId)_", ""]
        for m in session.thread {
            if m.role == .user {
                lines += ["## You", "", m.content, ""]
            } else if m.role == .assistant {
                lines += ["## \(m.modelId ?? "Assistant")", ""]
                if let r = m.reasoning, !r.isEmpty { lines += ["<details><summary>Reasoning</summary>", "", r, "", "</details>", ""] }
                lines += [m.content, ""]
                let sources = Source.of(m)
                if !sources.isEmpty {
                    lines += ["**Sources**", ""]
                    lines += sources.enumerated().map { i, s in "\(i + 1). [\(s.title ?? s.host)](\(s.url.absoluteString))" }
                    lines += [""]
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    func exportMarkdown(_ session: ChatSession) throws -> URL {
        try writeTemp(Data(markdown(for: session).utf8), name: "\(Self.slug(session.chat.title)).md")
    }

    /// Everything Quire keeps, gone: the store and the key, and also what sits outside the store
    /// (files made for sharing, the site icons kept from cited pages, notifications already
    /// delivered with a chat's name on them, the note of which chat you were last in).
    func wipeEverything() async {
        for s in sessions.values { s.markDeleted() }
        sessions = [:]
        dataEpoch += 1
        memoryEpoch += 1
        chats = []
        costs = []
        presets = []
        memory = []
        folders = []
        await store.wipe()
        Exports.sweep()
        Favicons.shared.clear()
        ReplyNotices.clearDelivered()
        forgetLeaving()
        setAPIKey(nil)
        settings = AppSettings()
        path = []
        startNewChat()
        // Back as it was when first installed, setup and all.
        SetupRecord.set(nil)
        beginSetupIfNew()
    }
}
