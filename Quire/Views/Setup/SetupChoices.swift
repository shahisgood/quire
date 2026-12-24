import SwiftUI
import UIKit

// The small pages behind each row of setup's card. Each says what the choice is for in a line or
// two and sets its options out as cards down the page, the chosen one ringed in the accent. A
// choice takes effect as it's tapped, as a setting does, and the ring slides to it.

/// The rows of setup's card, in order.
nonisolated enum SetupChoice: String, CaseIterable, Identifiable, Hashable, Sendable {
    case model, favourites, thinking, memory, titles, search, look, notify

    var id: String { rawValue }

    var title: String {
        switch self {
        case .model: "Main model"
        case .favourites: "Favourites"
        case .thinking: "Thinking"
        case .memory: "Memory"
        case .titles: "Chat names"
        case .search: "Web search"
        case .look: "Look"
        case .notify: "Notifications"
        }
    }

    var symbol: String {
        switch self {
        case .model: "cpu"
        case .favourites: "star"
        case .thinking: "gauge.with.needle"
        case .memory: "brain"
        case .titles: "textformat"
        case .search: "globe"
        case .look: "paintbrush"
        case .notify: "bell"
        }
    }
}

/// Setup's thinking choices, for every model at once: Auto, Off, or one of three levels. A budget,
/// or a level setup doesn't offer, is one chosen in Settings, and shows as your own.
nonisolated enum SetupThinking: Hashable, Sendable {
    case auto, off, low, medium, high, own

    init(_ r: ReasoningSettings?) {
        guard let r else {
            self = .off
            return
        }
        if r.isAuto {
            self = .auto
            return
        }
        switch r.mode {
        case .off: self = .off
        case .budget: self = .own
        case .effort:
            switch r.effort ?? .medium {
            case .none: self = .off
            case .low: self = .low
            case .medium: self = .medium
            case .high: self = .high
            case .minimal, .xhigh, .max: self = .own
            }
        }
    }

    var name: String {
        switch self {
        case .auto: "Auto"
        case .off: "Off"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .own: "Your own"
        }
    }

    /// Where its dial stands, as the message box's dial shows a model with Off and three levels;
    /// Auto halfway, since the model thinks all the same.
    var fraction: CGFloat {
        switch self {
        case .auto, .own: 0.5
        case .off: 0
        case .low: 1.0 / 3
        case .medium: 2.0 / 3
        case .high: 1
        }
    }

    /// The settings with this chosen, keeping "hide the trace" and any budget as they were.
    func applied(to r: ReasoningSettings?) -> ReasoningSettings {
        var out = r ?? ReasoningSettings()
        switch self {
        case .auto:
            out.auto = true
        case .off:
            out.auto = nil
            out.mode = .off
        case .low:
            out = Self.effort(ReasoningEffort.low, in: out)
        case .medium:
            out = Self.effort(ReasoningEffort.medium, in: out)
        case .high:
            out = Self.effort(ReasoningEffort.high, in: out)
        case .own:
            break
        }
        return out
    }

    private static func effort(_ e: ReasoningEffort, in r: ReasoningSettings) -> ReasoningSettings {
        var out = r
        out.auto = nil
        out.mode = .effort
        out.effort = e
        return out
    }
}

// MARK: - The page

/// A small page for one row of setup's card, risen over it as a sheet: its name in the bar, Done
/// to go back (or a swipe down), and its choices.
struct SetupChoiceSheet: View {
    let choice: SetupChoice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    page
                }
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxxl)
            }
            .background(Color.qBase)
            .navigationTitle(choice.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch choice {
        case .model: SetupModelPage()
        case .favourites: SetupFavouritesPage()
        case .thinking: SetupThinkingPage()
        case .memory: SetupMemoryPage()
        case .titles: SetupTitlesPage()
        case .search: SetupSearchPage()
        case .look: SetupLookPage()
        case .notify: SetupNotifyPage()
        }
    }
}

/// A page's line or two on what the choice is for.
private struct SetupNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.qInk2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Choices

/// One option on a choice page.
nonisolated struct SetupOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let detail: String
    var symbol: String? = nil
    /// Drawn as the thinking dial, at this level, in place of a symbol.
    var dial: CGFloat? = nil
    /// Quire's own pick, marked as such.
    var pick = false

    var id: Value { value }
}

