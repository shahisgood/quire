import SwiftUI
import UIKit
import Charts
import UniformTypeIdentifiers

/// Settings home, in Claude's manner: groups of plain rows under quiet labels, each a line symbol,
/// its name, how it stands and a chevron. Your key leads, with its credit; spending, when costs
/// are shown, is a row like the rest, into a page of its own, rather than a chart always open here.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    /// The symbol's column as the rows scale it; their hairlines start past it, at the words.
    @ScaledMetric(relativeTo: .body) private var box: CGFloat = SettingsLink.symbolBox
    private var inset: CGFloat { box + Space.l }

    var body: some View {
        SettingsPage(title: "Settings") {
            SettingsGroup(label: "Account", inset: inset) {
                // Not connected, the card itself is the way to Connection.
                AccountCard()
                if app.apiKey != nil {
                    link(.section(.connection), "Connection", "key", connectionDetail)
                }
                if app.settings.ui.showCosts {
                    link(.spending, "Spending", "chart.bar", "\(Fmt.usd(app.todayCost)) today")
                }
            }

            SettingsGroup(label: "Chats", inset: inset) {
                link(.section(.generation), "Models", "cpu", app.modelName(app.settings.defaultModelId))
                link(.section(.prompts), "Personas", "person.crop.rectangle.stack",
                     app.presets.isEmpty ? "None" : app.presets.count.formatted())
                link(.section(.memory), "Memory", "brain",
                     app.settings.memory.enabled ? "\(app.memory.count) fact\(app.memory.count == 1 ? "" : "s")" : "Off")
            }

            SettingsGroup(label: "App", inset: inset) {
                link(.section(.appearance), "Appearance", "paintbrush", app.settings.ui.colorTheme.name)
                link(.section(.data), "Data & backup", "externaldrive", backupDetail)
                link(.section(.about), "About", "info.circle",
                     Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            }
        }
    }

    /// Where replies come from. The key's own name is on the card above, so not again here.
    private var connectionDetail: String {
        if let base = app.settings.proxyBaseUrl, !base.isEmpty { return "Own proxy" }
        return "OpenRouter"
    }

    private var backupDetail: String {
        guard let last = app.settings.lastExportAt, last > 0 else { return "Never" }
        return HistoryRow.ago(last)
    }

    private func link(_ route: Route, _ title: String, _ symbol: String, _ value: String?) -> some View {
        NavigationLink(value: route) {
            SettingsLink(title: title, symbol: symbol, value: value)
        }
        .buttonStyle(.row)
    }
}

/// A row on the settings home: a line symbol in the ink (no coloured tile), its name, how it stands
/// at the trailing edge, and a chevron. Where both don't fit on one line (a long model name, the
/// largest text sizes), how it stands drops under the name rather than being cut short.
struct SettingsLink: View {
    /// The symbol's column, at the default text size.
    static let symbolBox: CGFloat = 26

    let title: String
    let symbol: String
    var value: String? = nil
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 19
    @ScaledMetric(relativeTo: .body) private var box: CGFloat = SettingsLink.symbolBox

    var body: some View {
        HStack(spacing: Space.l) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .regular))
                .foregroundStyle(Color.qInk)
                .frame(width: box)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.m) {
                    Text(title)
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let value {
                        Text(value)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                    }
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .foregroundStyle(Color.qInk)
                    if let value {
                        Text(value)
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.qInk2.opacity(0.7))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .contentShape(.rect)
    }
}

struct SettingsSectionView: View {
    let section: SettingsSection

    var body: some View {
        switch section {
        case .connection: ConnectionSettings()
        case .generation: GenerationSettingsView()
        case .prompts: PromptsSettingsView()
        case .memory: MemorySettingsView()
        case .appearance: AppearanceSettings()
        case .data: DataSettings()
        case .about: AboutView()
        }
    }
}

// MARK: - Home cards

private struct AccountCard: View {
    @Environment(AppModel.self) private var app
    @State private var refreshing = false

    var body: some View {
        if app.apiKey == nil {
            NavigationLink(value: Route.section(.connection)) {
                HStack(spacing: Space.l) {
                    QuireMark(width: 34, breathing: true)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Connect OpenRouter")
                            .displayFont { .system(.headline, design: $0) }
                            .foregroundStyle(Color.qInk)
                        Text("Paste a key or sign in. It stays in this iPhone's Keychain.")
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                    }
                }
                .padding(.vertical, Space.s)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(app.settings.keyMeta?.label ?? "OpenRouter key")
                            .displayFont { .system(.headline, design: $0) }
                            .foregroundStyle(Color.qInk)
                        Text(app.settings.keyMeta?.isFreeTier == true ? "Free tier" : "Connected")
                            .font(.caption)
                            .foregroundStyle(Color.qInk2)
                    }
                    Spacer()
                    Button {
                        Task { await refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: refreshing)
                            .reach(top: 13, leading: 14, bottom: 13, trailing: 14)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Refresh key details")
                }
                if let meta = app.settings.keyMeta {
                    if let limit = meta.limit, limit > 0 {
                        let remaining = meta.limitRemaining ?? max(0, limit - meta.usage)
                        MeterBar(fraction: 1 - remaining / limit, warn: remaining / limit < 0.15, height: 5)
                        HStack {
                            Text("\(Fmt.usd(remaining)) left of \(Fmt.usd(limit))")
                            Spacer()
                            Text("\(Fmt.usd(meta.usage)) used")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                    } else {
                        Text("\(Fmt.usd(meta.usage)) used · no credit limit on this key")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                    }
                }
            }
            .padding(.vertical, Space.s)
            .task {
                if let meta = app.settings.keyMeta, nowMs() - meta.fetchedAt < 60_000 { return }
                await refresh()
            }
        }
    }

    private func refresh() async {
        refreshing = true
        try? await app.refreshKeyMeta()
        refreshing = false
    }
}

// MARK: - Connection

