import Foundation

// The data model mirrors the PWA's TypeScript types key for key, so a backup exported from the
// web app imports here unchanged and vice versa. Timestamps are JavaScript-style milliseconds.
// Every type decodes leniently: a missing or mistyped field falls back to a default instead of
// failing the whole file, because the other side of an import may be an older or newer build.

nonisolated func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
nonisolated func newID() -> String { UUID().uuidString.lowercased() }
nonisolated func dayKey(_ ms: Double = nowMs()) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: ms / 1000))
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

extension KeyedDecodingContainer {
    /// Decode a value, or return the default when the key is missing, null, or the wrong type.
    nonisolated func lenient<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }

    /// A list of which an entry that can't be read costs only that entry: the entries that could
    /// be read, and how many couldn't. Nil where there's no list under the key at all.
    nonisolated func lossyList<E: Decodable>(_ key: Key, of type: E.Type) -> (kept: [E], lost: Int)? {
        guard let all = try? decodeIfPresent([Lossy<E>].self, forKey: key) else { return nil }
        let kept = all.compactMap(\.value)
        return (kept, all.count - kept.count)
    }
}

/// One entry of a list, or nothing where it can't be read.
nonisolated struct Lossy<E: Decodable>: Decodable {
    let value: E?
    init(from decoder: Decoder) throws { value = try? E(from: decoder) }
}

// MARK: - Chats and messages

nonisolated enum Role: String, Codable, Hashable, Sendable { case system, user, assistant }
nonisolated enum MessageStatus: String, Codable, Hashable, Sendable { case complete, streaming, interrupted, error }

nonisolated struct Chat: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var createdAt: Double
    var updatedAt: Double
    var folderId: String?
    var pinned: Bool
    var archived: Bool
    var modelId: String
    var settingsOverride: GenerationSettings?
    var systemPromptId: String?
    var systemPromptInline: String?
    var memoryEnabled: Bool
    var tokenEstimate: Int
    var totalCostUsd: Double
    var activeLeafId: String?
    var draft: String?
    var scrollTop: Double?
    var lastPreview: String?
    var titleAuto: Bool?
    /// A reply finished while the chat wasn't on screen. Cleared on opening it.
    var unread: Bool?
    /// The titles model has named this chat (or answered and had nothing better than its opening
    /// line), so it's never asked again.
    var titled: Bool?
    /// While the chat is cached: the memories it was first sent with, by id. They're sent again as
    /// they are, so a fact noted since doesn't change the start of every request (see `ChatSession`).
    var cachedMemoryIds: [String]?
    /// Off the record: never written to this iPhone, never named, never reading or adding to memory,
    /// and gone once you leave it. Never read back from disk either, so nothing saved can claim it.
    var incognito: Bool? = nil

    var isIncognito: Bool { incognito == true }

    init(id: String = newID(), modelId: String, memoryEnabled: Bool) {
        let now = nowMs()
        self.id = id
        self.title = "New chat"
        self.createdAt = now
        self.updatedAt = now
        self.pinned = false
        self.archived = false
        self.modelId = modelId
        self.memoryEnabled = memoryEnabled
        self.tokenEstimate = 0
        self.totalCostUsd = 0
        self.draft = ""
        self.titleAuto = true
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.lenient(.title, "Untitled")
        createdAt = c.lenient(.createdAt, nowMs())
        updatedAt = c.lenient(.updatedAt, createdAt)
        folderId = c.lenient(.folderId, nil)
        pinned = c.lenient(.pinned, false)
        archived = c.lenient(.archived, false)
        modelId = c.lenient(.modelId, "")
        settingsOverride = c.lenient(.settingsOverride, nil)
        systemPromptId = c.lenient(.systemPromptId, nil)
        systemPromptInline = c.lenient(.systemPromptInline, nil)
        memoryEnabled = c.lenient(.memoryEnabled, true)
        // A whole number, or a fraction from another build; never a figure too large to hold,
        // which would stop the app as the file is read.
        tokenEstimate = c.lenient(.tokenEstimate, Int(max(0, min(1e12, c.lenient(.tokenEstimate, 0.0)))))
        totalCostUsd = c.lenient(.totalCostUsd, 0)
        activeLeafId = c.lenient(.activeLeafId, nil)
        draft = c.lenient(.draft, nil)
        scrollTop = c.lenient(.scrollTop, nil)
        lastPreview = c.lenient(.lastPreview, nil)
        titleAuto = c.lenient(.titleAuto, nil)
        unread = c.lenient(.unread, nil)
        titled = c.lenient(.titled, nil)
        cachedMemoryIds = c.lenient(.cachedMemoryIds, nil)
    }
}

