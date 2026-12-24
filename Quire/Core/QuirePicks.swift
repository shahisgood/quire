import Foundation

/// Quire's picks for a new install, which first-launch setup sets out on one card for you to keep
/// or change: the main model, a few favourites, a small model for titles and memory, Auto
/// thinking, memory on, and the phone's own light or dark. They're applied as setup first opens on
/// an empty Quire, so the card shows them as they are, and changing one there is changing a setting.
nonisolated enum QuirePicks {
    /// DeepSeek's newest Flash: quick and cheap, and it can see images.
    static let chat = ModelHint(id: "deepseek/deepseek-v4.1-flash-1214", pattern: "deepseek.*v4.*flash", previous: [])
    /// Names chats and notes what's worth remembering, where small and cheap is best.
    static let small = ModelHint(id: "inclusionai/ling-3.1-flash", pattern: "^inclusionai/ling-[0-9.]+-flash$", previous: [])
    /// Beside the main model, one each from Anthropic, OpenAI, Google and Z.ai, a tap away in the
    /// message box's model window.
    static let favourites = ["anthropic/claude-opus-5.5", "openai/gpt-6.3-astra", "google/gemini-4-hydrogen", "z-ai/glm-5.4"]

    static func apply(to s: inout AppSettings) {
        s.defaultModelId = chat.id
        s.memory.extractionModelId = small.id
        s.memory.enabled = true
        s.favouriteModelIds = [chat.id] + favourites
        s.globalSettings.reasoning = ReasoningSettings(auto: true)
        s.chatTitles = nil
        s.ui.theme = .system
    }

    /// Once the catalogue is in: a pick it no longer lists gives way to the newest model matching
    /// its hint, and a favourite pick it no longer lists is let go. Only the picks are looked at,
    /// since a model you chose yourself came from the catalogue.
    static func reconcile(_ s: inout AppSettings, with models: [ORModel]) {
        guard !models.isEmpty else { return }
        let known = Set(models.map(\.id))
        func settled(_ id: String, _ hint: ModelHint) -> String {
            guard id == hint.id, !known.contains(id) else { return id }
            return resolve(hint, in: models) ?? id
        }
        let main = settled(s.defaultModelId, chat)
        if main != s.defaultModelId { s.defaultModelId = main }
        let titles = settled(s.memory.extractionModelId, small)
        if titles != s.memory.extractionModelId { s.memory.extractionModelId = titles }
        let picks = Set([chat.id] + favourites)
        var seen = Set<String>()
        let favs = s.favouriteModelIds
            .map { settled($0, chat) }
            .filter { (!picks.contains($0) || known.contains($0)) && seen.insert($0).inserted }
        if favs != s.favouriteModelIds { s.favouriteModelIds = favs }
    }

    /// The hint's own model if the catalogue has it, otherwise the newest whose name or id
    /// matches its pattern, as the default models are found. Never a variant (`:batch`, `:free`)
    /// or an alias (`~…-latest`), which aren't models of their own.
    static func resolve(_ hint: ModelHint, in models: [ORModel]) -> String? {
        if models.contains(where: { $0.id == hint.id }) { return hint.id }
        return models
            .filter { !$0.id.contains(":") && !$0.id.hasPrefix("~") }
            .filter { $0.name.range(of: hint.pattern, options: [.regularExpression, .caseInsensitive]) != nil
                || $0.id.range(of: hint.pattern, options: [.regularExpression, .caseInsensitive]) != nil }
            .max(by: { $0.created < $1.created })?.id
    }
}

/// Where first-launch setup stands on this iPhone. Kept out of settings, as where you left off
/// is, so a backup never carries it and replacing everything from one doesn't undo it.
nonisolated enum SetupRecord {
    enum Stage: String { case started, done }

    /// What a launch does about setup.
    enum Decision: Equatable {
        /// Setup is done, or this launch has nothing to decide.
        case none
        /// A Quire already in use from before setup existed: it's marked done, so taking its key
        /// away later never brings setup back.
        case markDone
        /// An empty Quire, or one whose setup was left part way: setup opens, with Quire's picks applied first unless they already were.
        case open(seed: Bool)
    }

    private static let key = "quire.setup"

    static var stage: Stage? {
        UserDefaults.standard.string(forKey: key).flatMap(Stage.init(rawValue:))
    }

    static func set(_ stage: Stage?) {
        if let stage { UserDefaults.standard.set(stage.rawValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// Setup opens by itself only on a Quire with nothing in it. A key alone doesn't say it has been
    /// in use: iOS keeps the Keychain when an app is deleted, so Quire deleted and installed again
    /// finds its old key and nothing else. A settings file beside the key does say so, since every
    /// build has written one and deleting the app takes it.
    static func decide(stage: Stage?, hasKey: Bool, hasChats: Bool, hasSettings: Bool) -> Decision {
        if stage == .done { return .none }
        if hasChats { return .markDone }
        if stage == .started { return .open(seed: false) }
        return hasKey && hasSettings ? .markDone : .open(seed: true)
    }
}