private struct ConnectionSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var draftKey = ""
    @State private var reveal = false
    @State private var showKey = false
    @State private var checking = false
    @State private var keyError: String? = nil
    @State private var pkce: PKCE? = nil
    @State private var code = ""
    @State private var exchanging = false
    @State private var baseURL = ""

    var body: some View {
        SettingsPage(title: "Connection") {
            headline
            keyEntry
            signIn
            SettingsGroup(label: "API base URL",
                          footer: Text("Leave empty for OpenRouter. Change it only if you route through your own pass-through proxy.")) {
                TextField("https://openrouter.ai/api/v1", text: $baseURL)
                    .font(.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .onSubmit(saveBaseURL)
                    .padding(.vertical, Space.m)
            }
            SettingsGroup(label: "On OpenRouter",
                          footer: Text("OpenRouter can route through keys you hold with OpenAI, Anthropic, Google and others. That's set up in your OpenRouter account; Quire works with whatever routing it uses.")) {
                Link(destination: URL(string: "https://openrouter.ai/settings/integrations")!) {
                    ActionRow(title: "Your own provider keys", symbol: "key.horizontal", external: true)
                }
                Link(destination: URL(string: "https://openrouter.ai/settings/credits")!) {
                    ActionRow(title: "Credits", symbol: "creditcard", external: true)
                }
                Link(destination: URL(string: "https://openrouter.ai/activity")!) {
                    ActionRow(title: "Activity", symbol: "chart.bar", external: true)
                }
            }
            if let key = app.apiKey {
                SettingsGroup(footer: Text("You can paste it back, or sign in again, at any time.")) {
                    Button { remove(key) } label: {
                        ActionRow(title: "Remove key", detail: "Quire stops working until there's a key again", symbol: "trash", danger: true)
                    }
                    .buttonStyle(.row)
                }
            }
        }
        .onAppear { baseURL = app.settings.proxyBaseUrl ?? "" }
        .onDisappear(perform: saveBaseURL)
        .task {
            guard app.apiKey != nil else { return }
            if let meta = app.settings.keyMeta, nowMs() - meta.fetchedAt < 60_000 { return }
            await check()
        }
    }

    // MARK: Headline

    /// How things stand, set out like the other pages' headlines: connected or not, the key's name
    /// and the key itself (hidden until asked), what's left of its credit, and a check.
    private var headline: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(app.apiKey == nil ? "Not connected" : "Connected")
                    .font(.caption.weight(.semibold))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(app.apiKey == nil ? Color.qInk2 : Color.qAccent)
                Text(app.apiKey == nil ? "OpenRouter" : (app.settings.keyMeta?.label ?? "OpenRouter key"))
                    .displayFont { .system(.title, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if let key = app.apiKey {
                    HStack(spacing: Space.s) {
                        Text(showKey ? key : masked(key))
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .contentTransition(.opacity)
                        Button {
                            withAnimation(Motion.quick) { showKey.toggle() }
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.caption)
                                .foregroundStyle(Color.qInk2)
                                .frame(width: 28, height: 28)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showKey ? "Hide key" : "Show key")
                    }
                } else {
                    Text("Paste a key or sign in below. It stays in this iPhone's Keychain and only ever goes to OpenRouter.")
                        .font(.subheadline)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let meta = app.settings.keyMeta, app.apiKey != nil {
                if let limit = meta.limit, limit > 0 {
                    let remaining = meta.limitRemaining ?? max(0, limit - meta.usage)
                    VStack(alignment: .leading, spacing: Space.s) {
                        MeterBar(fraction: 1 - remaining / limit, warn: remaining / limit < 0.15, height: 6)
                        Text("\(Fmt.usd(remaining)) left of \(Fmt.usd(limit))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                    }
                }
                HStack(alignment: .top, spacing: 0) {
                    figure(Fmt.usd(meta.usage), "Used")
                    Spacer(minLength: 8)
                    figure(meta.limit.map { _ in Fmt.usd(meta.limitRemaining) } ?? "No limit", "Left")
                    Spacer(minLength: 8)
                    figure(meta.rateLimit.map { $0.requests > 0 ? "\($0.requests)/\($0.interval)" : "—" } ?? "—", "Rate limit")
                }
                if meta.isFreeTier {
                    Text("Free tier: free models only, with OpenRouter's daily limits.")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
            }
            if let keyError {
                Label(keyError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Color.qDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if app.apiKey != nil {
                Button { Task { await check() } } label: {
                    HStack(spacing: Space.s) {
                        if checking { ProgressView().controlSize(.small) } else { Image(systemName: "checkmark.shield") }
                        Text(checking ? "Checking…" : "Check the key")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.qInk)
                    .padding(.horizontal, Space.l)
                    .frame(minHeight: 38)
                    .background(Color.qInk.opacity(0.07), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
                .disabled(checking)
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
        .animation(Motion.quick, value: checking)
        .animation(Motion.quick, value: keyError)
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(value)
                .displayFont { .system(.body, weight: .semibold, design: $0).monospacedDigit() }
                .foregroundStyle(Color.qInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(caption)
                .font(.caption)
                .foregroundStyle(Color.qInk2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Key

    private var keyEntry: some View {
        SettingsGroup(label: app.apiKey == nil ? "Paste a key" : "Replace the key",
                      footer: Text("Use a key with a spending limit. Stored in the iPhone Keychain, on this device only.")) {
            HStack(spacing: Space.s) {
                Group {
                    if reveal { TextField("sk-or-v1-…", text: $draftKey) } else { SecureField("sk-or-v1-…", text: $draftKey) }
                }
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(saveKey)
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                        .foregroundStyle(Color.qInk2)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reveal ? "Hide" : "Show")
            }
            .padding(.vertical, Space.s)
            Button(action: saveKey) {
                ActionRow(title: "Save key", symbol: "square.and.arrow.down")
            }
            .buttonStyle(.row)
            .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            Link(destination: URL(string: "https://openrouter.ai/keys")!) {
                ActionRow(title: "Get a key", detail: "openrouter.ai/keys", symbol: "key", external: true)
            }
        }
    }

    // MARK: Sign in

    private var signIn: some View {
        SettingsGroup(label: "Or sign in",
                      footer: Text(pkce == nil
                                   ? "Opens openrouter.ai in Safari. After you approve, OpenRouter shows a code: copy it and come back here."
                                   : "Codes expire after 10 minutes.")) {
            if pkce == nil {
                Button {
                    let p = PKCE()
                    pkce = p
                    if let url = OpenRouterClient.authURL(challenge: p.challenge) { openURL(url) }
                } label: {
                    ActionRow(title: "Sign in with OpenRouter", detail: "No key to copy: OpenRouter makes one for Quire", symbol: "person.badge.key", external: true)
                }
                .buttonStyle(.row)
            } else {
                TextField("Paste the code from openrouter.ai", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .padding(.vertical, Space.m)
                Button { Task { await exchange() } } label: {
                    ActionRow(title: "Finish sign-in", symbol: "checkmark.circle", busy: exchanging)
                }
                .buttonStyle(.row)
                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || exchanging)
                .opacity(code.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                Button {
                    pkce = nil
                    code = ""
                } label: {
                    ActionRow(title: "Start over", symbol: "arrow.counterclockwise")
                }
                .buttonStyle(.row)
            }
        }
    }

    /// Takes the key off this iPhone, with a moment to change your mind.
    private func remove(_ key: String) {
        app.setAPIKey(nil)
        Haptics.tap()
        app.toasts.show("Key removed", symbol: "key", action: (label: "Undo", run: { [app] in
            app.setAPIKey(key)
            Task { try? await app.refreshKeyMeta() }
        }))
    }

    private func masked(_ k: String) -> String {
        guard k.count > 16 else { return String(repeating: "•", count: k.count) }
        return String(k.prefix(12)) + "…" + String(k.suffix(4))
    }

    private func saveKey() {
        let k = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        app.setAPIKey(k)
        draftKey = ""
        Haptics.success()
        app.toasts.show("Key saved on this iPhone", symbol: "key")
        Task {
            await check()
            await app.refreshModels(force: true)
        }
    }

    private func saveBaseURL() {
        let t = baseURL.trimmingCharacters(in: .whitespaces)
        let v: String? = t.isEmpty ? nil : t
        if app.settings.proxyBaseUrl != v { app.settings.proxyBaseUrl = v }
    }

    private func check() async {
        checking = true
        keyError = nil
        defer { checking = false }
        do { try await app.refreshKeyMeta() }
        catch { keyError = error.localizedDescription }
    }

    private func exchange() async {
        guard let p = pkce else { return }
        exchanging = true
        keyError = nil
        defer { exchanging = false }
        do {
            let key = try await app.client.exchange(code: code.trimmingCharacters(in: .whitespacesAndNewlines), verifier: p.verifier)
            app.setAPIKey(key)
            pkce = nil
            code = ""
            Haptics.success()
            app.toasts.show("Signed in", symbol: "checkmark")
            await check()
        } catch {
            keyError = error.localizedDescription
        }
    }
}

// MARK: - Models

/// The models page: the default model set out like a headline, the small housekeeping model and how
/// chats get their names, then the generation defaults every chat starts from.
private struct GenerationSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var pickDefault = false
    @State private var pickTitleModel = false

    var body: some View {
        @Bindable var app = app
        let defaultModel = app.model(app.settings.defaultModelId)
        SettingsPage(title: "Models") {
            hero(defaultModel)

            SettingsGroup(label: "Housekeeping", footer: housekeepingFooter) {
                Button { pickTitleModel = true } label: {
                    LinkRow(title: "Titles & memory", detail: "Names chats and notes what you tell it. Cheap and fast is best.",
                            value: shortName(app.settings.memory.extractionModelId))
                }
                .buttonStyle(.row)
                SettingRow("Name new chats", detail: titleDetail,
                           help: "Smart asks the titles model for a short name once the first reply is in, and tries again later if it couldn't. First message uses your opening line. A chat you rename keeps your name.") {
                    EmptyView()
                } below: {
                    ChoiceStrip(options: ChatTitleMode.allCases.map { (value: $0, label: $0.label) },
                                selection: Binding(get: { app.settings.chatTitles ?? .smart }, set: { app.settings.chatTitles = $0 }),
                                label: "Name new chats")
                }
            }

            ParamsEditor(model: defaultModel, target: $app.settings.globalSettings, base: nil)
        }
        .sheet(isPresented: $pickDefault) {
            ModelPickerView(title: "Default model", selected: app.settings.defaultModelId) { id in app.settings.defaultModelId = id }
        }
        .sheet(isPresented: $pickTitleModel) {
            ModelPickerView(title: "Titles & memory model", selected: app.settings.memory.extractionModelId) { id in app.settings.memory.extractionModelId = id }
        }
    }

    private func shortName(_ id: String) -> String { app.model(id)?.shortName ?? app.modelName(id) }

    private func traitRow(_ traits: [String]) -> some View {
        HStack(spacing: Space.s) {
            ForEach(traits, id: \.self) { t in
                Text(t)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.qInk2)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xs)
                    .background(Color.qSunken, in: .capsule)
                    .fixedSize()
            }
        }
    }

    /// What the model can do beyond text, in a word each.
    private static func traits(of m: ORModel) -> [String] {
        var out: [String] = []
        if m.acceptsImages { out.append("Images") }
        if m.acceptsFiles { out.append("Files") }
        if m.supportsReasoning { out.append("Thinks") }
        if m.supportsTools { out.append("Tools") }
        if m.isFree { out.append("Free") }
        return out
    }

    /// The model new chats start with, set out like the Spending headline, with what it holds and
    /// what it costs underneath. Tap to change it.
    private func hero(_ model: ORModel?) -> some View {
        let id = app.settings.defaultModelId
        return Button { pickDefault = true } label: {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Default model")
                        .font(.caption.weight(.semibold))
                        .tracking(1.1)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.qAccent)
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(shortName(id))
                            .displayFont { .system(.title, weight: .semibold, design: $0) }
                            .foregroundStyle(Color.qInk)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.qInk2)
                    }
                    Text(id)
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                }
                if let model {
                    HStack(alignment: .top, spacing: 0) {
                        figure(Fmt.context(model.contextLength), "Context")
                        Spacer(minLength: 8)
                        figure(Pricing.perMillion(model.pricing.prompt), "In, per million")
                        Spacer(minLength: 8)
                        figure(Pricing.perMillion(model.pricing.completion), "Out, per million")
                    }
                    let traits = Self.traits(of: model)
                    if !traits.isEmpty {
                        // All of them if they fit on the line, else the first few.
                        ViewThatFits(in: .horizontal) {
                            traitRow(traits)
                            traitRow(Array(traits.prefix(3)))
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else if !app.models.isEmpty {
                    Text("Not in OpenRouter's catalogue right now. It's still sent as-is; pick another if requests fail.")
                        .font(.footnote)
                        .foregroundStyle(Color.qDanger)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsCard()
            .contentShape(.rect(cornerRadius: Radius.l))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .accessibilityHint("Chooses the model new chats start with")
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(value)
                .displayFont { .system(.body, weight: .semibold, design: $0).monospacedDigit() }
                .foregroundStyle(Color.qInk)
            Text(caption)
                .font(.caption)
                .foregroundStyle(Color.qInk2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var titleDetail: String {
        switch app.settings.chatTitles ?? .smart {
        case .smart: "A short name, written once the first reply is in"
        case .firstMessage: "Your opening line, trimmed"
        case .off: "“New chat” until you rename it"
        }
    }

    private var housekeepingFooter: Text? {
        if !app.models.isEmpty && app.model(app.settings.memory.extractionModelId) == nil {
            return Text("This model isn't in the catalogue, so titles and memory will fail until you pick one that exists.")
                .foregroundStyle(Color.qDanger)
        }
        return nil
    }
}

// MARK: - Personas

/// The global prompt, set like a quotation, and your personas, each a row you open to edit or hold
/// for more.
struct PromptsSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Preset? = nil
    @State private var share: SharedFile? = nil
    @State private var importing = false

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Personas") {
            SettingsGroup(label: "Global prompt", detail: app.settings.globalSystemPrompt.isEmpty ? "None" : "In use",
                          footer: Text("Sent at the start of every chat that has no persona or prompt of its own. Personas and per-chat prompts replace it.")) {
                NavigationLink {
                    PromptEditorView(title: "Global system prompt", text: $app.settings.globalSystemPrompt,
                                     placeholder: "Sent at the start of every chat that has no persona or prompt of its own.",
                                     footer: "Personas and per-chat prompts replace this one.")
                } label: {
                    globalPrompt
                }
                .buttonStyle(.row)
            }

            SettingsGroup(label: "Personas", detail: app.presets.isEmpty ? nil : "\(app.presets.count)",
                          footer: Text("A persona is a saved system prompt, optionally with its own model and settings. Hold the compose button to start a chat with one; hold a persona here for more.")) {
                if app.presets.isEmpty {
                    Text("None yet. Keep a voice you return to (an editor, a tutor, a terse engineer) and start chats in it.")
                        .displayFont { .system(.subheadline, design: $0).italic() }
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, Space.l)
                }
                ForEach(app.presets) { p in
                    Button { editing = p } label: { PersonaRow(preset: p) }
                        .buttonStyle(.row)
                        .contextMenu {
                            Button { app.startNewChat(persona: p) } label: { Label("New chat with \(p.name)", systemImage: "square.and.pencil") }
                            Button { app.duplicatePreset(p) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Divider()
                            Button(role: .danger) { app.deletePreset(p.id) } label: { Label("Delete", systemImage: "trash") }
                        }
                }
                Button { editing = Preset() } label: {
                    HStack(spacing: Space.m) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.qAccent)
                            .frame(width: 42, height: 42)
                            .background(Color.qAccentSoft, in: .rect(cornerRadius: Radius.m, style: .continuous))
                        Text("New persona")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Color.qAccent)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Space.m)
                    .contentShape(.rect)
                }
                .buttonStyle(.row)
            }
        }
        .animation(Motion.standard, value: app.presets)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("Import personas", systemImage: "square.and.arrow.down") }
                    Button {
                        do {
                            share = SharedFile(url: try app.exportPresets())
                        } catch {
                            app.toasts.show("Couldn't make the file to share", symbol: "exclamationmark.triangle")
                        }
                    } label: { Label("Export personas", systemImage: "square.and.arrow.up") }
                    .disabled(app.presets.isEmpty)
                } label: { Image(systemName: "ellipsis") }
                .barGlyph()
                .accessibilityLabel("Import or export")
            }
        }
        .sheet(item: $editing) { p in PersonaEditor(preset: p) }
        .sheet(item: $share) { f in ShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
        // Any file, as for a backup: what's inside is checked, and the file is read off the main
        // thread, fetched first if it's only in the cloud.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task {
                    do {
                        let data = try await PickedFile.read(url)
                        let n = try app.importPresets(data)
                        app.toasts.show("Imported \(n) persona\(n == 1 ? "" : "s")", symbol: "person.crop.rectangle.stack")
                    } catch {
                        app.toasts.show(error.localizedDescription, symbol: "exclamationmark.triangle")
                    }
                }
            case .failure(let error):
                app.toasts.show("Couldn't open that file: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
            }
        }
    }

    /// The prompt itself, a few lines of it, beside a rule in the accent like a pull quote.
    private var globalPrompt: some View {
        let prompt = app.settings.globalSystemPrompt
        return HStack(alignment: .top, spacing: Space.m) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.qAccent.opacity(prompt.isEmpty ? 0.25 : 0.6))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: Space.s) {
                Text(prompt.isEmpty ? "No global prompt yet" : prompt)
                    .displayFont { .system(.subheadline, design: $0) }
                    .foregroundStyle(prompt.isEmpty ? Color.qInk2 : Color.qInk)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Text(prompt.isEmpty ? "Tap to write one" : "\(prompt.count.formatted()) characters · about \(Tokens.estimate(prompt).formatted()) tokens")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.qInk2)
                .padding(.top, Space.xxs)
        }
        .padding(.vertical, Space.l)
        .contentShape(.rect)
    }
}