nonisolated struct Attachment: Codable, Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, Codable, Hashable, Sendable { case image, file }
    var id: String
    var kind: Kind
    var mime: String
    var name: String
    var size: Int
    var dataUrl: String

    init(id: String = newID(), kind: Kind, mime: String, name: String, size: Int, dataUrl: String) {
        self.id = id; self.kind = kind; self.mime = mime; self.name = name; self.size = size; self.dataUrl = dataUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id, newID())
        kind = c.lenient(.kind, .file)
        mime = c.lenient(.mime, "application/octet-stream")
        name = c.lenient(.name, "file")
        size = c.lenient(.size, 0)
        dataUrl = c.lenient(.dataUrl, "")
    }
}

nonisolated struct Usage: Codable, Hashable, Sendable {
    var promptTokens: Int
    var completionTokens: Int
    var reasoningTokens: Int?
    var costUsd: Double?
    var authoritative: Bool?
    var estimated: Bool?
    var webSearchCostUsd: Double?
    /// Of the prompt, how many tokens the provider read from its cache (billed at a fraction of
    /// the usual price), where it said.
    var cachedTokens: Int?

    init(promptTokens: Int, completionTokens: Int, reasoningTokens: Int? = nil, costUsd: Double? = nil,
         authoritative: Bool? = nil, estimated: Bool? = nil, webSearchCostUsd: Double? = nil, cachedTokens: Int? = nil) {
        self.promptTokens = promptTokens; self.completionTokens = completionTokens; self.reasoningTokens = reasoningTokens
        self.costUsd = costUsd; self.authoritative = authoritative; self.estimated = estimated; self.webSearchCostUsd = webSearchCostUsd
        self.cachedTokens = cachedTokens
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        promptTokens = c.lenient(.promptTokens, 0)
        completionTokens = c.lenient(.completionTokens, 0)
        reasoningTokens = c.lenient(.reasoningTokens, nil)
        costUsd = c.lenient(.costUsd, nil)
        authoritative = c.lenient(.authoritative, nil)
        estimated = c.lenient(.estimated, nil)
        webSearchCostUsd = c.lenient(.webSearchCostUsd, nil)
        cachedTokens = c.lenient(.cachedTokens, nil)
    }
}

nonisolated struct MessageError: Codable, Hashable, Sendable {
    var code: String
    var message: String
    var retryAfterMs: Double?

    init(code: String, message: String, retryAfterMs: Double? = nil) {
        self.code = code; self.message = message; self.retryAfterMs = retryAfterMs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.lenient(.code, "unknown")
        message = c.lenient(.message, "")
        retryAfterMs = c.lenient(.retryAfterMs, nil)
    }
}

nonisolated struct Message: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var chatId: String
    var parentId: String?
    var role: Role
    var content: String
    var attachments: [Attachment]?
    var reasoning: String?
    var modelId: String?
    var generationId: String?
    var usage: Usage?
    var settingsSnapshot: GenerationSettings?
    var requestSnapshot: String?
    var createdAt: Double
    var status: MessageStatus
    var error: MessageError?
    var editedFrom: String?
    /// Your words in lowercase, which the web app searches by. Written into backups for it, and not
    /// kept here: search works it out as it reads.
    var lc: String?
    /// iOS only: the sources a reply drew on, from web search.
    var citations: [Citation]?

    init(id: String = newID(), chatId: String, parentId: String?, role: Role, content: String,
         attachments: [Attachment]? = nil, modelId: String? = nil, createdAt: Double = nowMs(), status: MessageStatus) {
        self.id = id; self.chatId = chatId; self.parentId = parentId; self.role = role; self.content = content
        self.attachments = attachments; self.modelId = modelId; self.createdAt = createdAt; self.status = status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        chatId = c.lenient(.chatId, "")
        parentId = c.lenient(.parentId, nil)
        role = c.lenient(.role, .user)
        content = c.lenient(.content, "")
        attachments = c.lenient(.attachments, nil)
        reasoning = c.lenient(.reasoning, nil)
        modelId = c.lenient(.modelId, nil)
        generationId = c.lenient(.generationId, nil)
        usage = c.lenient(.usage, nil)
        settingsSnapshot = c.lenient(.settingsSnapshot, nil)
        requestSnapshot = c.lenient(.requestSnapshot, nil)
        createdAt = c.lenient(.createdAt, nowMs())
        status = c.lenient(.status, .complete)
        error = c.lenient(.error, nil)
        editedFrom = c.lenient(.editedFrom, nil)
        lc = c.lenient(.lc, nil)
        citations = c.lenient(.citations, nil)
    }
}

