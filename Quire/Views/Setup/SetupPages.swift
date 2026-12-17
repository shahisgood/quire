import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Setup's three steps: the welcome, OpenRouter, and the card of Quire's picks. Each arrives the
// first time it comes in front, its parts settling in one after another down the page, and stays
// as it was if you go back to it.

// MARK: - Pieces

/// The way on, at the foot of a step: a full-width capsule in the accent, pressed in a little
/// under the finger. A spinner stands in for its symbol while it works.
struct SetupPrimaryButton: View {
    let title: String
    var symbol: String? = nil
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .contentTransition(.opacity)
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.qOnAccent)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Color.qOnAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.qAccent, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
    }
}

/// A quieter way on, under the main one: words and a symbol in the ink, as tall as a finger needs.
struct SetupQuietButton: View {
    let title: String
    var symbol: String? = nil
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                if busy {
                    ProgressView().controlSize(.small)
                } else if let symbol {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.body.weight(.medium))
            .foregroundStyle(Color.qInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

/// A step's title in the display face and a line or two under it on what the step is for.
struct SetupHeading: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title)
                .displayFont { .system(.largeTitle, weight: .bold, design: $0) }
                .tracking(-0.6)
                .foregroundStyle(Color.qInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The foot of a step: its buttons over the page's own colour, which fades out above them so what
/// scrolls under them goes softly.
private struct SetupFooter<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: Space.xs) { content }
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.l)
            .padding(.bottom, Space.s)
            .background {
                LinearGradient(stops: [.init(color: Color.qBase.opacity(0), location: 0),
                                       .init(color: Color.qBase, location: 0.3)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
    }
}

/// Makes a step's parts arrive the first time it comes in front, and never again after that.
private struct ArrivesOnce: ViewModifier {
    let active: Bool
    @Binding var shown: Bool

    func body(content: Content) -> some View {
        content.onChange(of: active, initial: true) { _, now in
            if now && !shown { shown = true }
        }
    }
}

// MARK: - Welcome

/// The first thing a new Quire shows: its mark writing itself out, its name, what it is in a line
/// and three things worth knowing, with the way in at the foot. On a Quire with nothing in it yet,
/// restoring a backup is offered too, and what's in the backup is set out here before anything is
/// done with it.
struct SetupWelcome: View {
    let active: Bool
    let start: () -> Void
    let restored: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var nameSize: CGFloat = 52
    @State private var shown = false
    @State private var importing = false
    @State private var reading = false
    @State private var restoring = false
    @State private var pending: PendingRestore? = nil
    @State private var problem: String? = nil

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: Space.xxxl)
                    // It writes itself out once as Quire first opens, and again on three taps.
                    QuireMark(width: 56, breathing: true, playful: true, writesOnAppear: true, active: active)
                        .padding(.bottom, Space.xxl)
                        .entrance(shown, role: .decoration)
                    Text("Quire")
                        .displayFont { .system(size: nameSize, weight: .bold, design: $0) }
                        .tracking(-1.2)
                        .foregroundStyle(Color.qInk)
                        .accessibilityAddTraits(.isHeader)
                        .entrance(shown, delay: 0.08, role: .lead)
                    Text("Every model on OpenRouter, in one quiet place to read and write.")
                        .displayFont { .system(.title3, design: $0) }
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.s)
                        .entrance(shown, delay: 0.14)
                    // One after another, a few hundredths of a second apart, as one wave down
                    // the page rather than a block.
                    VStack(alignment: .leading, spacing: Space.xl) {
                        point("square.stack.3d.up", "Hundreds of models, one key",
                              "Claude, GPT, Gemini, DeepSeek and the rest, through your OpenRouter account.")
                            .entrance(shown, delay: 0.2)
                        point("lock", "Kept on this iPhone",
                              "Your chats, memory and key stay here. No account with Quire, and nothing tracked.")
                            .entrance(shown, delay: 0.24)
                        point("book.pages", "Made for reading",
                              "Replies set like the pages of a book, in the typeface you choose.")
                            .entrance(shown, delay: 0.28)
                    }
                    .padding(.top, Space.xxxl)
                    Spacer(minLength: Space.xxl)
                }
                .padding(.horizontal, Space.xxl)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SetupFooter { footer }
                .entrance(shown, delay: 0.32)
        }
        .modifier(ArrivesOnce(active: active, shown: $shown))
        // Any file, not only those iOS calls JSON, as in Settings: what's inside is checked either way.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): read(url)
            case .failure(let error): problem = "That file couldn't be opened: \(error.localizedDescription)"
            }
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.qAccent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.qInk)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var footer: some View {
        if let pending {
            restoreCard(pending)
                .transition(.opacity.combined(with: .offset(y: 8)))
        } else {
            VStack(spacing: Space.xs) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.qDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, Space.s)
                        .transition(.opacity)
                }
                SetupPrimaryButton(title: "Get started", symbol: "arrow.right") {
                    Haptics.selection()
                    problem = nil
                    start()
                }
                // A backup is restored in place of what's here without asking first, so only
                // when nothing is here.
                if app.isEmpty {
                    SetupQuietButton(title: reading ? "Reading the backup…" : "Restore from a backup",
                                     symbol: "arrow.counterclockwise", busy: reading) {
                        problem = nil
                        importing = true
                    }
                    .disabled(reading)
                }
            }
            .transition(.opacity)
        }
    }

    // MARK: Restore

    /// The backup that was picked, what's in it, and the choice: restore it, or not.
    private func restoreCard(_ p: PendingRestore) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Restore this backup?")
                    .displayFont { .system(.title3, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
                Text(p.name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(p.contents)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Text("Its settings come with it, and its API key if it has one. It never changes where Quire sends requests.")
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Space.xs) {
                SetupPrimaryButton(title: restoring ? "Restoring" : "Restore", symbol: "arrow.counterclockwise", busy: restoring) {
                    restore(p)
                }
                SetupQuietButton(title: "Not this one") {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.standard) { pending = nil }
                }
            }
            .disabled(restoring)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
    }

    /// Reads and checks the picked file off the main thread, then sets out what's in it here,
    /// rather than in a window raised as Files closes, which iOS can decline to show.
    private func read(_ url: URL) {
        reading = true
        Task {
            defer { reading = false }
            do {
                let bundle = try await PickedFile.backup(url)
                Haptics.selection()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.standard) {
                    pending = PendingRestore(name: url.lastPathComponent, bundle: bundle)
                }
                UIAccessibility.post(notification: .announcement, argument: "Backup read. Restore it, or choose not to.")
            } catch {
                Haptics.warning()
                withAnimation(Motion.quick) { problem = error.localizedDescription }
            }
        }
    }

    private func restore(_ p: PendingRestore) {
        restoring = true
        Task {
            let r = await app.importBackup(p.bundle, replace: true)
            restoring = false
            pending = nil
            Haptics.success()
            app.toasts.show(r.chats == 1 ? "1 chat restored" : "\(r.chats.formatted()) chats restored", symbol: "checkmark")
            restored()
        }
    }
}

