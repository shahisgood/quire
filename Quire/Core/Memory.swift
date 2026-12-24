import Foundation

/// Memory logic with no UI or networking, ported from the PWA's `lib/memory.ts`.
nonisolated enum MemoryLogic {
    private static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are", "it", "this", "that",
        "my", "me", "i", "you", "we", "be", "as", "at", "by", "from", "do", "can", "what", "how", "about",
    ]

    static func words(_ s: String) -> Set<String> {
        let parts = s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        return Set(parts.map(String.init).filter { $0.count > 2 && !stopWords.contains($0) })
    }

    nonisolated struct Plan: Sendable {
        var entries: [MemoryEntry]
        var chars: Int
        var truncated: Bool
    }

    /// Pinned first, then keyword-relevant to the latest user message, then newest; stop at the budget.
    /// Pinned entries are always included, even past the budget.
    static func plan(_ all: [MemoryEntry], userText: String, budget: Int) -> Plan {
        let live = all.filter { !$0.disabled }
        let pinned = live.filter(\.pinned)
        let query = words(userText)
        let scored = live.filter { !$0.pinned }.map { e -> (MemoryEntry, Int) in
            (e, words(e.text).intersection(query).count)
        }.sorted { a, b in
            a.1 != b.1 ? a.1 > b.1 : a.0.updatedAt > b.0.updatedAt
        }
        var out: [MemoryEntry] = []
        var chars = 0
        var truncated = false
        for e in pinned + scored.map(\.0) {
            let len = e.text.count + 3
            if chars + len > budget && !e.pinned { truncated = true; continue }
            out.append(e)
            chars += len
        }
        return Plan(entries: out, chars: chars, truncated: truncated)
    }

    static func block(_ entries: [MemoryEntry]) -> String {
        guard !entries.isEmpty else { return "" }
        let lines = entries.map { "- \($0.text)" }.joined(separator: "\n")
        return "<user_memory>\nFacts the user has shared with you before. Draw on them where they're relevant, as naturally as anything else you know about the user.\n\(lines)\n</user_memory>"
    }

    static func totalChars(_ all: [MemoryEntry]) -> Int {
        all.filter { !$0.disabled }.reduce(0) { $0 + $1.text.count + 3 }
    }

    // MARK: Extraction

    static let extractionSystem = """
    You keep a short list of lasting facts about a user: who they are, what they prefer, their projects, the people in their life and their situation. You're given the current list and the latest exchanges from one chat.

    - Record what the user has said outright about themselves that will still be true in later conversations. The list holds facts about the user only; what they ask for in the moment, and anything about the assistant or the chat itself, stays out of it.
    - Write each entry as one fact in the third person, under 140 characters, for example "Prefers TypeScript over Python for new projects."
    - In a story or a role-play, the user is writing a character. What the characters say and do is part of the story, and only what the user says as themselves, outside it, is about the user.
    - A fact already in the list, in any wording, stays as it is. When the user adds to or changes one, update that entry. Delete an entry only when the user clearly contradicts or replaces it.
    - Most exchanges hold nothing lasting; for those, return {"operations":[{"op":"none"}]}.
    - Each entry's category is one of identity, preference, project, relationship, context.

    Reply with the JSON object alone, in this shape:
    {"operations":[{"op":"add","text":"...","category":"preference"},{"op":"update","id":"...","text":"..."},{"op":"delete","id":"...","reason":"superseded"},{"op":"none"}]}
    """

    nonisolated struct Operation: Sendable, Equatable {
        var op: String
        var id: String?
        var text: String?
        var category: String?
    }

    /// Parse whatever the model returned: strips code fences and prose around the JSON object. Nil
    /// when there's no list of operations in it to read.
    static func parseOperations(_ raw: String) -> [Operation]? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) } else { s = "" }
        }
        if s.hasSuffix("```") { s = String(s.dropLast(3)) }
        if let start = s.firstIndex(of: "{") { s = String(s[start...]) }
        if let end = s.lastIndex(of: "}") { s = String(s[...end]) }
        guard let ops = JSONValue.parse(s)?["operations"]?.arrayValue else { return nil }
        return ops.compactMap { o in
            guard let op = o["op"]?.stringValue else { return nil }
            return Operation(op: op, id: o["id"]?.stringValue, text: o["text"]?.stringValue, category: o["category"]?.stringValue)
        }
    }

    nonisolated struct Exchange: Sendable {
        var user: String
        var assistant: String
        var userId: String
    }

    /// An exchange worth looking through, or nil for a few words that couldn't hold a fact. Yours
    /// nearly whole, since facts come from what you say, and enough of the reply to follow it by.
    static func exchange(user: Message, assistant: Message) -> Exchange? {
        let said = user.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.count >= 12 else { return nil }
        return Exchange(user: String(said.prefix(4000)), assistant: String(assistant.content.prefix(1000)), userId: user.id)
    }

    /// The request that looks for facts in a batch. As little thinking as the model allows, with
    /// room for whatever it insists on, so the answer isn't cut off by it. The list goes along so
    /// nothing is noted twice: all of it, or for a very long one, the part nearest what was said.
    /// A fact you've disabled is kept but sent nowhere: not into chats, and not here either.
    static func extractionBody(modelId: String, model: ORModel?, memory: [MemoryEntry], batch: [Exchange],
                               routing: ProviderSettings?) -> [String: JSONValue] {
        let current = plan(memory, userText: batch.map(\.user).joined(separator: " "), budget: 12_000).entries
        var body: [String: JSONValue] = [
            "model": .string(modelId),
            "messages": [
                ["role": "system", "content": .string(extractionSystem)],
                ["role": "user", "content": .string(extractionPrompt(current: current, batch: batch))],
            ],
            "max_tokens": 800,
        ]
        if let quiet = RequestBuilder.quietReasoning(for: model) {
            body["reasoning"] = quiet
            body["max_tokens"] = 3000
        }
        // Claude models from Opus 4.7 on take no temperature: one the catalogue doesn't list it
        // for is sent none, as a reply would be.
        if !RequestBuilder.isClaude(modelId) || RequestBuilder.supports(model, "temperature") { body["temperature"] = 0 }
        // Routed as your chats are (providers refused, data collection denied if you deny it).
        if let p = RequestBuilder.provider(routing) { body["provider"] = p }
        return body
    }

    static func extractionPrompt(current: [MemoryEntry], batch: [Exchange]) -> String {
        let list = current.isEmpty ? "(empty)" : current.map { "- [\($0.id)] (\($0.category.rawValue)) \($0.text)" }.joined(separator: "\n")
        let exchange = batch.map { "USER: \($0.user)\nASSISTANT: \($0.assistant)" }.joined(separator: "\n\n")
        return "Current memory list:\n\(list)\n\nRecent exchanges:\n\(exchange)"
    }

    /// Apply operations to the list. Never adds an exact duplicate, and never deletes or rewrites
    /// a pinned entry or one that's disabled: those are yours, and a model reading a chat (which
    /// may hold a pasted document) doesn't get to change them.
    static func apply(_ ops: [Operation], to list: [MemoryEntry], chatId: String, messageId: String?) -> [MemoryEntry] {
        var out = list
        let now = nowMs()
        for op in ops {
            switch op.op {
            case "add":
                guard let raw = op.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
                let text = String(raw.prefix(200))
                if out.contains(where: { $0.text.lowercased() == text.lowercased() }) { continue }
                let cat = MemoryCategory(rawValue: op.category ?? "") ?? .context
                out.append(MemoryEntry(text: text, category: cat, sourceChatId: chatId, sourceMessageId: messageId))
            case "update":
                guard let id = op.id, let raw = op.text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                      let i = out.firstIndex(where: { $0.id == id }), !out[i].pinned, !out[i].disabled else { continue }
                out[i].text = String(raw.prefix(200))
                out[i].updatedAt = now
                out[i].sourceChatId = chatId
                out[i].sourceMessageId = messageId
            case "delete":
                guard let id = op.id, let i = out.firstIndex(where: { $0.id == id }), !out[i].pinned, !out[i].disabled else { continue }
                out.remove(at: i)
            default:
                continue
            }
        }
        return out
    }
}