/// A source a reply drew on, from OpenRouter's `url_citation` annotations.
nonisolated struct Citation: Codable, Hashable, Sendable {
    var url: String
    var title: String?
    /// A little of what the page said, for the sources list.
    var snippet: String?

    init(url: String, title: String? = nil, snippet: String? = nil) {
        self.url = url; self.title = title; self.snippet = snippet
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.lenient(.url, "")
        title = c.lenient(.title, nil)
        snippet = c.lenient(.snippet, nil)
    }
}

// MARK: - Generation settings

/// OpenRouter's effort scale, lowest first. Each model takes some of it (see `ReasoningStyle`).
nonisolated enum ReasoningEffort: String, Codable, CaseIterable, Hashable, Sendable {
    case none, minimal, low, medium, high, xhigh, max
    var label: String { self == .xhigh ? "Extra high" : rawValue.capitalized }
}

nonisolated struct ReasoningSettings: Codable, Hashable, Sendable {
    nonisolated enum Mode: String, Codable, CaseIterable, Hashable, Sendable { case off, effort, budget }
    var mode: Mode
    var effort: ReasoningEffort?
    var maxTokens: Int?
    var exclude: Bool
    /// iOS only: Auto, which asks for nothing, so each model thinks as its maker set it up. It sits
    /// beside the mode rather than being a mode of its own, so the web app and builds before 2.0.8
    /// read the mode under it as before and never meet a value they don't know. Nil when it's off,
    /// so a file without Auto is written exactly as it always was.
    var auto: Bool?

    init(mode: Mode = .off, effort: ReasoningEffort? = .medium, maxTokens: Int? = nil, exclude: Bool = false, auto: Bool? = nil) {
        self.mode = mode; self.effort = effort; self.maxTokens = maxTokens; self.exclude = exclude; self.auto = auto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.lenient(.mode, .off)
        effort = c.lenient(.effort, .medium)
        maxTokens = c.lenient(.maxTokens, nil)
        exclude = c.lenient(.exclude, false)
        auto = c.lenient(.auto, nil)
        // Max is written as Extra high with a mark beside it, for the same reason as Auto: the web
        // app and builds before 2.0.9 read Extra high, the most they know, not a word they don't.
        if effort == .xhigh, c.lenient(.most, false) { effort = .max }
    }

    private enum CodingKeys: String, CodingKey { case mode, effort, maxTokens, exclude, auto, most }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encodeIfPresent(effort == .max ? .xhigh : effort, forKey: .effort)
        try c.encodeIfPresent(maxTokens, forKey: .maxTokens)
        try c.encode(exclude, forKey: .exclude)
        try c.encodeIfPresent(auto, forKey: .auto)
        if effort == .max { try c.encode(true, forKey: .most) }
    }

    /// Nothing is asked of the model about thinking (see `auto`).
    var isAuto: Bool { auto == true }
}

nonisolated struct ProviderSettings: Codable, Hashable, Sendable {
    var sort: String?
    var order: [String]?
    var ignore: [String]?
    var allowFallbacks: Bool
    var requireParameters: Bool
    var denyDataCollection: Bool

    init(sort: String? = nil, allowFallbacks: Bool = true, requireParameters: Bool = true, denyDataCollection: Bool = false) {
        self.sort = sort; self.allowFallbacks = allowFallbacks; self.requireParameters = requireParameters; self.denyDataCollection = denyDataCollection
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sort = c.lenient(.sort, nil)
        order = c.lenient(.order, nil)
        ignore = c.lenient(.ignore, nil)
        allowFallbacks = c.lenient(.allowFallbacks, true)
        requireParameters = c.lenient(.requireParameters, true)
        denyDataCollection = c.lenient(.denyDataCollection, false)
    }
}