private struct PersonaRow: View {
    let preset: Preset
    @Environment(AppModel.self) private var app

    /// How many chats speak in this voice.
    private var usage: String {
        let n = app.chats.filter { $0.systemPromptId == preset.id }.count
        return n == 0 ? "Not used yet" : "In \(n) chat\(n == 1 ? "" : "s")"
    }

    var body: some View {
        HStack(spacing: Space.m) {
            Text(preset.icon?.isEmpty == false ? preset.icon! : "◦")
                .font(.title3)
                .frame(width: 42, height: 42)
                .background(Color.qAccentSoft, in: .rect(cornerRadius: Radius.m, style: .continuous))
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.s) {
                    Text(preset.name.isEmpty ? "Untitled" : preset.name)
                        .displayFont { .system(.body, weight: .semibold, design: $0) }
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    if let m = preset.modelId {
                        Text(app.model(m)?.shortName ?? app.modelName(m))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xs)
                            .background(Color.qInk2.opacity(0.12), in: .capsule)
                    }
                }
                Text(preset.systemPrompt.isEmpty ? "No prompt" : preset.systemPrompt)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(usage)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.qInk2.opacity(0.85))
                    .padding(.top, 1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.qInk2)
        }
        .padding(.vertical, Space.m)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Create or edit a persona: icon, name, prompt, optional pinned model, and the settings it sets.
struct PersonaEditor: View {
    let preset: Preset
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Preset()
    @State private var loaded = false
    @State private var pickModel = false
    @State private var confirmDelete = false

    private var isNew: Bool { !app.presets.contains(where: { $0.id == preset.id }) }