/// A backup picked on the welcome, read and checked, waiting to be restored.
struct PendingRestore {
    let name: String
    let bundle: BackupBundle

    /// How much of each kind it holds, and when it was made.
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

// MARK: - OpenRouter

/// OpenRouter, on one page: sign in, and OpenRouter makes a key just for Quire, or paste a key you
/// have. A key is checked with OpenRouter as soon as it's in, then set out as it stands: its name,
/// what's left of its credit, and how many models it opens.
struct SetupConnect: View {
    let active: Bool
    /// A backup was just restored: this is the last step, so it ends setup rather than going on.
    let afterRestore: Bool
    let next: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var pkce: PKCE? = nil
    @State private var code = ""
    @State private var draftKey = ""
    @State private var pastingKey = false
    @State private var working = false
    @State private var problem: String? = nil
    @State private var note: String? = nil
    @FocusState private var focus: Field?

    private enum Field { case code, key }

    private var connected: Bool { app.apiKey != nil }
    private var change: Animation { reduceMotion ? .easeInOut(duration: 0.2) : Motion.reveal }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                SetupHeading(title: connected ? "You're connected" : "Connect OpenRouter",
                             message: connected
                                 ? "Quire talks to every model through this key. It stays in this iPhone's Keychain and only ever goes to OpenRouter."
                                 : "OpenRouter is one account for hundreds of models, paid for as you use them. Sign in and OpenRouter makes a key just for Quire, or paste one you already have.")
                    .contentTransition(.opacity)
                    .entrance(shown, role: .lead)
                if connected {
                    connectedCard
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                } else {
                    VStack(alignment: .leading, spacing: Space.l) {
                        signIn
                        keyEntry
                    }
                    .entrance(shown, delay: 0.08)
                    .transition(.opacity)
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.qDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, Space.xxl)
            .padding(.top, 72)
            .padding(.bottom, Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SetupFooter {
                if connected {
                    SetupPrimaryButton(title: afterRestore ? "Open Quire" : "Continue", symbol: "arrow.right") {
                        Haptics.selection()
                        next()
                    }
                } else {
                    SetupQuietButton(title: afterRestore ? "Connect later, and open Quire" : "Connect later") {
                        focus = nil
                        next()
                    }
                    Text("Settings → Connection, any time.")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
            }
            .entrance(shown, delay: 0.14)
        }
        .animation(change, value: connected)
        .animation(change, value: pkce != nil)
        .animation(change, value: pastingKey)
        .animation(Motion.quick, value: problem)
        .modifier(ArrivesOnce(active: active, shown: $shown))
        .onChange(of: active) { _, now in if !now { focus = nil } }
    }