nonisolated struct WebSearchSettings: Codable, Hashable, Sendable {
    var enabled: Bool
    var maxResults: Int

    init(enabled: Bool = false, maxResults: Int = 5) { self.enabled = enabled; self.maxResults = maxResults }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.lenient(.enabled, false)
        maxResults = c.lenient(.maxResults, 5)
    }
}

/// How long a Claude model keeps a cached conversation. Saving it for an hour costs twice the usual
/// input price, for five minutes 25% over it; reading it back is the same either way.
nonisolated enum CacheLength: String, Codable, Hashable, Sendable {
    case fiveMinutes = "5m"
    case hour = "1h"
}

/// Every field is optional so the same type serves as both the global settings and a partial per-chat override.
nonisolated struct GenerationSettings: Codable, Hashable, Sendable {
    var temperature: Double?
    var topP: Double?
    var topK: Double?
    var frequencyPenalty: Double?
    var presencePenalty: Double?
    var repetitionPenalty: Double?
    var minP: Double?
    var topA: Double?
    var seed: Int?
    var maxTokens: Int?
    var stop: [String]?
    var stream: Bool?
    var reasoning: ReasoningSettings?
    var provider: ProviderSettings?
    var webSearch: WebSearchSettings?
    var transforms: [String]?
    var fallbackModels: [String]?
    /// iOS only: ask Claude models to cache the conversation between replies (see `RequestBuilder`).
    var promptCache: Bool?
    /// With `promptCache` on, how long the cache lasts: five minutes (also when nil) or an hour.
    /// Set and inherited together with `promptCache`, as one choice.
    var promptCacheLength: CacheLength?

    init() {}

    static let defaults: GenerationSettings = {
        var g = GenerationSettings()
        g.stream = true
        g.reasoning = ReasoningSettings()
        g.provider = ProviderSettings()
        g.webSearch = WebSearchSettings()
        g.transforms = []
        g.fallbackModels = []
        return g
    }()

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        temperature = c.lenient(.temperature, nil)
        topP = c.lenient(.topP, nil)
        topK = c.lenient(.topK, nil)
        frequencyPenalty = c.lenient(.frequencyPenalty, nil)
        presencePenalty = c.lenient(.presencePenalty, nil)
        repetitionPenalty = c.lenient(.repetitionPenalty, nil)
        minP = c.lenient(.minP, nil)
        topA = c.lenient(.topA, nil)
        seed = c.lenient(.seed, nil)
        maxTokens = c.lenient(.maxTokens, nil)
        stop = c.lenient(.stop, nil)
        stream = c.lenient(.stream, nil)
        reasoning = c.lenient(.reasoning, nil)
        provider = c.lenient(.provider, nil)
        webSearch = c.lenient(.webSearch, nil)
        transforms = c.lenient(.transforms, nil)
        fallbackModels = c.lenient(.fallbackModels, nil)
        promptCache = c.lenient(.promptCache, nil)
        promptCacheLength = c.lenient(.promptCacheLength, nil)
    }

    /// Overlay: fields set in `override` win; everything else comes from `self`.
    func merged(with override: GenerationSettings?) -> GenerationSettings {
        guard let o = override else { return self }
        var out = self
        if let v = o.temperature { out.temperature = v }
        if let v = o.topP { out.topP = v }
        if let v = o.topK { out.topK = v }
        if let v = o.frequencyPenalty { out.frequencyPenalty = v }
        if let v = o.presencePenalty { out.presencePenalty = v }
        if let v = o.repetitionPenalty { out.repetitionPenalty = v }
        if let v = o.minP { out.minP = v }
        if let v = o.topA { out.topA = v }
        if let v = o.seed { out.seed = v }
        if let v = o.maxTokens { out.maxTokens = v }
        if let v = o.stop { out.stop = v }
        if let v = o.stream { out.stream = v }
        if let v = o.reasoning { out.reasoning = v }
        if let v = o.provider { out.provider = v }
        if let v = o.webSearch { out.webSearch = v }
        if let v = o.transforms { out.transforms = v }
        if let v = o.fallbackModels { out.fallbackModels = v }
        if let v = o.promptCache {
            out.promptCache = v
            out.promptCacheLength = o.promptCacheLength
        }
        return out
    }
}

// MARK: - App settings

