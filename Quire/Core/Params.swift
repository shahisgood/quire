import Foundation

/// How a model can be asked to think, from what OpenRouter's catalogue says of it: whether thinking
/// can be turned off, the levels it takes, and whether it takes a budget. The settings and the
/// message box offer these and nothing else, and what they show is what a request asks for.
nonisolated struct ReasoningStyle: Sendable {
    /// Thinking can be turned off. A model that always thinks turns such a request away, so Off
    /// asks it for its lowest level instead.
    var canDisable = true
    /// The levels it takes, lowest first, without None, which is Off. Empty for a model that only
    /// thinks or doesn't.
    var efforts: [ReasoningEffort] = []
    /// What a budget starts at; nil for a model that doesn't take one.
    var budget: Int? = nil
    /// The level it thinks at when nothing is asked, and whether it thinks at all then, where known.
    var ownEffort: ReasoningEffort? = nil
    var ownOn: Bool? = nil

    static func detect(_ model: ORModel?) -> ReasoningStyle {
        var style = ReasoningStyle()
        guard let model else {
            style.efforts = everyday
            return style
        }
        style.canDisable = model.reasoningMandatory != true
        if let listed = model.reasoningEfforts {
            style.efforts = ReasoningEffort.allCases.filter { $0 != .none && listed.contains($0.rawValue) }
        } else {
            // A catalogue saved before 2.0.9, in the moments before it's fetched again: the three
            // levels nearly every model takes.
            style.efforts = everyday
        }
        if model.reasoningTakesBudget == true { style.budget = 8000 }
        style.ownOn = style.canDisable ? model.reasoningDefaultOn : true
        style.ownEffort = model.reasoningDefaultEffort.flatMap(ReasoningEffort.init(rawValue:)).flatMap { $0 == .none ? nil : $0 }
        if model.reasoningDefaultEffort == "none" { style.ownOn = false }
        return style
    }

    private static let everyday: [ReasoningEffort] = [.low, .medium, .high]

    /// How a chat's setting comes out on this model.
    nonisolated enum Choice: Equatable, Sendable {
        /// Nothing asked.
        case auto
        case off
        /// Thinking, on a model with no levels to choose from.
        case on
        case level(ReasoningEffort)
        case budget(Int)
    }

    /// The setting as this model takes it. A level it lacks (kept from another model, say) becomes
    /// the nearest it has at or above, or its highest; Off is its lowest where it always thinks; a
    /// budget goes to a model that takes none at the level kept with it.
    func choice(_ r: ReasoningSettings) -> Choice {
        if r.isAuto { return .auto }
        switch r.mode {
        case .off:
            return least
        case .budget:
            if let budget { return .budget(max(1, r.maxTokens ?? budget)) }
            return level(r.effort ?? .medium)
        case .effort:
            return level(r.effort ?? .medium)
        }
    }

    private var least: Choice {
        if canDisable { return .off }
        return efforts.first.map(Choice.level) ?? .on
    }

    private func level(_ e: ReasoningEffort) -> Choice {
        if e == .none { return least }
        guard let highest = efforts.last else { return .on }
        return .level(efforts.first { $0 >= e } ?? highest)
    }
}

nonisolated extension ReasoningEffort: Comparable {
    static func < (a: ReasoningEffort, b: ReasoningEffort) -> Bool {
        (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0)
    }
}