    var body: some View {
        NavigationStack {
            SettingsPage(title: isNew ? "New persona" : "Edit persona", inlineTitle: true) {
                HStack(spacing: Space.l) {
                    TextField("◦", text: Binding(get: { draft.icon ?? "" }, set: { draft.icon = String($0.prefix(2)) }))
                        .font(.title)
                        .multilineTextAlignment(.center)
                        .frame(width: 60, height: 60)
                        .background(Color.qAccentSoft, in: .rect(cornerRadius: Radius.l, style: .continuous))
                        .accessibilityLabel("Icon, one emoji")
                    TextField("Name", text: $draft.name)
                        .displayFont { .system(.title2, weight: .semibold, design: $0) }
                        .foregroundStyle(Color.qInk)
                }
                .padding(Space.l)
                .settingsCard()

                SettingsGroup(label: "System prompt",
                              footer: Text("\(draft.systemPrompt.count.formatted()) characters · about \(Tokens.estimate(draft.systemPrompt).formatted()) tokens")
                                .monospacedDigit()) {
                    ZStack(alignment: .topLeading) {
                        if draft.systemPrompt.isEmpty {
                            Text("You are…")
                                .foregroundStyle(Color.qInk2.opacity(0.7))
                                .padding(.top, Space.s)
                                .padding(.leading, Space.xs)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $draft.systemPrompt)
                            .frame(minHeight: 180)
                            .scrollContentBackground(.hidden)
                    }
                    .padding(.vertical, Space.s)
                }

                SettingsGroup(label: "Model") {
                    Button { pickModel = true } label: {
                        LinkRow(title: "Pinned model",
                                detail: draft.modelId == nil ? "Uses whichever model the chat has" : nil,
                                value: draft.modelId.map { app.model($0)?.shortName ?? app.modelName($0) })
                    }
                    .buttonStyle(.row)
                    if draft.modelId != nil {
                        Button {
                            withAnimation(Motion.quick) { draft.modelId = nil }
                        } label: {
                            Text("Don't pin a model")
                                .foregroundStyle(Color.qAccent)
                                .padding(.vertical, Space.m)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.row)
                    }
                }

                ParamsEditor(model: app.model(draft.modelId ?? app.settings.defaultModelId),
                             target: $draft.settings,
                             base: app.settings.globalSettings)

                if !isNew {
                    SettingsGroup {
                        actionRow("New chat with this persona", symbol: "square.and.pencil") {
                            app.startNewChat(persona: draft)
                            dismiss()
                        }
                        actionRow("Duplicate", symbol: "plus.square.on.square") {
                            app.duplicatePreset(draft)
                            dismiss()
                        }
                        actionRow("Delete persona", symbol: "trash", destructive: true) { confirmDelete = true }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var p = draft
                        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        app.savePreset(p)
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !loaded else { return }
                draft = preset
                loaded = true
            }
            .sheet(isPresented: $pickModel) {
                ModelPickerView(title: "Persona model", selected: draft.modelId) { id in draft.modelId = id }
            }
            .confirmationDialog("Delete \(draft.name.isEmpty ? "this persona" : draft.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .danger) {
                    app.deletePreset(preset.id)
                    dismiss()
                }
            } message: {
                Text("Chats that use it keep their messages and fall back to the global prompt.")
            }
        }
        .interactiveDismissDisabled(draft != preset && loaded)
    }

    private func actionRow(_ title: String, symbol: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .foregroundStyle(destructive ? Color.qDanger : Color.qAccent)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.row)
    }
}

// MARK: - Memory settings