nonisolated enum ThemeChoice: String, Codable, CaseIterable, Hashable, Sendable { case dark, light, system }
nonisolated enum ReadingFace: String, Codable, CaseIterable, Hashable, Sendable { case serif, sans }
/// The app's typeface for titles, names and headings (and, by default, replies). iOS only, so
/// backups from the web app simply leave it at the default.
nonisolated enum Typeface: String, Codable, CaseIterable, Hashable, Sendable {
    case geist, allo, newYork, sfPro

    /// Allo took SF Pro Rounded's place in 1.5.2, as the friendly choice, so a stored Rounded
    /// carries on as Allo rather than falling back to the default.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let face = raw == "sfRounded" ? .allo : Typeface(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown typeface \(raw)"))
        }
        self = face
    }
}
/// Which cut of Geist titles are set in, when the typeface is Geist. iOS only.
nonisolated enum GeistStyle: String, Codable, CaseIterable, Hashable, Sendable { case sans, serif, mono, pixel }
/// The app's colours. iOS only; backups from the web app leave it at Quire.
nonisolated enum AppTheme: String, Codable, CaseIterable, Hashable, Sendable { case quire, velvet, amethyst, pitch }

nonisolated struct MemorySettings: Codable, Hashable, Sendable {
    var enabled: Bool
    var autoExtract: Bool
    var extractionModelId: String
    var maxInjectedChars: Int

    init(enabled: Bool = true, autoExtract: Bool = true, extractionModelId: String = DefaultModels.extraction.id, maxInjectedChars: Int = 2000) {
        self.enabled = enabled; self.autoExtract = autoExtract; self.extractionModelId = extractionModelId; self.maxInjectedChars = maxInjectedChars
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.lenient(.enabled, true)
        autoExtract = c.lenient(.autoExtract, true)
        extractionModelId = c.lenient(.extractionModelId, DefaultModels.extraction.id)
        maxInjectedChars = c.lenient(.maxInjectedChars, 2000)
    }
}

nonisolated struct UISettings: Codable, Hashable, Sendable {
    var theme: ThemeChoice
    var fontScale: Double
    var density: String
    var readingFace: ReadingFace
    var typeface: Typeface
    var colorTheme: AppTheme
    var showReasoningByDefault: Bool
    var showCosts: Bool
    var sendOnEnter: Bool
    var hapticsEnabled: Bool
    /// How strongly a reply's running text is inked, from 0.6 (soft) to 1 (as strong as bold).
    var textStrength: Double
    /// iOS only: the context ring in the chat's bar.
    var showContext: Bool
    /// iOS only: the cut of Geist, when the typeface is Geist.
    var geistStyle: GeistStyle
    /// iOS only: each source's icon beside its name, in links and the sources list.
    var siteIcons: Bool
    /// iOS only: a notification when a reply finishes while Quire is in the background.
    var notifyReplies: Bool
    /// iOS only: the last few models you've used, listed in the model window above the message box.
    var recentModels: Bool

    static let defaultTextStrength = 0.86

    init() {
        theme = .dark; fontScale = 1; density = "comfortable"; readingFace = .sans; typeface = .geist; colorTheme = .quire
        showReasoningByDefault = false; showCosts = true; sendOnEnter = true; hapticsEnabled = true
        textStrength = Self.defaultTextStrength
        showContext = false
        geistStyle = .sans
        siteIcons = true
        notifyReplies = false
        recentModels = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = c.lenient(.theme, .dark)
        fontScale = c.lenient(.fontScale, 1)
        density = c.lenient(.density, "comfortable")
        readingFace = c.lenient(.readingFace, .sans)
        typeface = c.lenient(.typeface, .geist)
        colorTheme = c.lenient(.colorTheme, .quire)
        showReasoningByDefault = c.lenient(.showReasoningByDefault, false)
        showCosts = c.lenient(.showCosts, true)
        sendOnEnter = c.lenient(.sendOnEnter, true)
        hapticsEnabled = c.lenient(.hapticsEnabled, true)
        textStrength = min(1, max(0.6, c.lenient(.textStrength, Self.defaultTextStrength)))
        showContext = c.lenient(.showContext, false)
        geistStyle = c.lenient(.geistStyle, .sans)
        siteIcons = c.lenient(.siteIcons, true)
        notifyReplies = c.lenient(.notifyReplies, false)
        recentModels = c.lenient(.recentModels, false)
    }
}

