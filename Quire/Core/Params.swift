import Foundation

/// Which reasoning controls to show for a model.
/// The levels and budgets come from a curated table keyed on the model id: OpenRouter maps a level
/// the provider lacks to the nearest one it has, so a wrong guess there degrades to "close enough"
/// rather than an error. Where OpenRouter's catalogue says a model always thinks and the table
/// doesn't know it, the catalogue wins, because asking such a model not to think is refused
/// outright. Edit the table freely as families change (ported from the PWA's
/// `detectReasoningStyle`, June 2026 knowledge).
nonisolated struct ReasoningStyle: Sendable {
    var defaultMode: ReasoningSettings.Mode
    var canDisable: Bool
    var efforts: [ReasoningEffort]
    var defaultBudget: Int
    var note: String
    /// The model turns away a request not to think, so every setting is sent as one of its levels,
    /// Off as the lowest. The table's older always-thinking families (GPT-5, the o-series, R1, Grok)
    /// accept a request with no reasoning settings and keep their own level, so Off still sends
    /// nothing to them, as it always has.
    var refusesOff = false

    static func detect(_ model: ORModel?) -> ReasoningStyle {
        var style = fromTable(model)
        if model?.reasoningMandatory == true, style.canDisable {
            style.canDisable = false
            style.refusesOff = true
            style.note = "OpenRouter lists this model as always thinking, so Off runs it at its lowest level. " + style.note
        }
        // A Claude model that always thinks takes no thinking budget: OpenRouter doesn't pass one on.
        if style.refusesOff, RequestBuilder.isClaude(model?.id) { style.defaultBudget = 0 }
        return style
    }

    /// For a model that turns away a request not to think, the level a setting runs at: Off at the
    /// lowest level the model has, None or a level it lacks at the nearest one above, and a budget,
    /// on a Claude model that takes none, at the setting's level. Nil where the setting is sent as
    /// it is, and for Auto, which sends no level at all.
    func alwaysOnLevel(_ r: ReasoningSettings) -> ReasoningEffort? {
        let levels = efforts.filter { $0 != .none }
        guard !r.isAuto, refusesOff, let lowest = levels.first else { return nil }
        let want: ReasoningEffort
        switch r.mode {
        case .off:
            return lowest
        case .budget:
            guard defaultBudget == 0 else { return nil }
            want = r.effort ?? .medium
        case .effort:
            want = r.effort ?? .medium
        }
        if levels.contains(want) { return want }
        let order = ReasoningEffort.allCases
        let rank = order.firstIndex(of: want) ?? 0
        return levels.first { (order.firstIndex(of: $0) ?? 0) >= rank } ?? levels.last
    }

    private static func fromTable(_ model: ORModel?) -> ReasoningStyle {
        let id = (model?.id ?? "").lowercased()
        func m(_ pattern: String) -> Bool { id.range(of: pattern, options: .regularExpression) != nil }
        let std: [ReasoningEffort] = [.low, .medium, .high]
        let src = "Levels come from a table in Quire keyed on the model family, not from OpenRouter; OpenRouter maps a level the provider lacks to the nearest one."

        if m("^openai/gpt-5\\.[1-9]|^openai/gpt-5-codex|^openai/codex") {
            return .init(defaultMode: .effort, canDisable: true, efforts: [.none, .minimal, .low, .medium, .high, .xhigh], defaultBudget: 8000, note: "GPT-5.1-class models take the full effort scale. " + src)
        }
        if m("^openai/gpt-5") {
            return .init(defaultMode: .effort, canDisable: false, efforts: [.minimal, .low, .medium, .high], defaultBudget: 8000, note: "GPT-5 takes minimal to high and always reasons. " + src)
        }
        if m("^openai/o[1-9]") {
            return .init(defaultMode: .effort, canDisable: false, efforts: std, defaultBudget: 8000, note: "o-series models always reason. " + src)
        }
        // Also listed as always thinking in the catalogue. Kept here for the levels Claude takes
        // (OpenRouter passes a Claude level straight through, so one it lacks is refused), for the
        // `-latest` aliases that point at these models, and for a catalogue saved before 1.8.5.
        if m("^anthropic/claude-(opus|sonnet)-5\\.5|^anthropic/claude-(fable|mythos)-5|^~anthropic/claude-(opus|sonnet|fable|mythos)-latest") {
            return .init(defaultMode: .effort, canDisable: false, efforts: [.low, .medium, .high, .xhigh], defaultBudget: 0, note: "These Claude models always think, so Off runs them at their lowest level, and they take no thinking budget. " + src, refusesOff: true)
        }
        if m("^anthropic/claude-(3\\.7|4|opus-4|sonnet-4|haiku-4)") {
            return .init(defaultMode: .budget, canDisable: true, efforts: std, defaultBudget: 8000, note: "Claude takes a thinking-token budget; effort is converted by OpenRouter. " + src)
        }
        if m("^google/gemini-(2\\.5|3)") {
            return .init(defaultMode: .budget, canDisable: !m("pro"), efforts: std, defaultBudget: 8000, note: "Gemini takes a thinking budget; Pro models cannot turn thinking off. " + src)
        }
        if m("^deepseek/deepseek-v4|^deepseek/deepseek-v3\\.[1-9]") {
            return .init(defaultMode: .effort, canDisable: true, efforts: std, defaultBudget: 8000, note: "DeepSeek V3.1+ and V4 are hybrid: thinking can be turned off. " + src)
        }
        if m("^deepseek/deepseek-r1") {
            return .init(defaultMode: .effort, canDisable: false, efforts: [.high], defaultBudget: 0, note: "R1 always reasons at one level; you can only hide the trace. " + src)
        }
        if m("^x-ai/grok") {
            return .init(defaultMode: .effort, canDisable: false, efforts: [.low, .high], defaultBudget: 0, note: "Grok distinguishes low and high only. " + src)
        }
        if m("^qwen/qwen3|^moonshotai/kimi|^z-ai/glm|^minimax") {
            return .init(defaultMode: .budget, canDisable: true, efforts: std, defaultBudget: 4096, note: src)
        }
        return .init(defaultMode: .effort, canDisable: true, efforts: [.minimal, .low, .medium, .high, .xhigh], defaultBudget: 4096, note: "This family is not in Quire's table, so the whole unified scale is offered. " + src)
    }
}