    // MARK: Sign in

    @ViewBuilder
    private var signIn: some View {
        if let pkce {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Approve Quire on openrouter.ai, then copy the code it shows and paste it here. A code lasts ten minutes.")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                field("Code from openrouter.ai", text: $code, secure: false, focused: .code) { Task { await finishSignIn(pkce) } }
                SetupPrimaryButton(title: "Finish signing in", busy: working) {
                    Task { await finishSignIn(pkce) }
                }
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                .opacity(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                HStack(spacing: Space.l) {
                    Button("Open openrouter.ai again") { openSignIn(pkce) }
                    Button("Start over") {
                        self.pkce = nil
                        code = ""
                        problem = nil
                    }
                }
                .font(.footnote.weight(.semibold))
                .tint(Color.qAccent)
                .buttonStyle(.borderless)
            }
            .padding(Space.l)
            .settingsCard()
            .transition(.opacity.combined(with: .offset(y: -6)))
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                SetupPrimaryButton(title: "Sign in with OpenRouter", symbol: "arrow.up.right") {
                    Haptics.selection()
                    problem = nil
                    let p = PKCE()
                    pkce = p
                    openSignIn(p)
                }
                Text("Opens openrouter.ai in Safari. Nothing to copy but a code: OpenRouter makes the key.")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.xs)
            }
        }
    }

    // MARK: Key

    @ViewBuilder
    private var keyEntry: some View {
        if pastingKey {
            VStack(alignment: .leading, spacing: Space.m) {
                field("sk-or-v1-…", text: $draftKey, secure: true, focused: .key) { Task { await useKey() } }
                SetupPrimaryButton(title: "Use this key", busy: working) {
                    Task { await useKey() }
                }
                .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                .opacity(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                Link(destination: URL(string: "https://openrouter.ai/keys")!) {
                    HStack(spacing: Space.xs) {
                        Text("Make a key at openrouter.ai/keys")
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.qAccent)
                    .frame(minHeight: 32)
                }
                Text("Give a key a spending limit on OpenRouter, and Quire can never spend past it.")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.l)
            .settingsCard()
            .transition(.opacity.combined(with: .offset(y: -6)))
        } else if pkce == nil {
            SetupQuietButton(title: "Paste a key instead", symbol: "key") {
                pastingKey = true
                problem = nil
                focus = .key
            }
        }
    }

    /// A field for a code or a key: no capitals or corrections, and a Paste button beside it.
    private func field(_ prompt: String, text: Binding<String>, secure: Bool, focused: Field,
                       submit: @escaping () -> Void) -> some View {
        HStack(spacing: Space.s) {
            Group {
                if secure { SecureField(prompt, text: text) } else { TextField(prompt, text: text) }
            }
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($focus, equals: focused)
            .onSubmit(submit)
            .frame(minHeight: 44)
            if text.wrappedValue.isEmpty {
                // Read only on the tap, which is when iOS asks whether Quire may paste.
                Button("Paste") {
                    if let s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        Haptics.selection()
                        text.wrappedValue = s
                    }
                }
                .font(.subheadline.weight(.semibold))
                .tint(Color.qAccent)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Space.m)
        .background(Color.qSunken, in: .rect(cornerRadius: Radius.s, style: .continuous))
        .animation(Motion.quick, value: text.wrappedValue.isEmpty)
    }

    // MARK: Connected

    /// The key as it stands, after Connection's headline: its name and the key itself (most of it
    /// hidden), what's left of its credit, and how many models it opens.
    private var connectedCard: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .tracking(1.1)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.qAccent)
                Text(app.settings.keyMeta?.label ?? "OpenRouter key")
                    .displayFont { .system(.title2, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let key = app.apiKey {
                    Text(masked(key))
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Key ending \(String(key.suffix(4)))")
                }
            }
            if let meta = app.settings.keyMeta {
                if let limit = meta.limit, limit > 0 {
                    let remaining = meta.limitRemaining ?? max(0, limit - meta.usage)
                    VStack(alignment: .leading, spacing: Space.s) {
                        MeterBar(fraction: 1 - remaining / limit, warn: remaining / limit < 0.15, height: 6)
                        Text("\(Fmt.usd(remaining)) left of \(Fmt.usd(limit))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                    }
                } else {
                    Text("No spending limit on this key")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
                if meta.isFreeTier {
                    Text("Free tier: free models only, with OpenRouter's daily limits, until you add credit.")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !app.models.isEmpty {
                Label("\(app.models.count.formatted()) models ready", systemImage: "square.stack.3d.up")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.qInk)
            }
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Use a different key") {
                app.setAPIKey(nil)
                note = nil
                problem = nil
            }
            .font(.footnote.weight(.semibold))
            .tint(Color.qAccent)
            .buttonStyle(.borderless)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCard()
    }

    // MARK: Doing

    private func openSignIn(_ p: PKCE) {
        if let url = OpenRouterClient.authURL(challenge: p.challenge) { openURL(url) }
    }

    private func finishSignIn(_ p: PKCE) async {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, !working else { return }
        working = true
        problem = nil
        defer { working = false }
        do {
            let key = try await app.client.exchange(code: c, verifier: p.verifier)
            await connect(key)
        } catch {
            Haptics.warning()
            problem = error.localizedDescription
        }
    }

    private func useKey() async {
        let k = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !working else { return }
        working = true
        problem = nil
        defer { working = false }
        await connect(k)
    }

    /// A key in hand: saved, then checked with OpenRouter. One OpenRouter turns away isn't kept;
    /// one that can't be checked just now (offline, say) is, and Connection checks it again later.
    private func connect(_ key: String) async {
        app.setAPIKey(key)
        do {
            try await app.refreshKeyMeta()
            note = nil
        } catch let e as ORError where e.status == 401 || e.status == 403 {
            app.setAPIKey(nil)
            Haptics.warning()
            problem = "OpenRouter didn't accept that key. Check it, or sign in instead."
            return
        } catch {
            note = "Saved, though it couldn't be checked just now: \(error.localizedDescription)"
        }
        focus = nil
        code = ""
        draftKey = ""
        pkce = nil
        pastingKey = false
        Haptics.success()
        Task { await app.refreshModels(force: true) }
    }

    private func masked(_ k: String) -> String {
        guard k.count > 16 else { return String(repeating: "•", count: k.count) }
        return String(k.prefix(12)) + "…" + String(k.suffix(4))
    }
}

// MARK: - Quire's picks

/// The last step: Quire's picks on one card, each row saying how it stands and opening a small page
/// to change it. Nothing here waits to be applied: each row is a setting, as it is in Settings.
struct SetupPicks: View {
    let active: Bool
    let start: () -> Void
    @Environment(AppModel.self) private var app
    @State private var shown = false
    @State private var open: SetupChoice? = nil
    @ScaledMetric(relativeTo: .body) private var box: CGFloat = SettingsLink.symbolBox

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                SetupHeading(title: "Ready when you are",
                             message: "Quire's picks for a good start. Tap any to change it; it's all in Settings later, too.")
                    .entrance(shown, role: .lead)
                // The card fades in and its rows rise into it one after another, 35 ms apart.
                SettingsGroup(inset: box + Space.l) {
                    ForEach(Array(SetupChoice.allCases.enumerated()), id: \.element) { i, choice in
                        Button {
                            Haptics.selection()
                            open = choice
                        } label: {
                            SetupPickRow(choice: choice)
                        }
                        .buttonStyle(.row)
                        .entrance(shown, delay: 0.1 + 0.035 * Double(i))
                    }
                }
                .entrance(shown, delay: 0.06, role: .decoration)
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, 72)
            .padding(.bottom, Space.xxl)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SetupFooter {
                SetupPrimaryButton(title: "Start chatting", symbol: "arrow.right", action: start)
            }
            .entrance(shown, delay: 0.2)
        }
        .modifier(ArrivesOnce(active: active, shown: $shown))
        .sheet(item: $open) { choice in
            SetupChoiceSheet(choice: choice)
                // Told the scheme too, so choosing light or dark in Look changes the page you're
                // choosing it on at once.
                .preferredColorScheme(app.settings.ui.theme.colorScheme)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.qBase)
        }
    }
}