nonisolated struct RateLimit: Codable, Hashable, Sendable {
    var requests: Int
    var interval: String
}

nonisolated struct KeyMeta: Codable, Hashable, Sendable {
    var label: String
    var usage: Double
    var limit: Double?
    var limitRemaining: Double?
    var isFreeTier: Bool
    var rateLimit: RateLimit?
    var fetchedAt: Double
}

nonisolated struct AppSettings: Codable, Hashable, Sendable {
    /// Only populated inside a backup bundle. At rest the key lives in the Keychain, never in this file.
    var apiKey: String?
    var proxyBaseUrl: String?
    var defaultModelId: String
    var globalSettings: GenerationSettings
    var globalSystemPrompt: String
    var memory: MemorySettings
    var ui: UISettings
    var lastSyncedModelsAt: Double
    var favouriteModelIds: [String]
    var recentModelIds: [String]
    var lastChatId: String?
    var lastExportAt: Double?
    var messagesSinceExport: Int?
    var keyMeta: KeyMeta?
    var seenModelIds: [String]?
    /// iOS only: when the backup reminder was last put off.
    var exportNudgeSnoozedUntil: Double?
    /// iOS only: how new chats get their names (nil is Smart).
    var chatTitles: ChatTitleMode?
    /// iOS only: the one-time move off the web app's old default models has been made, so those
    /// ids are from then on a choice like any other and are left alone.
    var modelDefaultsSettled: Bool?

    init() {
        defaultModelId = DefaultModels.chat.id
        globalSettings = .defaults
        globalSystemPrompt = ""
        memory = MemorySettings()
        ui = UISettings()
        lastSyncedModelsAt = 0
        favouriteModelIds = []
        recentModelIds = []
        lastExportAt = 0
        messagesSinceExport = 0
        seenModelIds = []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = c.lenient(.apiKey, nil)
        proxyBaseUrl = c.lenient(.proxyBaseUrl, nil)
        defaultModelId = c.lenient(.defaultModelId, DefaultModels.chat.id)
        globalSettings = GenerationSettings.defaults.merged(with: c.lenient(.globalSettings, nil))
        globalSystemPrompt = c.lenient(.globalSystemPrompt, "")
        memory = c.lenient(.memory, MemorySettings())
        ui = c.lenient(.ui, UISettings())
        lastSyncedModelsAt = c.lenient(.lastSyncedModelsAt, 0)
        favouriteModelIds = c.lenient(.favouriteModelIds, [])
        recentModelIds = c.lenient(.recentModelIds, [])
        lastChatId = c.lenient(.lastChatId, nil)
        lastExportAt = c.lenient(.lastExportAt, 0)
        messagesSinceExport = c.lenient(.messagesSinceExport, 0)
        keyMeta = c.lenient(.keyMeta, nil)
        seenModelIds = c.lenient(.seenModelIds, [])
        modelDefaultsSettled = c.lenient(.modelDefaultsSettled, nil)
        exportNudgeSnoozedUntil = c.lenient(.exportNudgeSnoozedUntil, nil)
        chatTitles = c.lenient(.chatTitles, nil)
    }
}

/// How a new chat gets its name.
nonisolated enum ChatTitleMode: String, Codable, CaseIterable, Hashable, Sendable {
    /// A short title written by the titles model, right after the first message is sent.
    case smart
    /// The opening message itself, trimmed.
    case firstMessage
    /// Stays "New chat" until renamed.
    case off

    var label: String {
        switch self {
        case .smart: "Smart"
        case .firstMessage: "First message"
        case .off: "Off"
        }
    }
}

// MARK: - Model catalogue (normalised from OpenRouter's /models)

nonisolated struct ModelPricing: Codable, Hashable, Sendable {
    var prompt: String
    var completion: String
    var request: String
    var image: String
    var webSearch: String
    var internalReasoning: String
    var cacheRead: String?
    var cacheWrite: String?
}