/// How much is remembered, as a headline with its budget beneath, then how memory behaves.
private struct MemorySettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var pickModel = false

    var body: some View {
        @Bindable var app = app
        let total = MemoryLogic.totalChars(app.memory)
        let budget = app.settings.memory.maxInjectedChars
        SettingsPage(title: "Memory") {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(app.settings.memory.enabled ? "Remembered" : "Memory is off")
                        .font(.caption.weight(.semibold))
                        .tracking(1.1)
                        .textCase(.uppercase)
                        .foregroundStyle(app.settings.memory.enabled ? Color.qAccent : Color.qInk2)
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(app.memory.count.formatted())
                            .displayFont { .system(size: 46, weight: .semibold, design: $0).monospacedDigit() }
                            .tracking(-0.8)
                            .foregroundStyle(Color.qInk)
                            .contentTransition(.numericText(value: Double(app.memory.count)))
                        Text(app.memory.count == 1 ? "fact" : "facts")
                            .displayFont { .system(.title3, design: $0) }
                            .foregroundStyle(Color.qInk2)
                    }
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    MeterBar(fraction: Double(total) / Double(max(1, budget)), warn: total > budget, height: 6)
                    Text(total > budget
                         ? "\(total.formatted()) characters, more than the \(budget.formatted()) a chat takes: the most relevant go in"
                         : "\(total.formatted()) of \(budget.formatted()) characters go into each chat")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                }
                if let mix = memoryMix {
                    Text(mix)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let latest = app.memory.filter({ !$0.disabled }).max(by: { $0.updatedAt < $1.updatedAt }) {
                    // The newest thing it knows, set like a pull quote.
                    HStack(alignment: .top, spacing: Space.m) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.qAccent.opacity(0.5))
                            .frame(width: 3)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(latest.text)
                                .displayFont { .system(.subheadline, design: $0).italic() }
                                .foregroundStyle(Color.qInk)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Latest · \(latest.category.singular) · \(Fmt.relative(latest.updatedAt))")
                                .font(.caption)
                                .foregroundStyle(Color.qInk2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                NavigationLink(value: Route.memory) {
                    Label("Open memory", systemImage: "brain")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.qOnAccent)
                        .padding(.horizontal, Space.l)
                        .frame(minHeight: 38)
                        .background(Color.qAccent, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsCard()

            SettingsGroup(label: "Behaviour", footer: footer) {
                SettingRow("Use memory", help: "Put remembered facts into chats, inside a <user_memory> block in the system message, with an instruction not to announce it.") {
                    Toggle("Use memory", isOn: $app.settings.memory.enabled).labelsHidden()
                }
                SettingRow("Extract automatically", help: "After replies, quietly ask the memory model to note durable facts you stated. Runs at most once per three exchanges or thirty seconds, after the reply, and never delays the chat.") {
                    Toggle("Extract automatically", isOn: $app.settings.memory.autoExtract).labelsHidden()
                }
                .disabled(!app.settings.memory.enabled)
                .opacity(app.settings.memory.enabled ? 1 : 0.5)
                Button { pickModel = true } label: {
                    LinkRow(title: "Memory model", value: app.model(app.settings.memory.extractionModelId)?.shortName ?? app.modelName(app.settings.memory.extractionModelId))
                }
                .buttonStyle(.row)
                SettingRow("Budget per chat", help: "How many characters of memory go into each request. Pinned facts always go in; the rest are chosen by relevance to your latest message, then recency.") {
                    Text(budget.formatted())
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.qInk)
                        .contentTransition(.numericText(value: Double(budget)))
                } below: {
                    ParamSlider(value: Binding(get: { Double(app.settings.memory.maxInjectedChars) },
                                               set: { app.settings.memory.maxInjectedChars = Int($0) }),
                                range: 200...20_000, step: 200, mark: 2000, ends: ("Lean", "Generous"),
                                label: "Budget per chat", format: { "\(Int($0).formatted()) characters" })
                }
            }
        }
        .sheet(isPresented: $pickModel) {
            ModelPickerView(title: "Memory model", selected: app.settings.memory.extractionModelId) { id in app.settings.memory.extractionModelId = id }
        }
    }

    /// What it knows, by kind, the biggest first, and how many are pinned.
    private var memoryMix: String? {
        guard !app.memory.isEmpty else { return nil }
        var parts = MemoryCategory.allCases
            .map { c in (c, app.memory.filter { $0.category == c }.count) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .map { "\($0.0.title) \($0.1)" }
        let pinned = app.memory.filter(\.pinned).count
        if pinned > 0 { parts.append("\(pinned) pinned") }
        return parts.joined(separator: " · ")
    }

    private var footer: Text {
        if !app.models.isEmpty && app.model(app.settings.memory.extractionModelId) == nil {
            return Text("This model isn't in the catalogue, so extraction and titles will fail until you pick one that exists.")
                .foregroundStyle(Color.qDanger)
        }
        return Text("Each extraction is a small call to the memory model. Turn memory off for a single chat from its settings (incognito).")
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // What the controls and the preview show. They move the moment you choose; the app as a whole
    // follows a beat later, under a cross-fade (see `AppearanceChange`).
    @State private var theme: AppTheme = .quire
    @State private var mode: ThemeChoice = .dark
    @State private var face: Typeface = .geist
    @State private var geist: GeistStyle = .sans
    @State private var replyFace: ReadingFace = .sans
    @State private var size: ReadingSize = .standard
    @State private var density = "comfortable"
    @State private var strength = UISettings.defaultTextStrength
    @State private var loaded = false
    @State private var strengthCommit: Task<Void, Never>? = nil

    private var replyDesign: Face {
        UISettings.replyFace(typeface: face, style: geist, reading: replyFace)
    }

    /// The two faces replies can be set in under this typeface.
    private var replyOptions: [(value: ReadingFace, label: String)] {
        [(.serif, UISettings.replyFace(typeface: face, style: geist, reading: .serif).name),
         (.sans, UISettings.replyFace(typeface: face, style: geist, reading: .sans).name)]
    }

    var body: some View {
        @Bindable var app = app
        SettingsPage(title: "Appearance") {
            labelled("Preview") {
                ReadingPreview(replyDesign: replyDesign, titleName: face.face(geist).name,
                               size: size, compact: density == "compact", ink: strength)
                    .environment(\.displayFace, face.face(geist))
                    .padding(Space.xl)
                    .settingsCard()
                    .animation(reduceMotion ? nil : Motion.standard, value: size)
                    .animation(reduceMotion ? nil : Motion.standard, value: density)
            }

            labelled("Theme") {
                VStack(alignment: .leading, spacing: Space.m) {
                    ThemePicker(selection: theme) { picked in
                        AppearanceChange.apply {
                            theme = picked
                            ThemeStore.shared.use(picked)
                            app.settings.ui.colorTheme = picked
                        }
                    }
                    ChoiceStrip(options: ThemeChoice.allCases.map { (value: $0, label: $0.label) },
                                selection: deferred($mode) { app.settings.ui.theme = $0 }, label: "Light or dark")
                }
            }

            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Typeface").padding(.horizontal, Space.l)
                TypefacePicker(selection: face, geist: geist) { picked in
                    // Coming to Geist from another typeface starts at its Sans cut. Builds before
                    // 1.9.3 saved Serif as the cut whatever the typeface, so the cut on file was
                    // rarely one anybody chose.
                    let cut: GeistStyle = picked == .geist && face != .geist ? .sans : geist
                    // Replies follow the typeface; they can be set apart again below.
                    let reading: ReadingFace = picked == .geist ? cut.readingFace : (picked == .newYork ? .serif : .sans)
                    AppearanceChange.apply {
                        face = picked
                        geist = cut
                        replyFace = reading
                        app.settings.ui.typeface = picked
                        app.settings.ui.geistStyle = cut
                        app.settings.ui.readingFace = reading
                    }
                }
                if face == .geist {
                    GeistCutPicker(selection: geist) { picked in
                        AppearanceChange.apply {
                            geist = picked
                            replyFace = picked.readingFace
                            app.settings.ui.geistStyle = picked
                            app.settings.ui.readingFace = picked.readingFace
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: -6)))
                }
                Text(face.blurb)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.xs)
                    .contentTransition(.opacity)
                    .animation(Motion.quick, value: face)
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.reveal, value: face == .geist)

            SettingsGroup(label: "Reading",
                          footer: Text("Replies follow the typeface unless you set them apart: SF Pro titles over New York replies reads like a magazine. Reply size is relative to the system text size, so it follows Dynamic Type.")) {
                SettingRow("Replies in") { EmptyView() } below: {
                    ChoiceStrip(options: replyOptions,
                                selection: deferred($replyFace) { app.settings.ui.readingFace = $0 }, label: "Replies in")
                }
                SettingRow("Reply size", detail: size.label) { EmptyView() } below: {
                    SizeStrip(size: deferred($size) { app.settings.ui.fontScale = $0.scale })
                }
                SettingRow("Density") { EmptyView() } below: {
                    ChoiceStrip(options: [(value: "comfortable", label: "Comfortable"), (value: "compact", label: "Compact")],
                                selection: deferred($density) { app.settings.ui.density = $0 }, label: "Density")
                }
                SettingRow("Text strength", detail: "\(Int((strength * 100).rounded()))%",
                           help: "How strongly a reply's running text is inked. Bold always stays at full strength, so it stands out either way.") {
                    if abs(strength - UISettings.defaultTextStrength) >= 0.005 {
                        Button("Default") {
                            Haptics.selection()
                            withAnimation(Motion.standard) { strength = UISettings.defaultTextStrength }
                        }
                        .font(.footnote.weight(.semibold))
                        .tint(Color.qAccent)
                        .buttonStyle(.borderless)
                        .transition(.opacity)
                    }
                } below: {
                    ParamSlider(value: $strength, range: 0.6...1, step: 0.01,
                                mark: UISettings.defaultTextStrength, ends: ("Soft", "Strong"), label: "Text strength",
                                format: { "\(Int(($0 * 100).rounded())) percent" })
                }
            }

            SettingsGroup(label: "Behaviour",
                          footer: Text("Reasoning traces stay open while the model is still thinking either way. With a hardware keyboard, Shift-Return adds a line.")) {
                toggleRow("Context window", isOn: $app.settings.ui.showContext,
                          help: "Once a chat has begun, a ring in the top corner shows how much of the model's context it fills. Tap it to see what fills it, square by square: instructions, memory, your messages, replies, images and files.")
                toggleRow("Recent models", isOn: $app.settings.ui.recentModels,
                          help: "The model window above the message box also lists the last three models you've used, each a tap away. Off, it shows the model, its thinking levels and the way into every model.")
                toggleRow("Site icons", isOn: $app.settings.ui.siteIcons,
                          help: "Each source a reply cites shows its site's icon beside its name. Icons come from DuckDuckGo's icon service, which is told the site's address and nothing else. Off, none are fetched.")
                SettingRow("Tell me when a reply is done",
                           help: "When a reply finishes while you're away from Quire, a notification says so, with its first lines; tap it to open the chat. Never while you're in Quire. iOS asks first.") {
                    Toggle("Tell me when a reply is done", isOn: Binding(get: { app.settings.ui.notifyReplies }, set: { on in
                        guard on else {
                            app.settings.ui.notifyReplies = false
                            return
                        }
                        Task {
                            if await ReplyNotices.authorize() {
                                app.settings.ui.notifyReplies = true
                            } else {
                                app.toasts.show("Notifications are off for Quire in iOS Settings", symbol: "bell.slash")
                            }
                        }
                    }))
                    .labelsHidden()
                }
                toggleRow("Show reasoning by default", isOn: $app.settings.ui.showReasoningByDefault)
                toggleRow("Show costs", isOn: $app.settings.ui.showCosts)
                toggleRow("Haptics", isOn: $app.settings.ui.hapticsEnabled)
                toggleRow("Return sends on a hardware keyboard", isOn: $app.settings.ui.sendOnEnter)
            }
        }
        .onAppear {
            guard !loaded else { return }
            let ui = app.settings.ui
            // The saved look goes in as the page is first drawn, so no control animates its way
            // from the starting values above to it.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                theme = ui.colorTheme
                mode = ui.theme
                face = ui.typeface
                geist = ui.geistStyle
                replyFace = ui.readingFace
                size = ReadingSize(scale: ui.fontScale)
                density = ui.density
                strength = ui.textStrength
                loaded = true
            }
        }
        // Dragging only moves the preview; the replies everywhere else catch up once you let go.
        .onChange(of: strength) { _, value in
            strengthCommit?.cancel()
            strengthCommit = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                app.settings.ui.textStrength = value
            }
        }
    }

    /// The control and the preview take the value straight away; the app takes it a beat later,
    /// under a cross-fade.
    private func deferred<Value>(_ local: Binding<Value>, apply: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: { local.wrappedValue }, set: { value in
            AppearanceChange.apply {
                local.wrappedValue = value
                apply(value)
            }
        })
    }

    private func labelled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: label).padding(.horizontal, Space.l)
            content()
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>, help: String? = nil) -> some View {
        SettingRow(title, help: help) { Toggle(title, isOn: isOn).labelsHidden() }
    }
}

