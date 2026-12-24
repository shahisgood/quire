import SwiftUI

/// The generation settings editor, used at three levels: global defaults, a persona, one chat.
///
/// `target` is what gets written. `base` is what the level inherits (nil when editing the global
/// defaults). Each control shows `target`'s value if set, else the inherited one; a dot marks values
/// set at this level, and Inherit clears them. Only parameters the model reports as supported are
/// shown; the rest are listed, kept, and sent when you switch to a model that takes them.
///
/// It lays itself out as cards (sampling, repetition, output, reasoning, routing), for a
/// `SettingsPage`.
struct ParamsEditor: View {
    let model: ORModel?
    @Binding var target: GenerationSettings
    let base: GenerationSettings?
    @Environment(AppModel.self) private var app
    @State private var showRouting = false
    @State private var pickFallback = false
    @Namespace private var presetNS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var display: GenerationSettings { (base ?? GenerationSettings.defaults).merged(with: target) }
    private var overrideMode: Bool { base != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxxl) {
            samplingGroup
            if Self.repetition.contains(where: { supports($0.api) }) { repetitionGroup }
            outputGroup
            if model?.supportsReasoning == true { reasoningGroup }
            webGroup
            routingGroup
            infoGroup
        }
        .sheet(isPresented: $pickFallback) {
            ModelPickerView(title: "Add a fallback model", selected: nil) { id in
                var list = display.fallbackModels ?? []
                if !list.contains(id) { list.append(id) }
                target.fallbackModels = list
            }
        }
    }

    // MARK: Sliders

    private struct SliderSpec {
        let api: String
        let label: String
        let help: String
        let keyPath: WritableKeyPath<GenerationSettings, Double?>
        let range: ClosedRange<Double>
        let step: Double
        let fallback: Double
        var neutral: Double? = nil
        let ends: (String, String)
    }

    private static let sampling: [SliderSpec] = [
        SliderSpec(api: "temperature", label: "Temperature", help: "How much randomness to allow. 0 is nearly deterministic; above 1.2 gets loose.", keyPath: \.temperature, range: 0...2, step: 0.05, fallback: 1, ends: ("Focused", "Free")),
        SliderSpec(api: "top_p", label: "Top P", help: "Only sample from the smallest set of tokens whose probabilities add up to this. 1 means no cutoff.", keyPath: \.topP, range: 0...1, step: 0.01, fallback: 1, ends: ("Narrow", "Open")),
        SliderSpec(api: "min_p", label: "Min P", help: "Drop tokens whose probability is below this fraction of the top token. 0 is off.", keyPath: \.minP, range: 0...1, step: 0.01, fallback: 0, ends: ("Off", "Strict")),
        SliderSpec(api: "top_a", label: "Top A", help: "Dynamic cutoff based on the top token's probability squared. 0 is off.", keyPath: \.topA, range: 0...1, step: 0.01, fallback: 0, ends: ("Off", "Strict")),
    ]

    private static let repetition: [SliderSpec] = [
        SliderSpec(api: "frequency_penalty", label: "Frequency penalty", help: "Push down tokens in proportion to how often they already appeared. Reduces repetition.", keyPath: \.frequencyPenalty, range: -2...2, step: 0.05, fallback: 0, neutral: 0, ends: ("Repeat more", "Repeat less")),
        SliderSpec(api: "presence_penalty", label: "Presence penalty", help: "Push down any token that has appeared at all. Encourages new topics.", keyPath: \.presencePenalty, range: -2...2, step: 0.05, fallback: 0, neutral: 0, ends: ("Stay on topic", "Wander")),
        SliderSpec(api: "repetition_penalty", label: "Repetition penalty", help: "Multiplicative penalty on repeated tokens. 1 is off; above 1 discourages repeats.", keyPath: \.repetitionPenalty, range: 0...2, step: 0.01, fallback: 1, neutral: 1, ends: ("Allow", "Discourage")),
    ]

    private func supports(_ api: String) -> Bool { RequestBuilder.supports(model, api) }

    private func sliderRow(_ spec: SliderSpec) -> some View {
        let kp = spec.keyPath
        let inherited = base?[keyPath: kp] ?? spec.fallback
        return SettingRow(spec.label, help: spec.help, overridden: isSet(kp),
                          onInherit: overrideMode ? { target[keyPath: kp] = nil } : nil) {
            OptionalNumberField(placeholder: format(inherited), value: binding(kp), range: spec.range)
        } below: {
            ParamSlider(value: Binding(get: { target[keyPath: kp] ?? inherited },
                                       set: { target[keyPath: kp] = $0 }),
                        range: spec.range, step: spec.step, neutral: spec.neutral, mark: inherited,
                        ends: spec.ends, label: spec.label, format: format)
        }
    }

    private func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)))
    }

    // MARK: Sampling

    private var samplingGroup: some View {
        SettingsGroup(label: "Sampling", detail: SamplingPreset.all.first(where: { $0.matches(display) })?.name ?? "Your own mix",
                      footer: overrideMode ? Text("A dot marks a value set here. Everything else is inherited.") : nil) {
            SettingRow("Style", detail: presetDetail,
                       help: "A starting point for temperature, Top P and the two penalties. Move any of them and it becomes your own mix.") {
                EmptyView()
            } below: {
                presetStrip
            }
            NextWordOdds(temperature: supports("temperature") ? display.temperature ?? 1 : 1,
                         topP: supports("top_p") ? display.topP ?? 1 : 1,
                         topK: supports("top_k") ? display.topK ?? 0 : 0,
                         minP: supports("min_p") ? display.minP ?? 0 : 0)
            ForEach(Self.sampling.filter { supports($0.api) }, id: \.api) { sliderRow($0) }
            if supports("top_k") {
                SettingRow("Top K", help: "Only consider the K most likely next tokens. 0 turns it off.", overridden: isSet(\.topK),
                           onInherit: overrideMode ? { target.topK = nil } : nil) {
                    OptionalNumberField(placeholder: "0", value: binding(\.topK), range: 0...1000)
                }
            }
        }
    }

    private var presetDetail: String {
        guard let p = SamplingPreset.all.first(where: { $0.matches(display) }) else { return "Your own mix" }
        switch p.name {
        case "Precise": return "Careful and consistent"
        case "Balanced": return "The everyday middle"
        default: return "Looser, more surprising"
        }
    }

    /// The three presets in a well, the matching one lifted out; none when the mix is your own.
    private var presetStrip: some View {
        HStack(spacing: Space.xxs) {
            ForEach(SamplingPreset.all) { p in
                let on = p.matches(display)
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.select) { p.apply(to: &target) }
                } label: {
                    Text(p.name)
                        .font(.subheadline.weight(on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.qOnAccent : Color.qInk2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background {
                            if on {
                                Capsule()
                                    .fill(Color.qAccent)
                                    .matchedGeometryEffect(id: "preset", in: presetNS)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(Space.xs)
        .background(Color.qSunken, in: .capsule)
    }

    // MARK: Repetition

    private var repetitionGroup: some View {
        let specs = Self.repetition.filter { supports($0.api) }
        let active = specs.filter { abs((display[keyPath: $0.keyPath] ?? $0.fallback) - ($0.neutral ?? $0.fallback)) > 1e-6 }.count
        return SettingsGroup(label: "Repetition", detail: active == 0 ? "Off" : "\(active) of \(specs.count) on") {
            ForEach(Self.repetition.filter { supports($0.api) }, id: \.api) { sliderRow($0) }
        }
    }

    // MARK: Output

    private var outputGroup: some View {
        SettingsGroup(label: "Output", detail: display.maxTokens.map { "Up to \($0.formatted()) tokens" } ?? "Model's limit") {
            if supports("max_tokens") {
                SettingRow("Max output tokens", help: "Hard cap on the reply's length. Empty lets the model decide, up to its limit.",
                           overridden: isSet(\.maxTokens), onInherit: overrideMode ? { target.maxTokens = nil } : nil) {
                    OptionalIntField(placeholder: "Model limit", value: binding(\.maxTokens), range: 1...max(1, model?.maxCompletionTokens ?? 2_000_000))
                } below: {
                    if let cap = model?.maxCompletionTokens, cap > 0, display.maxTokens != cap {
                        smallButton("Use the maximum, \(cap.formatted())", symbol: "arrow.up.to.line") { target.maxTokens = cap }
                    }
                }
            }
            if supports("stop") {
                SettingRow("Stop sequences", detail: (display.stop ?? []).isEmpty ? "None" : nil,
                           help: "Generation halts as soon as any of these appears. Up to four. Type \\n for a line break.",
                           overridden: isSet(\.stop), onInherit: overrideMode ? { target.stop = nil } : nil) {
                    EmptyView()
                } below: {
                    TagField(tags: Binding(get: { display.stop ?? [] }, set: { target.stop = $0 }), limit: 4, placeholder: "Add a stop sequence")
                }
            }
            if supports("seed") {
                SettingRow("Seed", help: "Fix the random seed so repeated requests give the same answer where the provider supports it. Empty is random.",
                           overridden: isSet(\.seed), onInherit: overrideMode ? { target.seed = nil } : nil) {
                    OptionalIntField(placeholder: "Random", value: binding(\.seed), range: 0...2_147_483_647)
                } below: {
                    HStack(spacing: Space.s) {
                        smallButton("Roll", symbol: "dice") {
                            target.seed = Int.random(in: 0...2_147_483_647)
                        }
                        if display.seed != nil {
                            smallButton("Clear", symbol: "xmark") { target.seed = nil }
                        }
                    }
                }
            }
            SettingRow("Stream", help: "Show tokens as they arrive. Off is useful for debugging and for the few models that stream badly.",
                       overridden: isSet(\.stream), onInherit: overrideMode ? { target.stream = nil } : nil) {
                Toggle("Stream", isOn: Binding(get: { display.stream ?? true }, set: { target.stream = $0 }))
                    .labelsHidden()
            }
        }
    }

    /// A small action under a row, quieter than a button.
    private func smallButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Motion.quick) { action() }
        } label: {
            Label(title, systemImage: symbol)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.qAccent)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .background(Color.qAccentSoft, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Reasoning

    private var reasoning: ReasoningSettings { display.reasoning ?? ReasoningSettings() }

    private func setReasoning(_ f: (inout ReasoningSettings) -> Void) {
        var r = reasoning
        f(&r)
        target.reasoning = r
    }

    private var reasoningGroup: some View {
        let style = ReasoningStyle.detect(model)
        // What's shown is what this model is sent, so a level it lacks shows as the one it runs at.
        let choice = style.choice(reasoning)
        let shown = ThinkingChoice(choice)
        // Auto first: it asks for nothing, so it suits every model.
        var modes: [(value: ThinkingChoice, label: String)] = [(.auto, "Auto")]
        if style.canDisable { modes.append((.off, "Off")) }
        modes.append((.effort, style.efforts.isEmpty ? "On" : "Effort"))
        // A budget only for models that take one (most think at set levels and nothing else).
        if style.budget != nil { modes.append((.budget, "Budget")) }
        return SettingsGroup(label: "Reasoning", detail: reasoningSummary(choice), footer: Text(reasoningNote(style))) {
            SettingRow("Thinking", detail: reasoningDetail(choice),
                       help: "Let the model think before answering. Thinking tokens are billed as output. Auto asks for nothing, so each model thinks as its maker set it up: some don't think unless asked, others think hard.",
                       overridden: isSet(\.reasoning), onInherit: overrideMode ? { target.reasoning = nil } : nil) {
                EmptyView()
            } below: {
                VStack(alignment: .leading, spacing: Space.m) {
                    ChoiceStrip(options: modes, selection: Binding(get: { shown }, set: { choice in
                        setReasoning { r in
                            guard let m = choice.mode else {
                                r.auto = true
                                return
                            }
                            r.auto = nil
                            r.mode = m
                            if r.effort == nil || r.effort == ReasoningEffort.none { r.effort = .medium }
                            if m == .budget && r.maxTokens == nil { r.maxTokens = style.budget }
                        }
                    }), label: "Reasoning mode")
                    if case .level(let level) = choice {
                        ChoiceStrip(options: style.efforts.map { (value: $0, label: shortLabel($0)) },
                                    selection: Binding(get: { level }, set: { e in
                                        setReasoning { r in
                                            r.auto = nil
                                            r.mode = .effort
                                            r.effort = e
                                        }
                                    }),
                                    label: "Effort")
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                    if shown == .budget {
                        HStack(spacing: Space.m) {
                            Text("Thinking budget, in tokens")
                                .font(.subheadline)
                                .foregroundStyle(Color.qInk2)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Spacer(minLength: Space.s)
                            OptionalIntField(placeholder: "\(style.budget ?? 8000)", value: Binding(
                                get: { reasoning.maxTokens },
                                set: { v in setReasoning { $0.maxTokens = v } }), range: 1...200_000)
                                .fixedSize()
                        }
                        .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
            }
            SettingRow("Hide the trace", help: "Think, but don't return the reasoning. Reasoning tokens are still billed.") {
                Toggle("Hide the trace", isOn: Binding(get: { reasoning.exclude }, set: { v in setReasoning { $0.exclude = v } }))
                    .labelsHidden()
            }
        }
    }

    private func reasoningNote(_ style: ReasoningStyle) -> String {
        let name = model?.shortName ?? "This model"
        var s = style.efforts.isEmpty ? "\(name) has no levels to choose from." : "The levels are the ones OpenRouter lists for \(name)."
        if !style.canDisable { s += " It always thinks" + (style.efforts.isEmpty ? "." : ", so Off runs it at its lowest level.") }
        return s + " A level kept from another model runs at the nearest this one has."
    }

    private func reasoningSummary(_ choice: ReasoningStyle.Choice) -> String {
        switch choice {
        case .auto: "Auto"
        case .off: "Off"
        case .on: "On"
        case .level(let e): "\(e.label) effort"
        case .budget(let n): "\(n.formatted()) tokens"
        }
    }

    private func reasoningDetail(_ choice: ReasoningStyle.Choice) -> String {
        switch choice {
        case .auto: "Thinks as its maker set it up"
        case .off: "Answers straight away"
        case .on: "Thinks before answering"
        case .level(let e): "Thinks at \(e.label.lowercased()) effort"
        case .budget(let n): "Up to \(n.formatted()) thinking tokens"
        }
    }

    /// Short enough for six to stand side by side.
    private func shortLabel(_ e: ReasoningEffort) -> String {
        switch e {
        case .none: "None"
        case .minimal: "Min"
        case .low: "Low"
        case .medium: "Med"
        case .high: "High"
        case .xhigh: "Extra"
        case .max: "Max"
        }
    }

    // MARK: Routing

    private var provider: ProviderSettings { display.provider ?? ProviderSettings() }

    private func setProvider(_ f: (inout ProviderSettings) -> Void) {
        var p = provider
        f(&p)
        target.provider = p
    }

    private var routingGroup: some View {
        SettingsGroup(label: "Routing") {
            Button {
                Haptics.selection()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.reveal) { showRouting.toggle() }
            } label: {
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Providers & fallbacks")
                            .foregroundStyle(Color.qInk)
                        Text(routingSummary)
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.qInk2)
                        .rotationEffect(.degrees(showRouting ? 180 : 0))
                }
                .padding(.vertical, Space.m)
                .contentShape(.rect)
            }
            .buttonStyle(.row)
            .accessibilityHint(showRouting ? "Hides the routing settings" : "Shows the routing settings")

            if showRouting {
                SettingRow("Prefer providers by", help: "Which provider OpenRouter tries first for this model. Default balances price and uptime.",
                           overridden: isSet(\.provider), onInherit: overrideMode ? { target.provider = nil } : nil) {
                    EmptyView()
                } below: {
                    ChoiceStrip(options: [("", "Default"), ("price", "Price"), ("throughput", "Speed"), ("latency", "Latency")],
                                selection: Binding(get: { provider.sort ?? "" }, set: { v in setProvider { $0.sort = v.isEmpty ? nil : v } }),
                                label: "Prefer providers by")
                }
                toggleRow("Deny data collection", help: "Only route to providers that promise not to train on or retain your prompts. Can exclude cheaper providers.",
                          isOn: Binding(get: { provider.denyDataCollection }, set: { v in setProvider { $0.denyDataCollection = v } }))
                toggleRow("Require parameters", help: "Only route to providers that honour every sampling parameter you send, instead of silently dropping some.",
                          isOn: Binding(get: { provider.requireParameters }, set: { v in setProvider { $0.requireParameters = v } }))
                toggleRow("Allow provider fallbacks", help: "If the preferred provider fails, try another one for the same model.",
                          isOn: Binding(get: { provider.allowFallbacks }, set: { v in setProvider { $0.allowFallbacks = v } }))
                SettingRow("Ignore providers", help: "Provider slugs OpenRouter must never route to, such as deepinfra.") {
                    EmptyView()
                } below: {
                    TagField(tags: Binding(get: { provider.ignore ?? [] }, set: { v in setProvider { $0.ignore = v.isEmpty ? nil : v } }), placeholder: "provider slug")
                }
                SettingRow("Fallback models", detail: (display.fallbackModels ?? []).isEmpty ? "None" : nil,
                           help: "If the model errors or is unavailable, OpenRouter tries these in order.",
                           overridden: isSet(\.fallbackModels), onInherit: overrideMode ? { target.fallbackModels = nil } : nil) {
                    EmptyView()
                } below: {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(display.fallbackModels ?? [], id: \.self) { id in
                            HStack {
                                Text(app.modelName(id))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.qInk)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: Space.s)
                                Button {
                                    withAnimation(Motion.quick) {
                                        target.fallbackModels = (display.fallbackModels ?? []).filter { $0 != id }
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(Color.qDanger)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(app.modelName(id))")
                            }
                        }
                        smallButton("Add model", symbol: "plus") { pickFallback = true }
                    }
                }
                SettingRow("Cache the conversation", detail: "Claude models", help: cacheHelp,
                           overridden: isSet(\.promptCache),
                           onInherit: overrideMode ? { target.promptCache = nil; target.promptCacheLength = nil } : nil) {
                    EmptyView()
                } below: {
                    ChoiceStrip(options: [(CacheChoice.off, "Off"), (CacheChoice.fiveMinutes, "5 min"), (CacheChoice.hour, "1 hour")],
                                selection: Binding(get: { cacheChoice }, set: { setCache($0) }),
                                label: "Cache the conversation")
                }
                SettingRow("Trim long chats to fit", help: "When the conversation exceeds the model's context, OpenRouter silently removes content from the middle. Turn on only if you'd rather lose context than get an error.",
                           overridden: isSet(\.transforms), onInherit: overrideMode ? { target.transforms = nil } : nil) {
                    Toggle("Trim long chats to fit", isOn: Binding(get: { display.transforms?.contains("middle-out") ?? false }, set: { v in
                        target.transforms = v ? ["middle-out"] : []
                    }))
                    .labelsHidden()
                }
            }
        }
    }

    // MARK: Web search

    /// Web search has a card of its own: a switch, and once it's on, how many results each
    /// search may bring back, on its own line with its own figure. (It used to share one line
    /// with a stepper and the switch, which left no room for its name.)
    private var webGroup: some View {
        let on = display.webSearch?.enabled == true
        let results = display.webSearch?.maxResults ?? 5
        return SettingsGroup(label: "Web search", detail: on ? "On" : "Off") {
            SettingRow("Search the web", detail: on ? "Replies can cite what they find" : nil,
                       help: webHelp, overridden: isSet(\.webSearch), onInherit: overrideMode ? { target.webSearch = nil } : nil) {
                Toggle("Search the web", isOn: Binding(get: { on }, set: { v in
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.reveal) {
                        target.webSearch = WebSearchSettings(enabled: v, maxResults: results)
                    }
                }))
                .labelsHidden()
            }
            if on {
                SettingRow("Results per search") {
                    StepPill(value: Binding(get: { results }, set: { v in
                        target.webSearch = WebSearchSettings(enabled: true, maxResults: v)
                    }), range: 1...10, label: "Results per search")
                }
                .transition(.opacity)
            }
        }
    }

    private func toggleRow(_ title: String, help: String, isOn: Binding<Bool>) -> some View {
        SettingRow(title, help: help) {
            Toggle(title, isOn: isOn).labelsHidden()
        }
    }

    // MARK: Cache

    private enum CacheChoice: Hashable { case off, fiveMinutes, hour }

    private var cacheChoice: CacheChoice {
        guard display.promptCache == true else { return .off }
        return display.promptCacheLength == .hour ? .hour : .fiveMinutes
    }

    /// Both fields at once, so a chat's own choice never takes its length from somewhere else.
    private func setCache(_ c: CacheChoice) {
        switch c {
        case .off: target.promptCache = false; target.promptCacheLength = nil
        case .fiveMinutes: target.promptCache = true; target.promptCacheLength = .fiveMinutes
        case .hour: target.promptCache = true; target.promptCacheLength = .hour
        }
    }

    private var cacheHelp: String {
        var s = "Claude models keep a conversation in their cache only when asked. Each reply then saves the chat so far, and the next reply reads it back for a small part of the usual price"
        if let m = model, RequestBuilder.isClaude(m.id), Pricing.parse(m.pricing.cacheRead) > 0, Pricing.parse(m.pricing.prompt) > 0 {
            s += " (on this model, \(Pricing.perMillion(m.pricing.cacheRead)) a million tokens instead of \(Pricing.perMillion(m.pricing.prompt)))"
        }
        return s + ". 5 min: saving costs 25% more than sending the chat plainly, and pays off when you answer within five minutes. 1 hour: saving costs twice as much, and pays off when you take longer to answer but come back within the hour, from the third reply on. Each reply read from the cache keeps it for another full five minutes or hour. Other models cache on their own."
    }

    private var routingSummary: String {
        var parts: [String] = []
        switch provider.sort {
        case "price": parts.append("Cheapest first")
        case "throughput": parts.append("Fastest first")
        case "latency": parts.append("Quickest to start")
        default: parts.append("Default routing")
        }
        let fallbacks = display.fallbackModels?.count ?? 0
        if fallbacks > 0 { parts.append("\(fallbacks) fallback\(fallbacks == 1 ? "" : "s")") }
        switch cacheChoice {
        case .off: break
        case .fiveMinutes: parts.append("Cached 5 min")
        case .hour: parts.append("Cached 1 hour")
        }
        return parts.joined(separator: " · ")
    }

    private var webHelp: String {
        var s = "Let the model search the web through OpenRouter when it needs to, up to five times a reply. Each search is billed separately"
        if let m = model, Pricing.parse(m.pricing.webSearch) > 0 {
            s += String(format: " (about $%.2f per thousand searches on this model)", Pricing.parse(m.pricing.webSearch) * 1000)
        }
        if let m = model, !m.supportsTools { s += ". This model can't choose when to search, so the web is searched once before every reply" }
        return s + "."
    }

    // MARK: Info

    private var unsupported: [String] {
        guard let model else { return [] }
        let all: [(String, String)] = [("temperature", "Temperature"), ("top_p", "Top P"), ("top_k", "Top K"), ("frequency_penalty", "Frequency penalty"),
                                       ("presence_penalty", "Presence penalty"), ("repetition_penalty", "Repetition penalty"), ("min_p", "Min P"),
                                       ("top_a", "Top A"), ("seed", "Seed"), ("max_tokens", "Max tokens"), ("stop", "Stop sequences")]
        return all.filter { !model.supportedParameters.contains($0.0) }.map(\.1)
    }

    @ViewBuilder
    private var infoGroup: some View {
        if let model {
            SettingsGroup(label: model.shortName) {
                // Side by side where there's room; the prices under the words where there isn't.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text("Per million tokens")
                            .foregroundStyle(Color.qInk)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        priceLine(model)
                    }
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Per million tokens")
                            .foregroundStyle(Color.qInk)
                        priceLine(model)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, Space.m)
                if !unsupported.isEmpty {
                    SettingRow("\(unsupported.count) not supported",
                               help: "\(unsupported.joined(separator: ", ")). Stored values are kept but not sent.") {
                        EmptyView()
                    }
                }
                if !model.supportsReasoning {
                    Text("\(model.shortName) doesn't list reasoning support, so its controls are hidden.")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .padding(.vertical, Space.m)
                }
            }
        }
    }

    private func priceLine(_ model: ORModel) -> some View {
        Text("\(Pricing.perMillion(model.pricing.prompt)) in · \(Pricing.perMillion(model.pricing.completion)) out")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(Color.qInk2)
            .lineLimit(1)
    }

    // MARK: Helpers

    private func binding<T>(_ kp: WritableKeyPath<GenerationSettings, T?>) -> Binding<T?> {
        Binding(get: { target[keyPath: kp] ?? base?[keyPath: kp] },
                set: { target[keyPath: kp] = $0 })
    }

    private func isSet<T>(_ kp: KeyPath<GenerationSettings, T?>) -> Bool {
        overrideMode && target[keyPath: kp] != nil
    }
}