nonisolated struct ORModel: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var canonicalSlug: String
    var name: String
    var created: Double
    var description: String
    var contextLength: Int
    var inputModalities: [String]
    var outputModalities: [String]
    var pricing: ModelPricing
    var maxCompletionTokens: Int?
    var isModerated: Bool
    var supportedParameters: [String]
    var tokenizer: String?
    var topContextLength: Int?
    /// Whether OpenRouter says the model's thinking can't be turned off (a request that asks is
    /// refused). Nil where it says nothing, and in a catalogue saved before 1.8.5.
    var reasoningMandatory: Bool? = nil
    /// The thinking levels the model takes, as OpenRouter lists them. Empty where it lists none, so
    /// the model only thinks or doesn't; nil in a catalogue saved before 2.0.9.
    var reasoningEfforts: [String]? = nil
    /// The level the model thinks at when it isn't asked for one, where OpenRouter says.
    var reasoningDefaultEffort: String? = nil
    /// Whether the model thinks when nothing is asked, where OpenRouter says.
    var reasoningDefaultOn: Bool? = nil
    /// Whether the model takes a thinking budget in tokens.
    var reasoningTakesBudget: Bool? = nil

    var provider: String { id.split(separator: "/", maxSplits: 1).first.map(String.init) ?? "" }
    var shortName: String {
        if let r = name.range(of: ": ") { return String(name[r.upperBound...]) }
        return name
    }
    var acceptsImages: Bool { inputModalities.contains("image") }
    var acceptsFiles: Bool { inputModalities.contains("file") }
    var supportsReasoning: Bool { supportedParameters.contains("reasoning") || supportedParameters.contains("include_reasoning") }
    var isFree: Bool { Pricing.parse(pricing.prompt) == 0 && Pricing.parse(pricing.completion) == 0 }
    var supportsTools: Bool { supportedParameters.contains("tools") }
    var supportsStructured: Bool { supportedParameters.contains("structured_outputs") || supportedParameters.contains("response_format") }

    nonisolated enum PriceBand: String, Sendable { case free, cheap, mid, premium }

    /// The PWA's bands, by price per million tokens.
    var priceBand: PriceBand {
        let c = Pricing.parse(pricing.completion) * 1_000_000
        let p = Pricing.parse(pricing.prompt) * 1_000_000
        if c == 0 && p == 0 { return .free }
        if c <= 1.5 && p <= 0.5 { return .cheap }
        if c <= 12 && p <= 4 { return .mid }
        return .premium
    }
}

nonisolated struct Catalogue: Codable, Sendable {
    var fetchedAt: Double
    var models: [ORModel]
}

nonisolated struct DayCost: Codable, Hashable, Sendable {
    var day: String
    var costUsd: Double
    var messages: Int

    init(day: String, costUsd: Double, messages: Int) { self.day = day; self.costUsd = costUsd; self.messages = messages }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.lenient(.day, "")
        costUsd = c.lenient(.costUsd, 0)
        messages = c.lenient(.messages, 0)
    }
}

// MARK: - Default models

/// The user's requested defaults, as hints: a best-guess id plus a name pattern. The catalogue
/// reconciles them after every load, so a wrong guess resolves to the newest matching model.
nonisolated struct ModelHint: Sendable {
    let id: String
    let pattern: String
    let previous: [String]
}

nonisolated enum DefaultModels {
    static let chat = ModelHint(id: "deepseek/deepseek-v4-flash-0731", pattern: "deepseek.*v4.*flash", previous: ["anthropic/claude-sonnet-4"])
    static let extraction = ModelHint(id: "z-ai/glm-5.3-flash", pattern: "glm.*5\\.3.*flash", previous: ["openai/gpt-4o-mini"])
}

// MARK: - Personas, memory, folders

/// A saved system prompt, optionally with its own model and partial generation settings.
/// The PWA calls these presets in code and personas in the interface.
nonisolated struct Preset: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var systemPrompt: String
    var modelId: String?
    var settings: GenerationSettings
    var icon: String?
    var createdAt: Double

    init(id: String = newID(), name: String = "", systemPrompt: String = "", modelId: String? = nil,
         settings: GenerationSettings = GenerationSettings(), icon: String? = nil, createdAt: Double = nowMs()) {
        self.id = id; self.name = name; self.systemPrompt = systemPrompt; self.modelId = modelId
        self.settings = settings; self.icon = icon; self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id, newID())
        name = c.lenient(.name, "Persona")
        systemPrompt = c.lenient(.systemPrompt, "")
        modelId = c.lenient(.modelId, nil)
        settings = c.lenient(.settings, GenerationSettings())
        icon = c.lenient(.icon, nil)
        createdAt = c.lenient(.createdAt, nowMs())
    }
}

