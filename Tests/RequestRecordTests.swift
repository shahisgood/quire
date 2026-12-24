import XCTest
@testable import Quire

/// A reply's request, kept short beside its chat, has to read back exactly as it was sent.
@MainActor
final class RequestRecordTests: XCTestCase {
    func testShrunkRequestsReadBackWhole() {
        for memory in [false, true] {
            for turns in [1, 12, 120] {
                let (old, whole) = Old.chat(turns: turns, memory: memory)
                let small = RequestRecord.shrink(old)
                XCTAssertEqual(small.map(\.id), old.map(\.id))
                let byId = Dictionary(uniqueKeysWithValues: small.map { ($0.id, $0) })
                for (id, text) in whole {
                    XCTAssertEqual(RequestRecord.text(of: byId[id]!, before: Old.above(id, byId)), text, "\(id), \(turns) turns, memory \(memory)")
                }
                XCTAssertFalse(RequestRecord.needsShrinking(small))
                XCTAssertEqual(RequestRecord.shrink(small), small, "shrinking again changes nothing")
            }
        }
    }

    func testALongChatTakesAFractionOfTheRoom() throws {
        let (old, _) = Old.chat(turns: 120, memory: true)
        let before = try JSONEncoder().encode(old).count
        let after = try JSONEncoder().encode(RequestRecord.shrink(old)).count
        print("QUIRE size  120 turns: \(before) bytes, then \(after)")
        XCTAssertLessThan(after * 10, before)
    }

    /// A reply's request as it's kept when it's sent now is the same as an old one shrunk.
    func testKeptAsItsSentAndShrunkLaterAreTheSame() {
        let (old, _) = Old.chat(turns: 12, memory: true)
        let byId = Dictionary(uniqueKeysWithValues: RequestRecord.shrink(old).map { ($0.id, $0) })
        for m in byId.values where m.role == .assistant {
            let n = Int(m.id.dropFirst().split(separator: "-")[0])!
            let before = Old.above(m.id, byId)
            XCTAssertEqual(RequestRecord.keep(Old.body(Old.system(n, memory: true), before), before: before), m.requestSnapshot, m.id)
        }
    }

    func testAReplyThatWentOnIsCutWhereItWas() {
        let u = Message(id: "u", chatId: "c", parentId: nil, role: .user, content: "Hello", status: .complete)
        var a = Message(id: "a", chatId: "c", parentId: "u", role: .assistant, content: String(repeating: "half of it ", count: 10), status: .interrupted)
        let u2 = Message(id: "u2", chatId: "c", parentId: "a", role: .user, content: "Go on", status: .complete)
        let sent = Old.body("S", [u, a, u2])
        a.content += "and the rest"
        var r = Message(id: "r", chatId: "c", parentId: "u2", role: .assistant, content: "x", status: .complete)
        r.requestSnapshot = RequestRecord.keep(sent, before: [u, a, u2])
        XCTAssertEqual(RequestRecord.text(of: r, before: [u, a, u2]), Old.snapshot(sent))
    }

    func testWhatItCantReadIsKeptWordForWord() {
        var m = Message(id: "r", chatId: "c", parentId: nil, role: .assistant, content: "x", status: .complete)
        m.requestSnapshot = "not json at all"
        XCTAssertEqual(RequestRecord.text(of: m, before: []), "not json at all")
        let kept = RequestRecord.shrink([m])
        XCTAssertEqual(RequestRecord.text(of: kept[0], before: []), "not json at all")
        XCTAssertFalse(RequestRecord.needsShrinking(kept), "tried once, not at every save")
    }
}

/// Chats as builds up to 2.0.8 kept them: every reply with a whole copy of what was sent for it.
@MainActor
enum Old {
    static func snapshot(_ body: [String: JSONValue]) -> String {
        var b = body
        if let messages = body["messages"]?.arrayValue {
            b["messages"] = .array(messages.map { m in
                if m["content"]?.stringValue != nil { return m }
                let parts = m["content"]?.arrayValue ?? []
                let text = parts.map { p in p["type"]?.stringValue == "text" ? (p["text"]?.stringValue ?? "") : "[\(p["type"]?.stringValue ?? "part")]" }
                return ["role": m["role"] ?? "user", "content": .string(text.joined(separator: "\n"))]
            })
        }
        return JSONValue.object(b).text(pretty: true)
    }

    static func system(_ turn: Int, memory: Bool) -> String {
        String(repeating: "You are Ansel, a lighthouse keeper: wry, patient, étrange. ", count: 100)
            + (memory ? "\n\nMemory: fact \(turn) and fact \(turn * 7)" : "")
    }

    static func body(_ system: String, _ history: [Message]) -> [String: JSONValue] {
        var messages: [JSONValue] = [["role": "system", "content": .string(system)]]
        for m in history where !(m.role == .assistant && m.content.isEmpty) { messages.append(RequestBuilder.param(for: m)) }
        return ["model": "a/b", "stream": true, "temperature": 0.7, "reasoning": ["effort": "high"], "messages": .array(messages)]
    }

    /// With pictures, a file, an empty reply and replies made twice among the turns, in no order.
    static func chat(turns: Int, memory: Bool) -> (messages: [Message], whole: [String: String]) {
        var path: [Message] = [], all: [Message] = [], whole: [String: String] = [:]
        for n in 0..<turns {
            var u = Message(id: "u\(n)", chatId: "c", parentId: path.last?.id, role: .user,
                            content: "Turn \(n): " + String(repeating: "I walk down to the shore. ", count: 8), createdAt: Double(n * 10), status: .complete)
            if n == 3 {
                u.attachments = [Attachment(kind: .image, mime: "image/png", name: "a.png", size: 3, dataUrl: "data:image/png;base64,AAAA"),
                                 Attachment(kind: .file, mime: "text/plain", name: "n.txt", size: 3, dataUrl: "data:some text")]
            }
            if n == 5 {
                u.attachments = [Attachment(kind: .file, mime: "application/pdf", name: "x.pdf", size: 3, dataUrl: "data:application/pdf;base64,AAAA")]
                u.content = ""
            }
            u.lc = u.content.lowercased()
            path.append(u)
            all.append(u)
            let versions = n % 9 == 4 ? 2 : 1
            for v in 0..<versions {
                var a = Message(id: "a\(n)-\(v)", chatId: "c", parentId: u.id, role: .assistant,
                                content: n == 6 ? "" : "Reply \(n).\(v) " + String(repeating: "The lamp turns, and the sea answers it. \u{1F30A} ", count: 40),
                                createdAt: Double(n * 10 + 1 + v), status: .complete)
                let s = snapshot(body(system(n, memory: memory), path))
                a.requestSnapshot = s
                whole[a.id] = s
                all.append(a)
                if v == versions - 1 { path.append(a) }
            }
        }
        return (all.shuffled(), whole)
    }

    static func above(_ id: String, _ byId: [String: Message]) -> [Message] {
        var out: [Message] = []
        var at = byId[id]?.parentId
        while let c = at, let m = byId[c] {
            out.append(m)
            at = m.parentId
        }
        return out.reversed()
    }
}