// MARK: - The next word

/// What the sampling settings do to the choice of each next word, drawn on a typical spread of
/// sixteen candidates, likeliest first: each bar is one word's chance. Temperature sharpens or
/// flattens the spread; Top P, Top K and Min P take words out of the running, and those fade.
/// What the editor's thinking strip offers: Auto beside the three modes, since Auto is kept
/// beside the mode (see `ReasoningSettings.auto`) rather than being one.
nonisolated private enum ThinkingChoice: Hashable {
    case auto, off, effort, budget

    init(_ choice: ReasoningStyle.Choice) {
        switch choice {
        case .auto: self = .auto
        case .off: self = .off
        case .on, .level: self = .effort
        case .budget: self = .budget
        }
    }

    /// The mode it sets, or nil for Auto, which leaves the mode as it was.
    var mode: ReasoningSettings.Mode? {
        switch self {
        case .auto: nil
        case .off: .off
        case .effort: .effort
        case .budget: .budget
        }
    }
}

private struct NextWordOdds: View {
    let temperature: Double
    let topP: Double
    let topK: Double
    let minP: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let logits: [Double] = [4.6, 3.9, 3.4, 3.0, 2.6, 2.3, 2.0, 1.7, 1.4, 1.1, 0.8, 0.5, 0.2, -0.1, -0.4, -0.7]
    private static let height: CGFloat = 40