nonisolated enum MemoryCategory: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case identity, preference, project, relationship, context
    var id: String { rawValue }
    var title: String {
        switch self {
        case .identity: "Identity"
        case .preference: "Preferences"
        case .project: "Projects"
        case .relationship: "Relationships"
        case .context: "Context"
        }
    }
    var singular: String {
        switch self {
        case .identity: "Identity"
        case .preference: "Preference"
        case .project: "Project"
        case .relationship: "Relationship"
        case .context: "Context"
        }
    }
    var symbol: String {
        switch self {
        case .identity: "person.text.rectangle"
        case .preference: "heart.text.square"
        case .project: "hammer"
        case .relationship: "person.2"
        case .context: "globe.desk"
        }
    }
}

nonisolated struct MemoryEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var category: MemoryCategory
    var createdAt: Double
    var updatedAt: Double
    var sourceChatId: String?
    var sourceMessageId: String?
    var pinned: Bool
    var disabled: Bool

    init(id: String = newID(), text: String, category: MemoryCategory, sourceChatId: String? = nil, sourceMessageId: String? = nil) {
        let now = nowMs()
        self.id = id; self.text = text; self.category = category; self.createdAt = now; self.updatedAt = now
        self.sourceChatId = sourceChatId; self.sourceMessageId = sourceMessageId; self.pinned = false; self.disabled = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id, newID())
        text = c.lenient(.text, "")
        category = c.lenient(.category, .context)
        createdAt = c.lenient(.createdAt, nowMs())
        updatedAt = c.lenient(.updatedAt, createdAt)
        sourceChatId = c.lenient(.sourceChatId, nil)
        sourceMessageId = c.lenient(.sourceMessageId, nil)
        pinned = c.lenient(.pinned, false)
        disabled = c.lenient(.disabled, false)
    }
}

/// A project: a home for related chats, optionally with instructions every chat in it follows.
/// Stored as a folder, the web app's word, so backups round-trip both ways: the iOS fields are
/// optional, and a web-app folder arrives as a plain project without instructions.
nonisolated struct Folder: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var createdAt: Double
    var order: Int
    var collapsed: Bool?
    /// SF Symbol on the project's tile.
    var symbol: String?
    /// A `ProjectTint` name.
    var tint: String?
    /// Followed by every chat in the project, after the usual system prompt. Empty means none.
    var instructions: String?
    /// The model new chats in the project start with; nil means the app default.
    var modelId: String?

    init(id: String = newID(), name: String, order: Int) {
        self.id = id; self.name = name; self.createdAt = nowMs(); self.order = order
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id, newID())
        name = c.lenient(.name, "Project")
        createdAt = c.lenient(.createdAt, nowMs())
        order = c.lenient(.order, 0)
        collapsed = c.lenient(.collapsed, nil)
        symbol = c.lenient(.symbol, nil)
        tint = c.lenient(.tint, nil)
        instructions = c.lenient(.instructions, nil)
        modelId = c.lenient(.modelId, nil)
    }

    nonisolated var symbolName: String { symbol ?? "folder.fill" }
    nonisolated var trimmedInstructions: String { (instructions ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    nonisolated var hasInstructions: Bool { !trimmedInstructions.isEmpty }
}

/// What the interface calls them.
typealias Project = Folder

extension GenerationSettings {
    /// True when nothing is set, so an override struct can be dropped entirely.
    nonisolated var isEmpty: Bool { self == GenerationSettings() }

    /// How many fields are set, for "Reset 3" buttons.
    nonisolated var setCount: Int {
        var n = 0
        if temperature != nil { n += 1 }
        if topP != nil { n += 1 }
        if topK != nil { n += 1 }
        if frequencyPenalty != nil { n += 1 }
        if presencePenalty != nil { n += 1 }
        if repetitionPenalty != nil { n += 1 }
        if minP != nil { n += 1 }
        if topA != nil { n += 1 }
        if seed != nil { n += 1 }
        if maxTokens != nil { n += 1 }
        if stop != nil { n += 1 }
        if stream != nil { n += 1 }
        if reasoning != nil { n += 1 }
        if provider != nil { n += 1 }
        if webSearch != nil { n += 1 }
        if transforms != nil { n += 1 }
        if fallbackModels != nil { n += 1 }
        if promptCache != nil { n += 1 }
        return n
    }
}

