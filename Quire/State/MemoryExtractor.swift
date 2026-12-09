import Foundation

/// Runs memory extraction after replies, exactly as the PWA does: batched per chat, firing once
/// three exchanges have accumulated or 30 seconds have passed since the last run, after a short
/// delay so it never competes with the reply. Failures are dropped; the chat never waits on this.
final class MemoryExtractor {
    private struct ChatState {
        var turns = 0
        var lastAt: Double = 0
        var pending: [MemoryLogic.Exchange] = []
    }

    private var state: [String: ChatState] = [:]
    private var running = false

    func schedule(app: AppModel, chatId: String, user: Message, assistant: Message) {
        let mem = app.settings.memory
        guard mem.enabled, mem.autoExtract, app.apiKey != nil else { return }
        var st = state[chatId] ?? ChatState()
        st.turns += 1
        st.pending.append(MemoryLogic.Exchange(user: String(user.content.prefix(4000)), assistant: String(assistant.content.prefix(4000)), userId: user.id))
        let due = st.turns >= 3 || nowMs() - st.lastAt >= 30_000
        guard due else { state[chatId] = st; return }
        let batch = st.pending
        st.pending = []
        st.turns = 0
        st.lastAt = nowMs()
        state[chatId] = st
        Task { [weak self, weak app] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, let app else { return }
            await self.run(app: app, chatId: chatId, batch: batch)
        }
    }

    private func run(app: AppModel, chatId: String, batch: [MemoryLogic.Exchange]) async {
        // One extraction at a time; a second batch waits its turn.
        var waited = 0
        while running && waited < 12 {
            try? await Task.sleep(for: .seconds(5))
            waited += 1
        }
        guard !running else { return }
        running = true
        defer { running = false }

        // A fact you've disabled is kept but sent nowhere: not into chats, and not here either.
        let current = app.memory.filter { !$0.disabled }
        let modelId = app.settings.memory.extractionModelId
        var body: [String: JSONValue] = [
            "model": .string(modelId),
            "messages": [
                ["role": "system", "content": .string(MemoryLogic.extractionSystem)],
                ["role": "user", "content": .string(MemoryLogic.extractionPrompt(current: current, batch: batch))],
            ],
            "max_tokens": 600,
        ]
        // Claude models from Opus 4.7 on take no temperature: one the catalogue doesn't list it
        // for is sent none, as a reply would be.
        if !RequestBuilder.isClaude(modelId) || RequestBuilder.supports(app.model(modelId), "temperature") { body["temperature"] = 0 }
        // Routed as your chats are (providers refused, data collection denied if you deny it).
        if let routing = RequestBuilder.provider(app.settings.globalSettings.provider) { body["provider"] = routing }
        // Memory cleared, or everything erased or replaced, while the call is out: what comes back
        // belongs to a list that's gone, and is dropped.
        let epoch = app.memoryEpoch
        guard let result = try? await app.client.complete(body: body) else { return }
        guard app.memoryEpoch == epoch else { return }
        // Looking for facts costs a little; it's counted with the day, outside any chat.
        app.applyCostDelta(chatId: "", delta: result.usage?.cost ?? 0)
        let ops = MemoryLogic.parseOperations(result.content)
        guard ops.contains(where: { $0.op != "none" }) else { return }
        // Apply to the list as it is now, in case the user edited memory while the call was out.
        let updated = MemoryLogic.apply(ops, to: app.memory, chatId: chatId, messageId: batch.last?.userId)
        if updated != app.memory { app.setMemory(updated) }
    }
}