/// A page's options as cards down the page, the chosen one ringed in the accent. The ring slides
/// to a new choice on a small spring as it's tapped, and the choice takes effect on the tap.
struct SetupChoices<Value: Hashable>: View {
    let options: [SetupOption<Value>]
    let selection: Value?
    let pick: (Value) -> Void
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Space.s) {
            ForEach(options) { option in row(option) }
        }
    }

    private func row(_ o: SetupOption<Value>) -> some View {
        let on = o.value == selection
        let shape = RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
        return Button {
            guard !on else { return }
            Haptics.selection()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.bouncy) { pick(o.value) }
        } label: {
            HStack(alignment: .center, spacing: Space.m) {
                Group {
                    if let dial = o.dial {
                        ThinkingDial(fraction: dial, size: 24)
                    } else if let symbol = o.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 19))
                    }
                }
                .foregroundStyle(on ? Color.qAccent : Color.qInk2)
                .frame(width: 28)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.s) {
                        Text(o.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.qInk)
                        if o.pick {
                            Text("Quire's pick")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.qAccent)
                                .padding(.horizontal, Space.s)
                                .padding(.vertical, 2)
                                .background(Color.qAccentSoft, in: .capsule)
                                .fixedSize()
                        }
                    }
                    Text(o.detail)
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.qAccent : Color.qInk2.opacity(0.35))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background {
                if on {
                    shape.fill(Color.qAccentSoft)
                        .overlay { shape.strokeBorder(Color.qAccent, lineWidth: 1.5) }
                        .matchedGeometryEffect(id: "ring", in: ring)
                } else {
                    CardSurface(radius: Radius.l)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// What a model is, in a line: its maker, what it costs, and what it can do beyond text.
private func modelLine(_ m: ORModel?) -> String {
    guard let m else { return "Its details arrive with OpenRouter's list of models." }
    var parts = [ProviderStyle.displayName(m.provider)]
    parts.append(m.isFree ? "free" : "\(Pricing.perMillion(m.pricing.prompt)) in, \(Pricing.perMillion(m.pricing.completion)) out per million tokens")
    var can: [String] = []
    if m.acceptsImages { can.append("sees images") }
    if m.reasoningMandatory == true { can.append("always thinks") } else if m.supportsReasoning { can.append("can think") }
    if !can.isEmpty { parts.append(can.joined(separator: ", ")) }
    return parts.joined(separator: " · ")
}

// MARK: - Main model

/// The main model: Quire's pick and the favourites from four other labs, each with its maker, its
/// price and what it can do, then the whole catalogue.
private struct SetupModelPage: View {
    @Environment(AppModel.self) private var app
    @State private var browsing = false

    var body: some View {
        SetupNote("New chats start with it. Any chat can change model in a tap, from the model's name above the message box.")
        SetupChoices(options: options, selection: app.settings.defaultModelId) { id in
            app.settings.defaultModelId = id
        }
        SettingsGroup {
            Button { browsing = true } label: {
                ActionRow(title: app.models.isEmpty ? "All models" : "All \(app.models.count.formatted()) models",
                          detail: "Search everything on OpenRouter", symbol: "magnifyingglass")
            }
            .buttonStyle(.row)
        }
        .sheet(isPresented: $browsing) {
            ModelPickerView(title: "Main model", selected: app.settings.defaultModelId) { id in
                app.settings.defaultModelId = id
            }
        }
    }

    /// Quire's picks that OpenRouter still lists, with the model chosen now first if it isn't one.
    private var options: [SetupOption<String>] {
        let current = app.settings.defaultModelId
        var ids = ([QuirePicks.chat.id] + QuirePicks.favourites).filter { app.models.isEmpty || app.model($0) != nil }
        if !ids.contains(current) { ids.insert(current, at: 0) }
        return ids.map { id in
            SetupOption(value: id, title: app.model(id)?.shortName ?? app.modelName(id), detail: modelLine(app.model(id)),
                        symbol: id == QuirePicks.chat.id ? "bolt" : "cpu", pick: id == QuirePicks.chat.id)
        }
    }
}

// MARK: - Favourites

/// The favourites, starred, with any of Quire's picks not among them unstarred under them, so one
/// let go can be had back. The list keeps its order while you star and unstar.
private struct SetupFavouritesPage: View {
    @Environment(AppModel.self) private var app
    @State private var order: [String] = []
    @State private var adding = false

    var body: some View {
        SetupNote("Your favourites sit two across in the message box's model window, a tap away in any chat.")
        SettingsGroup(inset: 28 + Space.m) {
            ForEach(order, id: \.self) { id in row(id) }
        }
        SettingsGroup {
            Button { adding = true } label: {
                ActionRow(title: "Add from all models", symbol: "plus")
            }
            .buttonStyle(.row)
        }
        .onAppear {
            guard order.isEmpty else { return }
            let favs = app.settings.favouriteModelIds
            let others = ([QuirePicks.chat.id] + QuirePicks.favourites)
                .filter { !favs.contains($0) && (app.models.isEmpty || app.model($0) != nil) }
            order = favs + others
        }
        .sheet(isPresented: $adding) {
            ModelPickerView(title: "Add a favourite", selected: nil) { id in
                if !app.settings.favouriteModelIds.contains(id) { app.settings.favouriteModelIds.append(id) }
                if !order.contains(id) { order.append(id) }
            }
        }
    }

    private func row(_ id: String) -> some View {
        let on = app.settings.favouriteModelIds.contains(id)
        return Button {
            Haptics.selection()
            withAnimation(Motion.quick) {
                if on {
                    app.settings.favouriteModelIds.removeAll { $0 == id }
                } else {
                    app.settings.favouriteModelIds.append(id)
                }
            }
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: on ? "star.fill" : "star")
                    .font(.system(size: 18))
                    .foregroundStyle(on ? Color.qWarn : Color.qInk2)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(app.model(id)?.shortName ?? app.modelName(id))
                        .foregroundStyle(Color.qInk)
                    Text(modelLine(app.model(id)))
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s)
            }
            .padding(.vertical, Space.m)
            .contentShape(.rect)
        }
        .buttonStyle(.row)
        .accessibilityElement(children: .combine)
        .accessibilityValue(on ? "Favourite" : "Not a favourite")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Thinking

private struct SetupThinkingPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SetupNote("How hard models think before they answer. Thinking is billed as output, so more of it costs more. Any chat can set its own, from the dial in the message box.")
        SetupChoices(options: [
            SetupOption(value: SetupThinking.auto, title: "Auto", detail: "Nothing is asked of the model, so each thinks as its maker set it up.",
                        dial: SetupThinking.auto.fraction, pick: true),
            SetupOption(value: SetupThinking.off, title: "Off", detail: "Answers straight away. A model that always thinks does so as little as it can.",
                        dial: SetupThinking.off.fraction),
            SetupOption(value: SetupThinking.low, title: "Low", detail: "Thinks briefly first.", dial: SetupThinking.low.fraction),
            SetupOption(value: SetupThinking.medium, title: "Medium", detail: "Thinks it through.", dial: SetupThinking.medium.fraction),
            SetupOption(value: SetupThinking.high, title: "High", detail: "Thinks hard, and costs most.", dial: SetupThinking.high.fraction),
        ], selection: SetupThinking(app.settings.globalSettings.reasoning)) { choice in
            app.settings.globalSettings.reasoning = choice.applied(to: app.settings.globalSettings.reasoning)
        }
        // DeepSeek's V4 models think unless told not to, so Auto and Off part ways most on them.
        if app.settings.defaultModelId.contains("deepseek-v4") {
            SetupNote("DeepSeek's models think before answering unless told not to: on Auto they think, and Off has them answer at once, for less.")
        }
    }
}