/// The four themes as paint cards, two by two: each one's colours run dark to light across its
/// swatch, with its name and what it's made of beneath. The ring slides to the one you pick, and
/// the app re-colours around you as it does.
struct ThemePicker: View {
    let selection: AppTheme
    let pick: (AppTheme) -> Void
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Grid(horizontalSpacing: Space.m, verticalSpacing: Space.m) {
            GridRow {
                card(.quire)
                card(.velvet)
            }
            GridRow {
                card(.amethyst)
                card(.pitch)
            }
        }
    }

    private func card(_ theme: AppTheme) -> some View {
        let on = theme == selection
        let swatch = theme.palette.swatch
        let shape = RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
        return Button {
            guard !on else { return }
            Haptics.selection()
            pick(theme)
        } label: {
            VStack(alignment: .leading, spacing: Space.m) {
                LinearGradient(stops: [.init(color: swatch[0], location: 0.05),
                                       .init(color: swatch[1], location: 0.55),
                                       .init(color: swatch[2], location: 1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 72)
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: -6) {
                            ForEach(0..<3, id: \.self) { i in
                                Circle()
                                    .fill(swatch[i])
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                            }
                        }
                        .padding(Space.s)
                    }
                    .clipShape(.rect(cornerRadius: Radius.l - Space.s, style: .continuous))
                HStack(alignment: .center, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(theme.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.qInk)
                        Text(theme.detail)
                            .font(.caption2)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 0)
                    if on {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.qAccent)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, Space.xs)
            }
            .padding(Space.s)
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
        .animation(reduceMotion ? nil : Motion.bouncy, value: on)
        .accessibilityLabel(theme.name)
        .accessibilityValue(theme.detail)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The typeface, chosen from three specimens side by side. Each card sets "Aa" in its own face
/// over its name and a word for its character; the accent ring slides to the one you pick, and
/// the whole app changes with it.
struct TypefacePicker: View {
    let selection: Typeface
    /// Geist's card shows its chosen cut.
    let geist: GeistStyle
    let pick: (Typeface) -> Void
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.m) {
            ForEach(Typeface.allCases, id: \.self) { face in
                card(face, on: face == selection)
            }
        }
    }

    private func card(_ face: Typeface, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
        let cut = face.face(geist)
        return Button {
            guard !on else { return }
            Haptics.selection()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.bouncy) { pick(face) }
        } label: {
            VStack(spacing: Space.xs) {
                Text("Aa")
                    .font(.system(size: 34, weight: .semibold, design: cut))
                    .foregroundStyle(on ? Color.qAccent : Color.qInk)
                    .frame(height: 46)
                Text(face.shortName)
                    .font(.system(.footnote, design: cut).weight(.semibold))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(face.character)
                    .font(.system(.caption2, design: cut))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Color.qInk2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Space.m)
            .padding(.bottom, Space.l)
            .background {
                if on {
                    shape.fill(Color.qAccentSoft)
                        .overlay { shape.strokeBorder(Color.qAccent, lineWidth: 1.5) }
                        .matchedGeometryEffect(id: "ring", in: ring)
                } else {
                    CardSurface(radius: Radius.l)
                }
            }
            .overlay(alignment: .topTrailing) {
                if on {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.qAccent)
                        .padding(Space.s)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(face.name)
        .accessibilityValue(face.character)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Geist's four cuts, in a menu that drops down from a card showing the chosen one in itself.
private struct GeistCutPicker: View {
    let selection: GeistStyle
    let pick: (GeistStyle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.m) {
                Text("Cut")
                    .foregroundStyle(Color.qInk)
                Spacer(minLength: 8)
                Menu {
                    Picker("Cut", selection: Binding(get: { selection }, set: { s in
                        guard s != selection else { return }
                        Haptics.selection()
                        pick(s)
                    })) {
                        ForEach(GeistStyle.allCases, id: \.self) { s in
                            Text(s == .sans ? "\(s.name) (default)" : s.name).tag(s)
                        }
                    }
                } label: {
                    HStack(spacing: Space.s) {
                        Text(selection.name)
                            .font(.system(.subheadline, design: selection.face).weight(.medium))
                            .foregroundStyle(Color.qInk)
                            .contentTransition(.opacity)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.qInk2)
                    }
                    .padding(.horizontal, Space.m)
                    .frame(minHeight: 36)
                    .background(Color.qSunken, in: .capsule)
                    .contentShape(.capsule)
                }
                .accessibilityLabel("Geist cut")
                .accessibilityValue(selection.name)
            }
            Text(selection.blurb)
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .settingsCard()
        .animation(Motion.quick, value: selection)
    }
}

