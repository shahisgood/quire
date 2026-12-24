import Foundation
import os

nonisolated let storeLog = Logger(subsystem: "app.quire", category: "store")

/// Everything on disk, as plain JSON files in Application Support:
///
///     settings.json            AppSettings (never the API key)
///     chats.json               [Chat]
///     messages/<chatId>.json   [Message], one file per chat
///     presets.json             [Preset]   (personas)
///     memory.json              [MemoryEntry]
///     folders.json             [Folder]
///     catalogue.json           cached /models response
///     costs.json               [DayCost]
///     format.json              how the message files are kept (see `shrinkChats`)
///
/// The shapes are the PWA's backup shapes, so import and export are a straight copy with no
/// migration layer. Reads are synchronous (small files, read once at launch or when a chat
/// opens). Writes are coalesced per file for 300 ms, so dragging a slider or streaming a reply
/// doesn't rewrite a file dozens of times a second, then encoded and written off the main thread
/// in the order they were made.
final class Store {
    let root: URL
    private let writer = DiskWriter()
    private var tail: Task<Void, Never>?
    private var pending: [URL: @Sendable () async -> Void] = [:]
    private var pendingOrder: [URL] = []
    private var debounce: Task<Void, Never>?
    /// Messages saved but not yet written, so a chat read again before its file is up to date
    /// (closed and opened within a moment, or a cost arriving for one just let go) is read as it
    /// was saved rather than as it was before.
    private var unwritten: [URL: (stamp: Int, messages: [Message])] = [:]
    private var stamp = 0
    private var shrinking: Task<Void, Never>?
    /// Told, in words for a person, when a file couldn't be read whole or couldn't be written.
    /// Set by the app model once it can show a message.
    var onProblem: ((String) -> Void)?
    /// What went wrong reading files before anyone was listening (at launch).
    private(set) var loadNotes: [String] = []
    /// Whether there was a settings file when this launch began: none means nothing was ever kept
    /// here, or everything has been erased.
    private(set) var hadSettings = false
    private var saidWriteFailed = false

    /// `elsewhere` is for the tests, which keep a store of their own.
    init(root elsewhere: URL? = nil) {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        #if DEBUG
        root = elsewhere ?? (TestRig.active ? TestRig.prepareRoot() : base.appendingPathComponent("Quire", isDirectory: true))
        #else
        root = elsewhere ?? base.appendingPathComponent("Quire", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: messagesDir, withIntermediateDirectories: true)
        hadSettings = FileManager.default.fileExists(atPath: url("settings.json").path)
    }

    var messagesDir: URL { root.appendingPathComponent("messages", isDirectory: true) }
    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    private func messagesURL(_ chatId: String) -> URL {
        // Ids are UUIDs here, but imported ids are whatever the PWA made; keep them filename-safe.
        let safe = chatId.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
        return messagesDir.appendingPathComponent("\(safe).json")
    }

    // MARK: Reading