nonisolated enum RequestBuilder {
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

    /// A Claude model, by id, including OpenRouter's `~anthropic/…-latest` aliases.
    static func isClaude(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.hasPrefix("anthropic/") || id.hasPrefix("~anthropic/")
    }

    static func supports(_ model: ORModel?, _ api: String) -> Bool {
        guard let model else { return true }   // unknown model: send everything
        return model.supportedParameters.contains(api)
    }

    /// For quick background calls (titles, memory): no thinking where it can be turned off,
    /// otherwise the least the model allows, kept out of the answer. Nil for models that don't think.
    static func quietReasoning(for model: ORModel?) -> JSONValue? {
        reasoningPayload(ReasoningSettings(mode: .off, exclude: true), model: model)
    }

    static func reasoningPayload(_ r: ReasoningSettings?, model: ORModel?) -> JSONValue? {
        guard let r, let model, model.supportsReasoning else { return nil }
        var p: [String: JSONValue] = [:]
        switch ReasoningStyle.detect(model).choice(r) {
        // Auto asks for nothing, so the model thinks as its maker set it up: on or off, and as
        // hard as it likes. Only hiding the trace is still asked for.
        case .auto: break
        case .off: return ["enabled": false]
        case .on: p["enabled"] = true
        case .level(let e): p["effort"] = .string(e.rawValue)
        case .budget(let n): p["max_tokens"] = .int(n)
        }
        if r.exclude { p["exclude"] = true }
        return p.isEmpty ? nil : .object(p)
    }

    /// Whether a request to this model asks for the conversation to be cached: a Claude model,
    /// with Cache the conversation on.
    static func caches(modelId: String, settings s: GenerationSettings) -> Bool {
        s.promptCache == true && isClaude(modelId)
    }

    /// The OpenRouter request body. Only parameters the model reports as supported are sent.
    /// `session` names the conversation (a chat's id) so OpenRouter keeps sending its turns to the
    /// same provider, where the start of it is likely still in that provider's cache: OpenAI,
    /// DeepSeek, Gemini and others cache on their own, and read cached tokens back at a fraction
    /// of the price. It changes nothing else about the request.
    static func body(modelId: String, model: ORModel?, settings s: GenerationSettings, messages: [JSONValue],
                     session: String? = nil) -> [String: JSONValue] {
        var body: [String: JSONValue] = ["model": .string(modelId), "messages": .array(messages), "usage": ["include": true]]
        if let session, !session.isEmpty { body["session_id"] = .string(String(session.prefix(256))) }
        // Claude models cache only when asked. Asked, each reply writes the conversation so far to
        // the cache and the next reply reads it back for a small part of the input price (the
        // model's own cache price). For five minutes the write costs 25% over the usual price,
        // for an hour twice it; a read starts the time again. So it's a choice (Routing → Cache
        // the conversation: off, 5 minutes or 1 hour), off unless turned on.
        if caches(modelId: modelId, settings: s) {
            var cache: [String: JSONValue] = ["type": "ephemeral"]
            if s.promptCacheLength == .hour { cache["ttl"] = "1h" }
            body["cache_control"] = .object(cache)
        }

        func put(_ api: String, _ v: Double?) {
            if let v, v.isFinite, supports(model, api) { body[api] = .double(v) }
        }
        put("temperature", s.temperature)
        put("top_p", s.topP)
        put("top_k", s.topK)
        put("frequency_penalty", s.frequencyPenalty)
        put("presence_penalty", s.presencePenalty)
        put("repetition_penalty", s.repetitionPenalty)
        put("min_p", s.minP)
        put("top_a", s.topA)
        if let seed = s.seed, supports(model, "seed") { body["seed"] = .int(seed) }
        if var mt = s.maxTokens, supports(model, "max_tokens") {
            if let cap = model?.maxCompletionTokens, cap > 0 { mt = min(mt, cap) }
            body["max_tokens"] = .int(mt)
        }
        if let stop = s.stop?.filter({ !$0.isEmpty }), !stop.isEmpty, supports(model, "stop") {
            body["stop"] = .array(stop.prefix(4).map { .string($0) })
        }
        if let r = reasoningPayload(s.reasoning, model: model) { body["reasoning"] = r }
        if let p = provider(s.provider) { body["provider"] = p }
        if let w = s.webSearch, w.enabled {
            let results = JSONValue.int(min(10, max(1, w.maxResults)))
            if supports(model, "tools") {
                // The model searches when it thinks it needs to, and may search again to follow
                // something up. Each search is billed, so there's a limit to how many a reply makes.
                body["tools"] = [["type": "openrouter:web_search", "parameters": ["max_results": results, "max_uses": 5]]]
            } else {
                // A model that can't call tools has no way to ask for a search. OpenRouter's older
                // plugin, which searches once before every reply, is the only one it can use.
                body["plugins"] = [["id": "web", "max_results": results]]
            }
        }
        if let t = s.transforms, !t.isEmpty { body["transforms"] = .array(t.map { .string($0) }) }
        if let f = s.fallbackModels, !f.isEmpty {
            body["models"] = .array(([modelId] + f.filter { $0 != modelId }).map { .string($0) })
        }
        // A model that can draw only does when asked for images as well as text.
        if model?.outputModalities.contains("image") == true {
            body["modalities"] = .array([.string("image"), .string("text")])
        }
        return body
    }

    /// The routing preferences as OpenRouter takes them. Shared by every request Quire makes (a
    /// reply, and also the small calls that name a chat or look for facts to remember), so "deny
    /// data collection" and "ignore these providers" hold for all of them, not replies alone.
    static func provider(_ p: ProviderSettings?) -> JSONValue? {
        guard let p else { return nil }
        var o: [String: JSONValue] = ["allow_fallbacks": .bool(p.allowFallbacks), "require_parameters": .bool(p.requireParameters)]
        if let sort = p.sort, !sort.isEmpty { o["sort"] = .string(sort) }
        if let order = p.order, !order.isEmpty { o["order"] = .array(order.map { .string($0) }) }
        if let ignore = p.ignore, !ignore.isEmpty { o["ignore"] = .array(ignore.map { .string($0) }) }
        if p.denyDataCollection { o["data_collection"] = "deny" }
        return .object(o)
    }
}

/// Precise / Balanced / Creative, as in the PWA. A preset sets four sampling values; anything else
/// the user changes afterwards shows as "Custom".
nonisolated struct SamplingPreset: Identifiable, Sendable {
    let name: String
    let temperature: Double
    let topP: Double
    let frequencyPenalty: Double
    let presencePenalty: Double
    var id: String { name }

    static let all: [SamplingPreset] = [
        SamplingPreset(name: "Precise", temperature: 0.2, topP: 0.9, frequencyPenalty: 0, presencePenalty: 0),
        SamplingPreset(name: "Balanced", temperature: 0.7, topP: 1, frequencyPenalty: 0, presencePenalty: 0),
        SamplingPreset(name: "Creative", temperature: 1.1, topP: 1, frequencyPenalty: 0.2, presencePenalty: 0.3),
    ]

    /// Unset values count as the provider defaults (1, 1, 0, 0).
    func matches(_ s: GenerationSettings) -> Bool {
        func eq(_ a: Double?, _ fallback: Double, _ b: Double) -> Bool { abs((a ?? fallback) - b) < 1e-6 }
        return eq(s.temperature, 1, temperature) && eq(s.topP, 1, topP)
            && eq(s.frequencyPenalty, 0, frequencyPenalty) && eq(s.presencePenalty, 0, presencePenalty)
    }

    func apply(to s: inout GenerationSettings) {
        s.temperature = temperature
        s.topP = topP
        s.frequencyPenalty = frequencyPenalty
        s.presencePenalty = presencePenalty
    }
}