nonisolated enum RequestBuilder {
    /// A Claude model, by id, including OpenRouter's `~anthropic/…-latest` aliases.
    static func isClaude(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.hasPrefix("anthropic/") || id.hasPrefix("~anthropic/")
    }

    static func supports(_ model: ORModel?, _ api: String) -> Bool {
        guard let model else { return true }   // unknown model: send everything
        return model.supportedParameters.contains(api)
    }

    /// For quick background calls (titles): no thinking where it can be turned off, otherwise the
    /// least the model allows, kept out of the answer. Nil for models that don't reason.
    static func quietReasoning(for model: ORModel?) -> JSONValue? {
        guard let model, model.supportsReasoning else { return nil }
        let style = ReasoningStyle.detect(model)
        if style.canDisable { return ["enabled": false] }
        let effort = [ReasoningEffort.minimal, .low].first { style.efforts.contains($0) } ?? .low
        return ["effort": .string(effort.rawValue), "exclude": true]
    }

    static func reasoningPayload(_ r: ReasoningSettings?, model: ORModel?) -> JSONValue? {
        guard let r, let model, model.supportsReasoning else { return nil }
        // Auto asks for nothing, so the model thinks as its maker set it up: on or off, and as
        // hard as it likes. Only hiding the trace is still asked for.
        if r.isAuto { return r.exclude ? ["exclude": true] : nil }
        let style = ReasoningStyle.detect(model)
        // A model that turns away a request not to think is sent a level it has, Off as its lowest.
        if let level = style.alwaysOnLevel(r) {
            var p: [String: JSONValue] = ["effort": .string(level.rawValue)]
            if r.exclude { p["exclude"] = true }
            return .object(p)
        }
        switch r.mode {
        case .off:
            if style.canDisable { return ["enabled": false] }
            return r.exclude ? ["exclude": true] : nil
        case .effort:
            var p: [String: JSONValue] = ["effort": .string((r.effort ?? .medium).rawValue)]
            if r.exclude { p["exclude"] = true }
            return .object(p)
        case .budget:
            var p: [String: JSONValue] = ["max_tokens": .int(max(1, r.maxTokens ?? style.defaultBudget))]
            if r.exclude { p["exclude"] = true }
            return .object(p)
        }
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
            body["plugins"] = [["id": "web", "max_results": .int(min(10, max(1, w.maxResults)))]]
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