/// One row of the card: a symbol (Thinking's is its own dial), what it is, and how it stands.
private struct SetupPickRow: View {
    let choice: SetupChoice
    @Environment(AppModel.self) private var app
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 19
    @ScaledMetric(relativeTo: .body) private var box: CGFloat = SettingsLink.symbolBox

    var body: some View {
        HStack(spacing: Space.l) {
            Group {
                if choice == .thinking {
                    ThinkingDial(fraction: SetupThinking(app.settings.globalSettings.reasoning).fraction, size: glyph + 3)
                } else {
                    Image(systemName: choice.symbol)
                        .font(.system(size: glyph, weight: .regular))
                }
            }
            .foregroundStyle(Color.qInk)
            .frame(width: box)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.m) {
                    Text(choice.title)
                        .foregroundStyle(Color.qInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(value)
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(choice.title)
                        .foregroundStyle(Color.qInk)
                    Text(value)
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(2)
                        .contentTransition(.opacity)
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
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens its choices")
    }

    /// How it stands, in a word or two.
    private var value: String {
        let s = app.settings
        switch choice {
        case .model:
            return app.model(s.defaultModelId)?.shortName ?? app.modelName(s.defaultModelId)
        case .favourites:
            let n = s.favouriteModelIds.count
            return n == 0 ? "None" : (n == 1 ? "1 model" : "\(n) models")
        case .thinking:
            return SetupThinking(s.globalSettings.reasoning).name
        case .memory:
            return s.memory.enabled ? "On" : "Off"
        case .titles:
            return (s.chatTitles ?? .smart).label
        case .search:
            return s.globalSettings.webSearch?.enabled == true ? "Every chat" : "When you ask"
        case .look:
            return "\(s.ui.theme.label) · \(s.ui.colorTheme.name)"
        case .notify:
            return s.ui.notifyReplies ? "On" : "Off"
        }
    }
}