// MARK: - Memory

private struct SetupMemoryPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SetupNote("Quire notes lasting things you mention (your name, your work, what you like) and brings them into new chats. It's kept on this iPhone, and you can see, change or delete any of it in Settings → Memory.")
        SetupChoices(options: [
            SetupOption(value: true, title: "On", detail: "Remembers what's worth keeping, noted by the titles and memory model.",
                        symbol: "brain", pick: true),
            SetupOption(value: false, title: "Off", detail: "Every chat starts afresh.", symbol: "circle.slash"),
        ], selection: app.settings.memory.enabled) { on in
            app.settings.memory.enabled = on
        }
    }
}

// MARK: - Chat names

private struct SetupTitlesPage: View {
    @Environment(AppModel.self) private var app
    @State private var picking = false

    var body: some View {
        SetupNote("How new chats get their names. A chat you rename keeps your name.")
        SetupChoices(options: [
            SetupOption(value: ChatTitleMode.smart, title: "Smart", detail: "A short name from the opening exchange, written by the titles and memory model.",
                        symbol: "sparkles", pick: true),
            SetupOption(value: ChatTitleMode.firstMessage, title: "First message", detail: "Your opening line, trimmed.", symbol: "text.quote"),
            SetupOption(value: ChatTitleMode.off, title: "Off", detail: "“New chat” until you rename it.", symbol: "minus"),
        ], selection: app.settings.chatTitles ?? .smart) { mode in
            app.settings.chatTitles = mode
        }
        SettingsGroup(label: "Titles and memory model",
                      footer: Text("It names chats and notes what memory keeps, a few short calls each time. Small and cheap is best.")) {
            Button { picking = true } label: {
                LinkRow(title: app.model(app.settings.memory.extractionModelId)?.shortName ?? app.modelName(app.settings.memory.extractionModelId),
                        detail: modelLine(app.model(app.settings.memory.extractionModelId)), value: nil)
            }
            .buttonStyle(.row)
        }
        .sheet(isPresented: $picking) {
            ModelPickerView(title: "Titles & memory model", selected: app.settings.memory.extractionModelId) { id in
                app.settings.memory.extractionModelId = id
            }
        }
    }
}

