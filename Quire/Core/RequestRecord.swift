import Foundation

/// The record a reply keeps of the request behind it, for its Request page.
///
/// Up to 2.0.8 that was the whole request, and every request carries the whole chat, so a chat kept
/// itself over again with every reply: 200 replies in, nearly all of its file was copies of itself.
/// The chat already holds its own messages, so a record now keeps what the chat doesn't (the
/// settings, and the instructions where they differ from an earlier reply's) and says which of the
/// chat's messages went along. `text(of:)` puts the request back together as it was sent.
///
/// It's still a string of readable JSON under one line that says what it is, so it goes through a
/// backup, the web app and older builds as it always did.
nonisolated enum RequestRecord {
    private static let mark = "quire-request-2 "
    /// Before an older record that couldn't be read, kept word for word beneath it, so it's tried
    /// once and not at every save.
    private static let asItWas = mark + "whole\n"

    static func isWhole(_ snapshot: String) -> Bool { !snapshot.hasPrefix(mark) }

    // MARK: Keeping one

    /// `body` as sent, and `before`: every message above the reply on its branch, first to last.
    static func keep(_ body: [String: JSONValue], before: [Message]) -> String {
        var rest = body
        let sent = (rest.removeValue(forKey: "messages")?.arrayValue ?? []).map {
            Line(role: $0["role"]?.stringValue ?? "user", text: words(of: $0["content"]))
        }
        return record(rest: rest, sent: sent, before: before, lines: before.map(Line.init))
    }

    /// An older whole record, kept the new way. Nil when it isn't a request this can read, and it's
    /// then best left as it is.
    static func shrink(_ snapshot: String, before: [Message], lines: [Line]) -> String? {
        guard isWhole(snapshot),
              let body = (try? JSONSerialization.jsonObject(with: Data(snapshot.utf8))) as? [String: Any],
              let list = body["messages"] as? [[String: Any]] else { return nil }
        var sent: [Line] = []
        for m in list {
            // `words` only ever writes text here; anything else is a shape this doesn't know.
            guard let text = m["content"] as? String, m.count == 2 else { return nil }
            sent.append(Line(role: m["role"] as? String ?? "user", text: text))
        }
        var rest: [String: JSONValue] = [:]
        for (key, value) in body where key != "messages" {
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed),
                  let v = JSONValue.parse(data) else { return nil }
            rest[key] = v
        }
        return record(rest: rest, sent: sent, before: before, lines: lines)
    }

    /// One message as a request carries it, in words.
    nonisolated struct Line: Equatable, Sendable {
        var role: String
        var text: String

        init(role: String, text: String) { self.role = role; self.text = text }
        init(_ m: Message) {
            let p = RequestBuilder.param(for: m)
            self.init(role: p["role"]?.stringValue ?? "user", text: RequestRecord.words(of: p["content"]))
        }
    }

    /// A message's content in words, with pictures and files named by kind rather than carried.
    private static func words(of content: JSONValue?) -> String {
        if let s = content?.stringValue { return s }
        return (content?.arrayValue ?? []).map { p in
            p["type"]?.stringValue == "text" ? (p["text"]?.stringValue ?? "") : "[\(p["type"]?.stringValue ?? "part")]"
        }.joined(separator: "\n")
    }

    private static func record(rest: [String: JSONValue], sent: [Line], before: [Message], lines: [Line]) -> String {
        var sent = sent
        var head = "- -"
        var out: [String: JSONValue] = ["request": .object(rest)]
        if let first = sent.first, first.role == "system" {
            sent.removeFirst()
            let sum = checksum(first.text)
            if let (whole, like) = nearestInstructions(before) {
                // Instructions mostly change at their end, where the memories are.
                let shared = commonStart(whole, first.text)
                if shared == first.text.utf8.count, shared == whole.utf8.count {
                    head = "same \(like)"
                    out["instructions"] = ["like": .string(like)]
                } else if shared >= 200 {
                    head = "part \(sum)"
                    out["instructions"] = ["like": .string(like), "keep": .int(shared),
                                           "then": .string(String(decoding: first.text.utf8.dropFirst(shared), as: UTF8.self))]
                }
            }
            if out["instructions"] == nil {
                head = "full \(sum)"
                out["instructions"] = ["text": .string(first.text)]
            }
        }
        out["messages"] = .array(pointing(sent, to: lines))
        return mark + head + "\n" + JSONValue.object(out).text(pretty: true)
    }

    /// The messages sent, each run of them that stands in the chat as where it starts and how long
    /// it is, and any that don't in full.
    private static func pointing(_ sent: [Line], to lines: [Line]) -> [JSONValue] {
        var out: [JSONValue] = []
        var next = 0
        var run: (from: Int, count: Int)? = nil
        func close() {
            if let r = run { out.append(["from": .int(r.from), "count": .int(r.count)]) }
            run = nil
        }
        for line in sent {
            if let at = (next..<max(next, lines.count)).first(where: { lines[$0] == line }) {
                if let r = run, r.from + r.count == at { run = (r.from, r.count + 1) } else { close(); run = (at, 1) }
                next = at + 1
                continue
            }
            close()
            // A reply that has been continued since says more than it did when this was sent.
            if line.text.utf8.count >= 40, let at = (next..<max(next, lines.count)).first(where: {
                lines[$0].role == line.role && lines[$0].text.utf8.starts(with: line.text.utf8)
            }) {
                out.append(["from": .int(at), "count": 1, "upTo": .int(line.text.utf8.count)])
                next = at + 1
            } else {
                out.append(["role": .string(line.role), "content": .string(line.text)])
            }
        }
        close()
        return out
    }

    /// The last instructions kept in full above a reply, and their checksum.
    private static func nearestInstructions(_ before: [Message]) -> (text: String, sum: String)? {
        for m in before.reversed() {
            guard let s = m.requestSnapshot, s.hasPrefix(mark + "full ") else { continue }
            guard let text = parts(s)?["instructions"]?["text"]?.stringValue else { continue }
            return (text, checksum(text))
        }
        return nil
    }

    // MARK: Reading one

    /// The request behind a reply, whole again, as readable JSON.
    static func text(of message: Message, before: [Message]) -> String? {
        guard let s = message.requestSnapshot else { return nil }
        if s.hasPrefix(asItWas) { return String(s.dropFirst(asItWas.count)) }
        guard !isWhole(s), let kept = parts(s) else { return s }
        var body = kept["request"]?.objectValue ?? [:]
        var out: [JSONValue] = []
        func say(_ role: String, _ text: String) { out.append(["role": .string(role), "content": .string(text)]) }
        if let i = kept["instructions"] {
            if let text = i["text"]?.stringValue {
                say("system", text)
            } else if let like = i["like"]?.stringValue {
                let then = i["then"]?.stringValue ?? ""
                if let whole = instructions(like, in: before) {
                    say("system", String(decoding: whole.utf8.prefix(i["keep"]?.intValue ?? whole.utf8.count), as: UTF8.self) + then)
                } else {
                    // The reply that held them has been tried again since, with others.
                    say("system", "(The instructions began as they did for an earlier reply, which has been tried again since.)" + then)
                }
            }
        }
        for m in kept["messages"]?.arrayValue ?? [] {
            guard let from = m["from"]?.intValue, let count = m["count"]?.intValue else { out.append(m); continue }
            for at in from..<(from + max(0, count)) where before.indices.contains(at) {
                let line = Line(before[at])
                let upTo = m["upTo"]?.intValue ?? line.text.utf8.count
                say(line.role, String(decoding: line.text.utf8.prefix(upTo), as: UTF8.self))
            }
        }
        body["messages"] = .array(out)
        return JSONValue.object(body).text(pretty: true)
    }

    private static func instructions(_ sum: String, in before: [Message]) -> String? {
        let head = mark + "full " + sum + "\n"
        for m in before.reversed() {
            if let s = m.requestSnapshot, s.hasPrefix(head) { return parts(s)?["instructions"]?["text"]?.stringValue }
        }
        return nil
    }

    private static func parts(_ s: String) -> JSONValue? {
        guard let end = s.firstIndex(of: "\n") else { return nil }
        return JSONValue.parse(String(s[s.index(after: end)...]))
    }

    /// How many bytes two texts share from the start, ending between characters.
    private static func commonStart(_ a: String, _ b: String) -> Int {
        var n = 0
        for (x, y) in zip(a, b) {
            guard x == y, x.utf8.elementsEqual(y.utf8) else { break }
            n += x.utf8.count
        }
        return n
    }

    /// FNV-1a: it tells one set of instructions from another, and nothing rests on it being secret.
    private static func checksum(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return String(h, radix: 16)
    }

    // MARK: A chat kept the old way

    /// Whether any of a chat's messages is still kept as builds up to 2.0.8 kept them.
    static func needsShrinking(_ messages: some Sequence<Message>) -> Bool {
        messages.contains { $0.lc != nil || ($0.requestSnapshot.map { isWhole($0) } ?? false) }
    }

    /// The same messages, in the same order, with each whole request kept the new way. Nothing but
    /// the records and the lowercase copy of your own words (search works that out as it goes)
    /// is any different.
    static func shrink(_ messages: [Message]) -> [Message] {
        var out = messages
        var index: [String: Int] = [:]
        for (i, m) in out.enumerated() { index[m.id] = i }
        // First to last down each branch, since a record leans on those above it.
        var children: [String: [Int]] = [:]
        var roots: [Int] = []
        for (i, m) in out.enumerated() {
            out[i].lc = nil
            if let p = m.parentId, index[p] != nil, p != m.id { children[p, default: []].append(i) } else { roots.append(i) }
        }
        // Walked with a stack, with the messages above and their lines kept alongside.
        var before: [Message] = []
        var lines: [Line] = []
        var stack = roots.reversed().map { (at: $0, depth: 0) }
        while let (at, depth) = stack.popLast() {
            before.removeSubrange(depth...)
            lines.removeSubrange(depth...)
            if let s = out[at].requestSnapshot, isWhole(s) {
                autoreleased { out[at].requestSnapshot = shrink(s, before: before, lines: lines) ?? asItWas + s }
            }
            before.append(out[at])
            lines.append(Line(out[at]))
            for c in (children[out[at].id] ?? []).reversed() { stack.append((c, depth + 1)) }
        }
        return out
    }

    /// Lets go of each record's working copies before the next is read: a long chat's come to
    /// many times its own size.
    private static func autoreleased(_ work: () -> Void) {
        #if canImport(ObjectiveC)
        autoreleasepool(invoking: work)
        #else
        work()
        #endif
    }
}