    /// A file that's there but can't be made sense of is never simply taken for empty: the next
    /// save would then write over it, and whatever could have been recovered would be gone. It's
    /// copied aside first, as it was, and the trouble is said.
    private func read<T: Decodable>(_ type: T.Type, at url: URL, what: String? = nil) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            storeLog.error("Could not decode \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            setAside(url)
            if let what { note("\(what) couldn't be read. The file as it was has been kept.") }
            return nil
        }
    }

    /// A list, of which one unreadable entry doesn't cost the rest: what can be read is kept, the
    /// original is copied aside, and how many were left out is said.
    private func readList<E: Decodable>(_ type: E.Type, at url: URL, what: String) -> [E] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let all = try? JSONDecoder().decode([E].self, from: data) { return all }
        storeLog.error("Could not decode all of \(url.lastPathComponent, privacy: .public)")
        setAside(url)
        guard let some = try? JSONDecoder().decode([Lossy<E>].self, from: data) else {
            note("\(what) couldn't be read. The file as it was has been kept.")
            return []
        }
        let kept = some.compactMap(\.value)
        note("Part of \(what.lowercased()) couldn't be read (\(some.count - kept.count) of \(some.count)). The file as it was has been kept.")
        return kept
    }

    /// A copy of a damaged file beside the original, under a name nothing else reads.
    private func setAside(_ url: URL) {
        let copy = url.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.copyItem(at: url, to: copy)
    }

    private func note(_ text: String) {
        if let onProblem { onProblem(text) } else { loadNotes.append(text) }
    }

    func loadSettings() -> AppSettings { read(AppSettings.self, at: url("settings.json"), what: "Your settings") ?? AppSettings() }
    func loadChats() -> [Chat] { readList(Chat.self, at: url("chats.json"), what: "Your list of chats") }
    func loadMessages(_ chatId: String) -> [Message] {
        let u = messagesURL(chatId)
        return unwritten[u]?.messages ?? readList(Message.self, at: u, what: "This chat's messages")
    }
    func loadCatalogue() -> Catalogue? { read(Catalogue.self, at: url("catalogue.json")) }
    func loadCosts() -> [DayCost] { readList(DayCost.self, at: url("costs.json"), what: "Your spending record") }
    func loadPresets() -> [Preset] { readList(Preset.self, at: url("presets.json"), what: "Your personas") }
    func loadMemory() -> [MemoryEntry] { readList(MemoryEntry.self, at: url("memory.json"), what: "Your memory") }
    func loadFolders() -> [Folder] { readList(Folder.self, at: url("folders.json"), what: "Your projects") }

    // MARK: Writing

    private func enqueue(_ op: @escaping @Sendable () async -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            await op()
        }
    }

    /// Replace any pending write to the same file with this one, and flush shortly.
    private func schedule(_ url: URL, _ op: @escaping @Sendable () async -> Void) {
        if pending[url] == nil { pendingOrder.append(url) }
        pending[url] = op
        guard debounce == nil else { return }
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.movePendingToQueue()
        }
    }

    private func movePendingToQueue() {
        debounce?.cancel()
        debounce = nil
        let order = pendingOrder
        let ops = pending
        pending = [:]
        pendingOrder = []
        for u in order {
            if let op = ops[u] { enqueue(op) }
        }
    }

    private func write<T: Encodable & Sendable>(_ value: T, to url: URL) {
        let writer = self.writer
        schedule(url) { [weak self] in
            let saved = await writer.write(value, to: url)
            if !saved { self?.writeFailed() }
        }
    }

    /// Said once a launch: a failed save is usually a full disk, and saying it for every file
    /// would bury the message.
    private func writeFailed() {
        guard !saidWriteFailed else { return }
        saidWriteFailed = true
        onProblem?("Quire couldn't save to this iPhone's storage (is it full?). What you do until that's fixed may not be kept.")
    }

    func saveSettings(_ s: AppSettings) {
        var copy = s
        copy.apiKey = nil
        write(copy, to: url("settings.json"))
    }
    func saveChats(_ chats: [Chat]) { write(chats, to: url("chats.json")) }
    func saveMessages(_ chatId: String, _ messages: [Message]) {
        let u = messagesURL(chatId)
        stamp += 1
        let mine = stamp
        unwritten[u] = (mine, messages)
        let writer = self.writer
        schedule(u) { [weak self] in
            let saved = await writer.writeMessages(messages, to: u)
            if !saved { self?.writeFailed() }
            self?.written(u, stamp: mine)
        }
    }

    private func written(_ url: URL, stamp: Int) {
        if unwritten[url]?.stamp == stamp { unwritten[url] = nil }
    }
    func saveCatalogue(_ c: Catalogue) { write(c, to: url("catalogue.json")) }
    func saveCosts(_ c: [DayCost]) { write(c, to: url("costs.json")) }
    func savePresets(_ p: [Preset]) { write(p, to: url("presets.json")) }
    func saveMemory(_ m: [MemoryEntry]) { write(m, to: url("memory.json")) }
    func saveFolders(_ f: [Folder]) { write(f, to: url("folders.json")) }

    func deleteMessages(_ chatId: String) {
        let u = messagesURL(chatId)
        unwritten[u] = nil
        let writer = self.writer
        schedule(u) { await writer.delete(u) }
    }

    func deleteCatalogue() {
        let u = url("catalogue.json")
        let writer = self.writer
        schedule(u) { await writer.delete(u) }
    }

    /// Write everything pending now and wait for it: before export, search, or backgrounding.
    func flush() async {
        movePendingToQueue()
        await tail?.value
    }

    // MARK: Chats kept by older builds

    private nonisolated struct Format: Codable, Sendable { var messages: Int }
    private static let messageFormat = 2

    /// The crossover from builds up to 2.0.8, which kept a copy of the whole chat with every reply
    /// (see `RequestRecord`). It goes through every message file once, in the background, a chat at
    /// a time, and says how many bytes that gave back. Each file is worked on away from the queue
    /// of saves, so nothing you do waits for it, and takes the old one's place in one step, only if
    /// nothing has been saved to it since it was read. Stopped part way, it finds what's left the
    /// next time Quire opens; a file it can't read stays exactly as it is.
    func shrinkChats(_ finished: @escaping (Int) -> Void = { _ in }) {
        guard shrinking == nil else { return }
        let marker = url("format.json")
        if let f = read(Format.self, at: marker), f.messages >= Self.messageFormat { return }
        let dir = messagesDir
        shrinking = Task { [weak self] in
            var saved = 0
            var whole = true
            for file in await ChatFile.all(in: dir) {
                // Tried again if the chat was saved while it was being worked on.
                for attempt in 0..<4 {
                    guard !Task.isCancelled, let self else { return }
                    await self.flush()
                    guard let small = await ChatFile.shrunk(file) else { break }
                    let writer = self.writer
                    let done = Box(false)
                    self.enqueue { done.value = await writer.replace(file, with: small) }
                    await self.tail?.value
                    if done.value { saved += small.saved; break }
                    if attempt == 3 { whole = false }
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.shrinking = nil
            if whole { self.write(Format(messages: Self.messageFormat), to: marker) }
            finished(saved)
        }
    }

    /// Chats came in from a backup, which may have been made by an older build: they're gone
    /// through too.
    func shrinkChatsAgain() {
        shrinking?.cancel()
        shrinking = nil
        try? FileManager.default.removeItem(at: url("format.json"))
        shrinkChats()
    }

    func wipe() async {
        shrinking?.cancel()
        shrinking = nil
        unwritten = [:]
        hadSettings = false
        await flush()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: messagesDir, withIntermediateDirectories: true)
    }

    func diskUsage() -> Int {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e { total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }
}

actor DiskWriter {
    /// Whether the file was written.
    @discardableResult
    func write<T: Encodable & Sendable>(_ value: T, to url: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            // The folder may have been removed since (everything erased while a save was waiting).
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            storeLog.error("Write failed for \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// A chat's messages. Any still holding an older build's whole request (read before the
    /// crossover reached them) are made smaller on the way, so none is ever written back.
    func writeMessages(_ messages: [Message], to url: URL) -> Bool {
        write(RequestRecord.needsShrinking(messages) ? RequestRecord.shrink(messages) : messages, to: url)
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Puts a chat's smaller file in the old one's place, if that is still the file it was made from.
    func replace(_ url: URL, with small: ChatFile.Shrunk) -> Bool {
        guard ChatFile.stamp(url) == small.stamp else { return false }
        do {
            try small.data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            storeLog.error("Could not replace \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }
}

/// A value two pieces of ordered work hand between them.
nonisolated final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// One chat's message file, read and made smaller away from the main thread.
nonisolated enum ChatFile {
    nonisolated struct Shrunk: Sendable {
        var data: Data
        var stamp: Stamp
        var saved: Int
    }

    /// What a file was when it was read: a save since then changes at least one of these.
    nonisolated struct Stamp: Equatable, Sendable {
        var changed: Date?
        var size: Int?
        var number: UInt64?
    }

    static func stamp(_ url: URL) -> Stamp {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        return Stamp(changed: a?[.modificationDate] as? Date, size: (a?[.size] as? NSNumber)?.intValue,
                     number: (a?[.systemFileNumber] as? NSNumber)?.uint64Value)
    }

    /// Smallest first: most chats are done at once, and the longest one, which takes a while, last.
    @concurrent
    static func all(in dir: URL) async -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension == "json" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// A smaller file for a chat, or nil when it's already small, or isn't one that can be read
    /// whole. What was made is read back and compared with the original before it's offered: every
    /// message has to be there, the same in everything but its record.
    @concurrent
    static func shrunk(_ url: URL) async -> Shrunk? {
        let stamp = Self.stamp(url)
        guard let data = try? Data(contentsOf: url),
              let messages = try? JSONDecoder().decode([Message].self, from: data),
              RequestRecord.needsShrinking(messages) else { return nil }
        let small = RequestRecord.shrink(messages)
        guard small != messages, let out = try? JSONEncoder().encode(small), out.count < data.count,
              let back = try? JSONDecoder().decode([Message].self, from: out),
              back.map(bare) == messages.map(bare) else { return nil }
        return Shrunk(data: out, stamp: stamp, saved: data.count - out.count)
    }

    private static func bare(_ m: Message) -> Message {
        var m = m
        m.requestSnapshot = nil
        m.lc = nil
        return m
    }
}

// MARK: - Search

nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    var id: String { messageId }
    var chatId: String
    var messageId: String
    var snippet: String
    var createdAt: Double
}

nonisolated enum Search {
    /// A lowercase scan over every message file, off the main thread. The PWA's benchmark holds:
    /// fine to roughly 5,000 messages; beyond that, an index belongs here.
    @concurrent
    static func run(_ query: String, in dir: URL, limit: Int = 60) async -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var hits: [SearchHit] = []
        for f in files where f.pathExtension == "json" {
            if Task.isCancelled { return [] }
            guard let data = try? Data(contentsOf: f), let msgs = try? JSONDecoder().decode([Message].self, from: data) else { continue }
            for m in msgs where m.role != .system {
                let hay = m.lc ?? m.content.lowercased()
                guard let r = hay.range(of: q) else { continue }
                hits.append(SearchHit(chatId: m.chatId, messageId: m.id, snippet: snippet(m.content, hay: hay, match: r), createdAt: m.createdAt))
            }
        }
        hits.sort { $0.createdAt > $1.createdAt }
        return Array(hits.prefix(limit))
    }

    /// ~40 characters of context either side of the match, on one line.
    static func snippet(_ content: String, hay: String, match: Range<String.Index>) -> String {
        // `hay` is `content.lowercased()`, which can differ in length for a few scripts; fall back to a prefix then.
        guard hay.count == content.count else { return String(content.prefix(120)) }
        let startOffset = hay.distance(from: hay.startIndex, to: match.lowerBound)
        let endOffset = hay.distance(from: hay.startIndex, to: match.upperBound)
        let s = max(0, startOffset - 40)
        let e = min(content.count, endOffset + 60)
        let a = content.index(content.startIndex, offsetBy: s)
        let b = content.index(content.startIndex, offsetBy: e)
        let body = content[a..<b].split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (s > 0 ? "…" : "") + body + (e < content.count ? "…" : "")
    }
}