    /// Each word's chance before any cut, and whether it's still in the running after.
    private var odds: (chances: [Double], kept: [Bool]) {
        let chances: [Double]
        if temperature < 0.02 {
            chances = Self.logits.indices.map { $0 == 0 ? 1 : 0 }
        } else {
            let scaled = Self.logits.map { $0 / temperature }
            let top = scaled.max() ?? 0
            let e = scaled.map { exp($0 - top) }
            let sum = e.reduce(0, +)
            chances = e.map { $0 / sum }
        }
        var kept = Array(repeating: true, count: chances.count)
        var before = 0.0
        for i in chances.indices {
            if topK >= 1 && Double(i) >= topK.rounded() { kept[i] = false }
            if topP < 1 && before >= topP { kept[i] = false }
            if minP > 0 && chances[i] < minP * chances[0] { kept[i] = false }
            before += chances[i]
        }
        kept[0] = true
        return (chances, kept)
    }

    var body: some View {
        let o = odds
        let chances = o.chances, kept = o.kept
        let pool = zip(chances, kept).filter { $0.1 }.map { $0.0 }.reduce(0, +)
        let share = pool > 0 ? chances[0] / pool : 1
        // Words with a real chance, at least one in a hundred once the cuts are made.
        let likely = zip(chances, kept).filter { $0.1 && $0.0 / max(pool, 1e-9) >= 0.01 }.count
        let summary = likely <= 1 ? "Always the likeliest word" : "\(likely) likely words · top \(Int((share * 100).rounded()))%"
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("The next word")
                    .foregroundStyle(Color.qInk)
                Spacer(minLength: 8)
                Text(summary)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
                    .contentTransition(.numericText())
            }
            HStack(alignment: .bottom, spacing: Space.xs) {
                ForEach(chances.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(kept[i] ? Color.qAccent.opacity(i == 0 ? 1 : 0.62) : Color.qInk2.opacity(0.16))
                        .frame(height: max(3, Self.height * chances[i] / max(chances[0], 1e-9)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.height, alignment: .bottom)
            HStack {
                Text("Likeliest")
                Spacer()
                Text("Least likely")
            }
            .font(.caption2)
            .foregroundStyle(Color.qInk2.opacity(0.8))
        }
        .padding(.vertical, Space.m)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: [temperature, topP, topK, minP])
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The next word")
        .accessibilityValue(likely <= 1 ? "Always the likeliest word" : "\(likely) likely words; the top one is picked \(Int((share * 100).rounded())) percent of the time")
    }
}
