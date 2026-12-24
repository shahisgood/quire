import UIKit

/// Looks for lasting facts after replies, in batches: once three exchanges have gathered in a chat,
/// or once it has been quiet for a while, or as you leave Quire. The chat never waits on it. A call
/// that fails gives its exchanges back, to go along with the next one.
final class MemoryExtractor {
    private var pending: [String: [MemoryLogic.Exchange]] = [:]
    private var quiet: [String: Task<Void, Never>] = [:]
    private var running = false

    /// How many exchanges make a batch, how long a pause stands in for the rest of one, and how
    /// many are held on to while calls fail.
    private static let batchSize = 3
    private static let pause: Duration = .seconds(40)
    private static let mostHeld = 6

    func schedule(app: AppModel, chatId: String, user: Message, assistant: Message) {
        let mem = app.settings.memory
        guard mem.enabled, mem.autoExtract, app.apiKey != nil else { return }
        // "Go on", "yes" and the like say nothing about anyone, so they don't make a call.
        if let e = MemoryLogic.exchange(user: user, assistant: assistant) { pending[chatId, default: []].append(e) }
        quiet[chatId]?.cancel()
        guard let waiting = pending[chatId], !waiting.isEmpty else { return }
        let wait: Duration = waiting.count >= Self.batchSize ? .milliseconds(800) : Self.pause
        quiet[chatId] = Task { [weak self, weak app] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, let app else { return }
            await self.run(app: app, chatId: chatId)
        }
    }

    /// Leaving Quire: whatever is waiting for a pause goes now, in the moments iOS allows, since
    /// Quire may not be back.
    func finish(app: AppModel) {
        let ids = pending.filter { !$0.value.isEmpty }.map(\.key)
        guard !ids.isEmpty else { return }
        for id in ids { quiet[id]?.cancel() }
        let lease = BackgroundLease("quire.memory")
        Task { [weak self, weak app] in
            defer { lease.end() }
            for id in ids {
                guard let self, let app else { return }
                await self.run(app: app, chatId: id)
            }
        }
    }

    /// What was waiting from these chats, or from all of them, is let go: they've been deleted, or
    /// the memory it was meant for has been cleared.
    func forget(_ ids: Set<String>? = nil) {
        for id in ids ?? Set(pending.keys).union(quiet.keys) {
            pending[id] = nil
            quiet[id]?.cancel()
            quiet[id] = nil
        }
    }

    private func run(app: AppModel, chatId: String) async {
        // One at a time; a second batch waits its turn.
        var waited = 0
        while running && waited < 60 {
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
        let mem = app.settings.memory
        guard !running, mem.enabled, mem.autoExtract, let batch = pending[chatId], !batch.isEmpty else { return }
        pending[chatId] = nil
        running = true
        defer { running = false }

        let model = app.model(mem.extractionModelId)
        let body = MemoryLogic.extractionBody(modelId: mem.extractionModelId, model: model, memory: app.memory, batch: batch,
                                              routing: app.settings.globalSettings.provider)
        // Memory cleared, or everything erased or replaced, while the call is out: what comes back
        // belongs to a list that's gone, and is dropped.
        let epoch = app.memoryEpoch
        let result = try? await app.client.complete(body: body)
        guard app.memoryEpoch == epoch else { return }
        // Looking for facts costs a little; it's counted with the day, outside any chat.
        if let cost = result?.usage?.cost, cost > 0 { app.applyCostDelta(chatId: "", delta: cost) }
        // No answer, or one cut off or in no shape to read: nothing was learned from these yet.
        guard let ops = result.flatMap({ MemoryLogic.parseOperations($0.content) }) else {
            pending[chatId] = Array((batch + (pending[chatId] ?? [])).suffix(Self.mostHeld))
            return
        }
        guard ops.contains(where: { $0.op != "none" }) else { return }
        // Apply to the list as it is now, in case the user edited memory while the call was out.
        let updated = MemoryLogic.apply(ops, to: app.memory, chatId: chatId, messageId: batch.last?.userId)
        if updated != app.memory { app.setMemory(updated) }
    }
}

/// Time to finish something after Quire goes to the background, given back when it's done or when
/// iOS says time is up.
private final class BackgroundLease {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