/// Reply size as five A's, each a size up from the last.
private struct SizeStrip: View {
    @Binding var size: ReadingSize
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.xxs) {
            ForEach(ReadingSize.allCases) { s in
                let on = s == size
                Button {
                    guard !on else { return }
                    Haptics.selection()
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.bouncy) { size = s }
                } label: {
                    Text("A")
                        .font(.system(size: 12 + CGFloat(s.rawValue + 1) * 2.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.qOnAccent : Color.qInk2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background {
                            if on {
                                Capsule()
                                    .fill(Color.qAccent)
                                    .matchedGeometryEffect(id: "size", in: ns)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(Space.xs)
        .background(Color.qSunken, in: .capsule)
    }
}

/// A live sample: a title in the typeface over a reply in its face, at the chosen size and
/// strength, and a message of yours beneath.
private struct ReadingPreview: View {
    let replyDesign: Face
    let titleName: String
    let size: ReadingSize
    let compact: Bool
    let ink: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? Space.s : Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Quire")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.qAccent)
                Text("A gathering of sheets")
                    .displayFont { .system(.title3, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
            }
            Text(Inline.attributed("A quire is **a gathering of sheets** folded and bound together, the unit a book is sewn from. Replies here are set like pages: one column, *generous leading*, and a single accent for what's alive."))
                .font(.system(.body, design: replyDesign))
                .lineSpacing(5)
                .foregroundStyle(Color.qInkStrong.opacity(ink))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                Spacer(minLength: 40)
                Text("Which typeface reads best?")
                    .font(.body)
                    .foregroundStyle(Color.qInk)
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                    .card(radius: Radius.l, fill: .qBase)
            }
        }
        .environment(\.dynamicTypeSize, size.apply(to: typeSize))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview: titles in \(titleName), replies in \(replyDesign.name), \(size.label)")
    }
}

// MARK: - Data

private struct DataSettings: View {
    @Environment(AppModel.self) private var app
    @State private var includeKey = false
    @State private var share: SharedFile? = nil
    /// Files is up, for a backup to import.
    @State private var importing = false
    /// A picked file being read and checked.
    @State private var reading = false
    /// A backup read and checked, waiting to be merged or to replace what's here.
    @State private var pending: PendingBackup? = nil
    /// Which import is under way.
    @State private var restoring: Restore? = nil
    @State private var confirmReplace = false
    @State private var confirmWipe = false
    @State private var busy = false
    @State private var messageCount = 0
    @State private var bytes = 0

    var body: some View {
        SettingsPage(title: "Data & backup") {
            headline
            if let pending {
                pendingGroup(pending)
                    .transition(.opacity)
            }
            SettingsGroup(label: "Backup", footer: Text(backupFooter)) {
                SettingRow("Include the API key",
                           help: "Puts your OpenRouter key in the file, so a restore on another iPhone connects at once. Anyone with the file can then use the key: keep it somewhere private.") {
                    Toggle("Include the API key", isOn: $includeKey).labelsHidden()
                }
                Button { importing = true } label: {
                    ActionRow(title: "Import a backup", detail: "See what's in it, then merge it with what's here or replace it",
                              symbol: "square.and.arrow.down", busy: reading)
                }
                .buttonStyle(.row)
                .disabled(reading || restoring != nil)
            }
            SettingsGroup(label: "Maintenance",
                          footer: Text("Erasing removes every chat, persona, memory fact, setting and the key from this iPhone.")) {
                Button {
                    Task {
                        await app.clearModelCache()
                        if let problem = app.modelsError {
                            app.toasts.show("Couldn't refresh the model list: \(problem)", symbol: "exclamationmark.triangle")
                        } else {
                            app.toasts.show("Model list refreshed", symbol: "arrow.clockwise")
                        }
                    }
                } label: {
                    ActionRow(title: "Refresh the model catalogue", detail: "Fetches OpenRouter's list afresh", symbol: "arrow.clockwise")
                }
                .buttonStyle(.row)
                Button { confirmWipe = true } label: {
                    ActionRow(title: "Erase everything", symbol: "trash", danger: true)
                }
                .buttonStyle(.row)
            }
        }
        .task { await measure() }
        // "Last exported" moves when the backup has gone somewhere, not when the sheet opens.
        .sheet(item: $share) { f in
            ShareSheet(items: [f.url], onShared: { app.noteBackedUp() }).presentationDetents([.medium, .large])
        }
        // Any file, not only those iOS calls JSON: a backup handed on through another app can come
        // back under another name, and what's inside is checked either way. What's in it is then
        // set out on this page, with the choice beside it, rather than in a dialog raised as Files
        // closes, which iOS can decline to show while Files is still on its way out.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): read(url)
            case .failure(let error):
                app.toasts.show("Couldn't open that file: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
            }
        }
        .sheet(isPresented: $confirmReplace) {
            TypedConfirmSheet(title: "Replace everything?",
                              message: "Chats, memory, personas and settings on this iPhone are deleted first, then the backup is restored. Your API key (if you have one here) and API base URL stay as they are.",
                              word: "replace", actionLabel: "Replace") {
                runImport(replace: true)
            }
        }
        .sheet(isPresented: $confirmWipe) {
            TypedConfirmSheet(title: "Erase everything?",
                              message: "Chats, memory, personas, settings and the API key on this iPhone are erased. Export first if you want any of it.",
                              word: "erase", actionLabel: "Erase") {
                Task { await app.wipeEverything() }
            }
        }
    }

    private var backupFooter: String {
        "Export everything (above) makes one JSON file of chats, memory, personas, projects and settings, in the Quire web app's format, so backups move between the two in either direction."
    }

    // MARK: Import

    private enum Restore { case merge, replace }

    /// A picked backup that has been read and checked, waiting on what to do with it.
    private struct PendingBackup {
        let name: String
        let bundle: BackupBundle

        /// What's in it: how much of each kind, when it was made, and anything left out.
        var contents: String {
            let b = bundle
            var kinds = [Self.count(b.chats.count, "chat", "chats"), Self.count(b.messages.count, "message", "messages")]
            if !b.memory.isEmpty { kinds.append(Self.count(b.memory.count, "fact", "facts")) }
            if !b.presets.isEmpty { kinds.append(Self.count(b.presets.count, "persona", "personas")) }
            if !b.folders.isEmpty { kinds.append(Self.count(b.folders.count, "project", "projects")) }
            var lines = [kinds.joined(separator: ", ")]
            if b.exportedAt > 0 {
                lines.append("Made \(Date(timeIntervalSince1970: b.exportedAt / 1000).formatted(date: .abbreviated, time: .shortened))")
            }
            if let key = b.settings?.apiKey, !key.isEmpty { lines.append("Holds an API key") }
            if b.unreadable > 0 {
                lines.append("\(Self.count(b.unreadable, "entry", "entries")) in it can't be read and will be left out")
            }
            return lines.joined(separator: "\n")
        }

        private static func count(_ n: Int, _ one: String, _ many: String) -> String {
            "\(n.formatted()) \(n == 1 ? one : many)"
        }
    }

    /// The backup that was picked, what's in it, and the choice of what to do with it.
    private func pendingGroup(_ p: PendingBackup) -> some View {
        SettingsGroup(label: "Backup to import",
                      footer: Text("Merging adds the file's chats, personas, projects and memory to what's here, updating chats with the same id, and leaves your settings alone. Replacing deletes what's here first and takes the file's settings too, and its API key only if this iPhone has none. A file never changes where requests are sent.")) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(p.name)
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(p.contents)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button { runImport(replace: false) } label: {
                ActionRow(title: "Merge with what's here", symbol: "arrow.triangle.merge", busy: restoring == .merge)
            }
            .buttonStyle(.row)
            Button { confirmReplace = true } label: {
                ActionRow(title: "Replace everything", symbol: "arrow.counterclockwise", danger: true, busy: restoring == .replace)
            }
            .buttonStyle(.row)
            Button {
                withAnimation(Motion.standard) { pending = nil }
            } label: {
                ActionRow(title: "Don't import it", symbol: "xmark")
            }
            .buttonStyle(.row)
        }
        .disabled(restoring != nil)
    }

    /// Reads and checks the picked file, off the main thread, then sets out what's in it.
    private func read(_ url: URL) {
        reading = true
        Task {
            defer { reading = false }
            do {
                let bundle = try await PickedFile.backup(url)
                Haptics.selection()
                withAnimation(Motion.standard) { pending = PendingBackup(name: url.lastPathComponent, bundle: bundle) }
                UIAccessibility.post(notification: .announcement, argument: "Backup read. Merge it, replace everything with it, or leave it.")
            } catch {
                Haptics.warning()
                app.toasts.show(error.localizedDescription, symbol: "exclamationmark.triangle")
            }
        }
    }

    // MARK: Headline

    /// What's on this iPhone, set out like the other pages' headlines: how much room it takes, what
    /// it's made of, and when it was last backed up, with the export a tap away.
    private var headline: some View {
        let last = app.settings.lastExportAt ?? 0
        let stale = last <= 0 || (nowMs() - last) > 30 * 86_400_000
        return VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("On this iPhone")
                    .font(.caption.weight(.semibold))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.qAccent)
                Text(Fmt.bytes(bytes))
                    .displayFont { .system(size: 46, weight: .semibold, design: $0).monospacedDigit() }
                    .tracking(-0.8)
                    .foregroundStyle(Color.qInk)
                    .contentTransition(.numericText(value: Double(bytes)))
                Text("In Quire's private storage, which iOS includes in your iPhone backups")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 0) {
                figure(app.chats.count, "Chats")
                Spacer(minLength: 8)
                figure(messageCount, "Messages")
                Spacer(minLength: 8)
                figure(app.memory.count, "Facts")
                Spacer(minLength: 8)
                figure(app.presets.count, "Personas")
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: stale ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(stale ? Color.qWarn : Color.qAccent)
                    .accessibilityHidden(true)
                Text(last > 0 ? "Last exported \(Fmt.relative(last))" : "Never exported")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk)
            }
            .accessibilityElement(children: .combine)
            Button(action: export) {
                HStack(spacing: Space.s) {
                    if busy { ProgressView().controlSize(.small).tint(Color.qOnAccent) } else { Image(systemName: "square.and.arrow.up") }
                    Text(busy ? "Exporting…" : "Export everything")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.qOnAccent)
                .padding(.horizontal, Space.l)
                .frame(minHeight: 38)
                .background(Color.qAccent, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.pressable)
            .disabled(busy)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
    }

    private func figure(_ value: Int, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(value.formatted())
                .displayFont { .system(.body, weight: .semibold, design: $0).monospacedDigit() }
                .foregroundStyle(Color.qInk)
                .contentTransition(.numericText(value: Double(value)))
            Text(caption)
                .font(.caption)
                .foregroundStyle(Color.qInk2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func export() {
        Task {
            busy = true
            defer { busy = false }
            do {
                share = SharedFile(url: try await app.exportBackup(includeKey: includeKey))
                Haptics.success()
            } catch {
                app.toasts.show(error.localizedDescription, symbol: "exclamationmark.triangle")
            }
        }
    }

    private func measure() async {
        await app.store.flush()
        bytes = app.store.diskUsage()
        messageCount = app.chats.reduce(0) { $0 + app.allMessages($1.id).count }
    }

    private func runImport(replace: Bool) {
        guard let pending, restoring == nil else { return }
        restoring = replace ? .replace : .merge
        Task {
            let r = await app.importBackup(pending.bundle, replace: replace)
            restoring = nil
            withAnimation(Motion.standard) { self.pending = nil }
            Haptics.success()
            var said = "Imported \(r.chats) chats, \(r.messages) messages, \(r.memory) facts"
            if r.unreadable > 0 { said += ". \(r.unreadable) entries in the file couldn't be read and were left out" }
            // What the file asked for and didn't get, so nothing is left a mystery.
            if let host = r.skippedBaseURL.flatMap({ URL(string: $0)?.host() }) {
                said += ". Its API base URL (\(host)) was not applied"
            } else if r.skippedKey {
                said += app.apiKey == nil ? ". The API key in the file was not imported; add yours in Connection" : ". Your own API key was kept"
            }
            app.toasts.show(said, symbol: "checkmark")
            await measure()
        }
    }
}

// MARK: - About

/// About reads like the last pages of a book: what the word means, what you've gathered in it,
/// where everything is kept, and a colophon of how this copy is made. Each part settles in after
/// the one above it; the figures count up as they arrive.
private struct AboutView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .largeTitle) private var nameSize: CGFloat = 40
    @State private var shown = false
    @State private var messages = 0
    @State private var bytes: Int? = nil

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }

    var body: some View {
        SettingsPage(title: "About", inlineTitle: true) {
            // The entry leads; the parts under it follow with shrinking gaps, and everything
            // from the colophon down (mostly below the fold) arrives with it.
            entry.entrance(shown, role: .lead)
            gathered.entrance(shown, delay: 0.07)
            kept.entrance(shown, delay: 0.12)
            colophon.entrance(shown, delay: 0.15)
            elsewhere.entrance(shown, delay: 0.15)
            setupAgain.entrance(shown, delay: 0.15)
            maker.entrance(shown, delay: 0.15)
            closing.entrance(shown, delay: 0.15)
        }
        .onAppear { shown = true }
        .task { await measure() }
    }

    // MARK: The entry

    /// Set like a dictionary entry, flush left: the headword, how it's said and what it is, then
    /// its senses a size smaller, and where the word comes from. The mark stands opposite the
    /// headword, the way a printer's device sits in the margin.
    private var entry: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.m) {
                Text("Quire")
                    .displayFont { .system(size: nameSize, weight: .bold, design: $0) }
                    .tracking(-0.9)
                    .foregroundStyle(Color.qInk)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                // It still writes itself out on three taps, here as on a new chat.
                QuireMark(width: 34, breathing: true, playful: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text("/ˈkwaɪər/")
                    .displayFont { .system(.subheadline, design: $0) }
                    .foregroundStyle(Color.qInk2)
                    .accessibilityHidden(true)
                Text("noun")
                    .displayFont { .system(.subheadline, design: $0).italic() }
                    .foregroundStyle(Color.qAccent)
            }

            VStack(alignment: .leading, spacing: Space.s) {
                sense(1, "A set of sheets folded one inside another and sewn together: a book, gathered before it's bound.")
                sense(2, "This app. Your conversations, gathered and kept on this iPhone.")
            }
            .padding(.top, Space.l)

            Text("**Origin**  Middle English, from Old French *quaier*, from Latin *quaterni*, ‘four each’.")
                .displayFont { .system(.footnote, design: $0) }
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.l)

            Text("Version \(version)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Color.qInk2)
                .padding(.top, Space.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.xs)
        .padding(.top, Space.m)
    }

    /// One sense of the word: its number in the accent, hung in the margin, and the definition.
    private func sense(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text("\(n)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.qAccent)
            Text(text)
                .displayFont { .system(.subheadline, design: $0) }
                .foregroundStyle(Color.qInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: What you've gathered

    private var gathered: some View {
        let live = shown || reduceMotion
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Your quire").padding(.horizontal, Space.l)
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(alignment: .top, spacing: 0) {
                    figure(live ? app.chats.count : 0, app.chats.count == 1 ? "Chat" : "Chats")
                    Spacer(minLength: 8)
                    figure(live ? messages : 0, messages == 1 ? "Message" : "Messages")
                    Spacer(minLength: 8)
                    figure(live ? app.memory.count : 0, "Remembered")
                }
                if weeks.contains(where: { $0 > 0 }) { weekStrip(live) }
                if let line = gatheredLine {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.l)
            .settingsCard()
        }
    }

    /// Replies in each of the last twelve weeks, oldest first, this week lit. The bars grow in as
    /// the figures count up.
    private func weekStrip(_ live: Bool) -> some View {
        let w = weeks
        let top = max(1, w.max() ?? 1)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .bottom, spacing: Space.xs) {
                ForEach(w.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(i == w.count - 1 ? Color.qAccent : Color.qAccent.opacity(0.35))
                        .frame(height: live ? max(3, 34 * CGFloat(w[i]) / CGFloat(top)) : 3)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 34, alignment: .bottom)
            .animation(reduceMotion ? nil : Motion.entrance.delay(0.1), value: live)
            HStack {
                Text("Replies, last 12 weeks")
                Spacer()
                Text("\(w.reduce(0, +).formatted()) in all")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(Color.qInk2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Replies over the last 12 weeks")
        .accessibilityValue("\(w.reduce(0, +)) in all, \(w.last ?? 0) this week")
    }

    /// Replies per week, from the day totals, for the last twelve weeks (each ending on today's
    /// weekday).
    private var weeks: [Int] {
        var byDay: [String: Int] = [:]
        for c in app.costs { byDay[c.day, default: 0] += c.messages }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var out = Array(repeating: 0, count: 12)
        for back in 0..<84 {
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            out[11 - back / 7] += byDay[dayKey(d.timeIntervalSince1970 * 1000)] ?? 0
        }
        return out
    }

    private func figure(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(value.formatted())
                .displayFont { .system(.title, weight: .semibold, design: $0).monospacedDigit() }
                .foregroundStyle(Color.qInk)
                .contentTransition(.numericText(value: Double(value)))
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.qInk2)
        }
        .accessibilityElement(children: .combine)
    }

    /// When it began, what else is in it, and how much room it takes.
    private var gatheredLine: String? {
        var parts: [String] = []
        if let first = app.chats.map(\.createdAt).min() {
            parts.append("Begun \(Date(timeIntervalSince1970: first / 1000).formatted(date: .long, time: .omitted))")
        }
        let personas = app.presets.count, projects = app.projects.count
        if personas > 0 { parts.append("\(personas) persona\(personas == 1 ? "" : "s")") }
        if projects > 0 { parts.append("\(projects) project\(projects == 1 ? "" : "s")") }
        if let bytes { parts.append("\(Fmt.bytes(bytes)) on this iPhone") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Where things are kept

    private var host: String {
        guard let base = app.settings.proxyBaseUrl, let h = URL(string: base)?.host(), !h.isEmpty else { return "OpenRouter" }
        return h
    }

    private var kept: some View {
        SettingsGroup(label: "Where things are kept") {
            fact("iphone", "On this iPhone",
                 "Chats, memory, personas and settings live in Quire's own files here. Quire doesn't sync them anywhere.")
            fact("key", "In the Keychain",
                 "Your OpenRouter key is kept by iOS, apart from everything else. A backup carries it only if you ask.")
            fact("paperplane", "Straight to \(host)",
                 "Messages, titles and memory go from this iPhone to \(host) and nowhere else. There's no Quire server.")
            fact("eye.slash", "Nothing watching",
                 app.settings.ui.siteIcons
                    ? "No account, no analytics, no tracking, no ads. Site icons for sources come from DuckDuckGo, told only the site's address."
                    : "No account, no analytics, no tracking, no ads.")
        }
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.qAccent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.qInk)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.m)
        .accessibilityElement(children: .combine)
    }

    // MARK: Colophon

    private var setIn: String {
        let ui = app.settings.ui
        let titles = ui.titleFace.name
        let replies = ui.replyFaceName
        return titles == replies ? titles : "\(titles), replies in \(replies)"
    }

    private var colours: String {
        let ui = app.settings.ui
        switch ui.theme {
        case .dark: return "\(ui.colorTheme.name), dark"
        case .light: return "\(ui.colorTheme.name), light"
        case .system: return "\(ui.colorTheme.name), light or dark with iOS"
        }
    }

    private var colophon: some View {
        SettingsGroup(label: "Colophon",
                      footer: Text("A colophon is the note at the back of a book on how it was made.")) {
            line("Version", version)
            line("Build", build)
            line("Set in", setIn)
            line("Colours", colours)
            line("Models", app.models.isEmpty ? "None loaded yet" : "\(app.models.count.formatted()) from OpenRouter")
            if app.catalogueFetchedAt > 0 {
                line("List updated", Fmt.relative(app.catalogueFetchedAt))
            }
            line("Running on", "iOS \(UIDevice.current.systemVersion)")
            line("Made with", "SwiftUI, for iOS 26")
            line("Geist", "By Vercel, under the SIL Open Font License")
            line("Allo", "By Josh Puckett, under the SIL Open Font License")
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(label)
                .foregroundStyle(Color.qInk2)
            Spacer(minLength: 8)
            Text(value)
                .displayFont { .system(.body, design: $0) }
                .foregroundStyle(Color.qInk)
                .multilineTextAlignment(.trailing)
                .contentTransition(.opacity)
        }
        .padding(.vertical, Space.m)
        .accessibilityElement(children: .combine)
    }

    // MARK: Elsewhere

    private var elsewhere: some View {
        SettingsGroup(label: "On OpenRouter") {
            web("Activity", "Every request, its model and what it cost", "https://openrouter.ai/activity")
            web("Credits", "Your balance, and topping it up", "https://openrouter.ai/settings/credits")
            web("Models", "Everything you can talk to, with prices", "https://openrouter.ai/models")
            web("Privacy policy", "How OpenRouter handles what you send", "https://openrouter.ai/privacy")
        }
    }

    // MARK: Setup

    /// The first-launch setup once more: OpenRouter, then the one card of choices, showing your
    /// settings as they are rather than Quire's picks.
    private var setupAgain: some View {
        SettingsGroup(footer: Text("Goes through connecting to OpenRouter and the main choices again, starting from your settings as they are now.")) {
            Button {
                Haptics.tap()
                withAnimation(Motion.standard) { app.runSetupAgain() }
            } label: {
                ActionRow(title: "Run setup again", symbol: "sparkles")
            }
            .buttonStyle(.row)
        }
    }

    // MARK: Made by

    /// Who made it, as a single link to their site, the address in the accent like a link.
    private var maker: some View {
        SettingsGroup(label: "Made by") {
            Button {
                guard let url = URL(string: "https://byhasan.ink") else { return }
                Haptics.tap()
                openURL(url)
            } label: {
                HStack(spacing: Space.s) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Hasan")
                            .displayFont { .system(.body, weight: .semibold, design: $0) }
                            .foregroundStyle(Color.qInk)
                        Text("byhasan.ink")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color.qAccent)
                    }
                    Spacer(minLength: Space.s)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.qAccent)
                }
                .padding(.vertical, Space.m)
                .contentShape(.rect)
            }
            .buttonStyle(.row)
            .accessibilityLabel("Made by Hasan, byhasan.ink")
            .accessibilityHint("Opens in Safari")
        }
    }

    private func web(_ title: String, _ detail: String, _ address: String) -> some View {
        Button {
            guard let url = URL(string: address) else { return }
            Haptics.tap()
            openURL(url)
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .foregroundStyle(Color.qInk)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.qInk2)
            }
            .padding(.vertical, Space.m)
            .contentShape(.rect)
        }
        .buttonStyle(.row)
        .accessibilityHint("Opens in Safari")
    }

    // MARK: Close

    private var closing: some View {
        VStack(spacing: Space.m) {
            QuireMark(width: 22)
                .opacity(0.55)
            Text("Every chat a leaf; together, a quire.")
                .displayFont { .system(.footnote, design: $0).italic() }
                .foregroundStyle(Color.qInk2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.s)
        .accessibilityElement(children: .combine)
    }

    private func measure() async {
        await app.store.flush()
        bytes = app.store.diskUsage()
        let count = app.chats.reduce(0) { $0 + app.allMessages($1.id).count }
        withAnimation(reduceMotion ? nil : Motion.standard) { messages = count }
    }
}