// MARK: - Web search

private struct SetupSearchPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SetupNote("Models can search the web through OpenRouter for fresher answers, with what they found shown under the reply. Each search is billed on top of the reply.")
        SetupChoices(options: [
            SetupOption(value: false, title: "When you ask", detail: "Off to begin with. Turn it on for a chat from + in the message box.",
                        symbol: "hand.tap", pick: true),
            SetupOption(value: true, title: "In every chat", detail: "The model searches whenever it thinks an answer needs it, and those replies cost a little more.",
                        symbol: "globe"),
        ], selection: app.settings.globalSettings.webSearch?.enabled == true) { on in
            var w = app.settings.globalSettings.webSearch ?? WebSearchSettings()
            w.enabled = on
            app.settings.globalSettings.webSearch = w
        }
    }
}

// MARK: - Look

/// Light or dark, the colours and the typeface, as Appearance sets them: the controls move at once
/// and the app follows a beat later under a cross-fade, this page included.
private struct SetupLookPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SetupNote("How Quire looks. Appearance in Settings has more: reply size, density and text strength.")
        labelled("Light or dark") {
            ChoiceStrip(options: [(value: ThemeChoice.system, label: "Auto"), (value: ThemeChoice.light, label: "Light"),
                                  (value: ThemeChoice.dark, label: "Dark")],
                        selection: Binding(get: { app.settings.ui.theme }, set: { choice in
                            AppearanceChange.apply { app.settings.ui.theme = choice }
                        }), label: "Light or dark")
            Text("Auto follows your iPhone, light by day and dark by night if it's set to change.")
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.xs)
        }
        labelled("Colours") {
            ThemePicker(selection: app.settings.ui.colorTheme) { picked in
                AppearanceChange.apply {
                    ThemeStore.shared.use(picked)
                    app.settings.ui.colorTheme = picked
                }
            }
        }
        labelled("Typeface") {
            TypefacePicker(selection: app.settings.ui.typeface, geist: app.settings.ui.geistStyle) { picked in
                let ui = app.settings.ui
                // As in Appearance: coming to Geist starts at its Sans cut, and replies follow the
                // typeface.
                let cut: GeistStyle = picked == .geist && ui.typeface != .geist ? .sans : ui.geistStyle
                let reading: ReadingFace = picked == .geist ? cut.readingFace : (picked == .newYork ? .serif : .sans)
                AppearanceChange.apply {
                    app.settings.ui.typeface = picked
                    app.settings.ui.geistStyle = cut
                    app.settings.ui.readingFace = reading
                }
            }
            Text(app.settings.ui.typeface.blurb)
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.xs)
                .contentTransition(.opacity)
        }
    }

    private func labelled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: label).padding(.horizontal, Space.l)
            content()
        }
    }
}

// MARK: - Notifications

private struct SetupNotifyPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var refused = false

    var body: some View {
        SetupNote("A reply carries on when you leave Quire. Quire can tell you when it's done, with its first lines; tap the notification to go straight back to the chat. Never while you're in Quire.")
        SetupChoices(options: [
            SetupOption(value: false, title: "Off", detail: "Come back when you like: the reply waits for you.", symbol: "bell.slash"),
            SetupOption(value: true, title: "On", detail: "A notification when a reply finishes while you're away. iOS asks you first.",
                        symbol: "bell.badge"),
        ], selection: app.settings.ui.notifyReplies) { on in
            guard on else {
                app.settings.ui.notifyReplies = false
                return
            }
            // iOS is asked only now, when you've chosen it.
            Task {
                if await ReplyNotices.authorize() {
                    refused = false
                    withAnimation(Motion.bouncy) { app.settings.ui.notifyReplies = true }
                } else {
                    Haptics.warning()
                    withAnimation(Motion.quick) { refused = true }
                }
            }
        }
        if refused {
            VStack(alignment: .leading, spacing: Space.s) {
                Label("Notifications are off for Quire in iOS Settings.", systemImage: "bell.slash")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.footnote.weight(.semibold))
                .tint(Color.qAccent)
                .buttonStyle(.borderless)
            }
            .transition(.opacity)
        }
    }
}
