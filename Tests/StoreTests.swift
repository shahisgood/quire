import XCTest
@testable import Quire

/// The one-time change of the chats an update finds on the phone to the shorter way they're kept.
@MainActor
final class StoreTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("quire-store-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAnUpdateShrinksTheChatsAlreadyThere() async throws {
        let store = Store(root: root)
        for n in 0..<4 {
            try JSONEncoder().encode(Old.chat(turns: 20 + n * 10, memory: n % 2 == 0).messages)
                .write(to: store.messagesDir.appendingPathComponent("chat\(n).json"))
        }
        let damaged = store.messagesDir.appendingPathComponent("bad.json")
        try Data("[{broken".utf8).write(to: damaged)
        let before = store.diskUsage()
        let opened = store.loadMessages("chat2")

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            store.shrinkChats { _ in done.resume() }
            // Edited while the change runs: the edit has to win.
            var edited = opened
            edited[0].content += " edited meanwhile"
            store.saveMessages("chat2", edited)
            XCTAssertTrue(store.loadMessages("chat2")[0].content.hasSuffix("edited meanwhile"), "read as saved, before it's written")
        }
        await store.flush()

        XCTAssertTrue(store.loadMessages("chat2")[0].content.hasSuffix("edited meanwhile"))
        for n in 0..<4 {
            let messages = store.loadMessages("chat\(n)")
            XCTAssertGreaterThanOrEqual(messages.count, 40)
            XCTAssertFalse(RequestRecord.needsShrinking(messages), "chat\(n)")
        }
        XCTAssertEqual(try String(contentsOf: damaged, encoding: .utf8), "[{broken", "a file it can't read is left as it was")
        XCTAssertLessThan(store.diskUsage() * 5, before)

        // The next launch finds it done, and every request still reads back.
        let again = Store(root: root)
        let asked = expectation(description: "nothing to do")
        asked.isInverted = true
        again.shrinkChats { bytes in if bytes > 0 { asked.fulfill() } }
        await fulfillment(of: [asked], timeout: 1)
        let messages = again.loadMessages("chat1")
        let byId = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        for m in messages where m.role == .assistant {
            XCTAssertTrue(RequestRecord.isWhole(RequestRecord.text(of: m, before: Old.above(m.id, byId)) ?? ""), m.id)
        }
    }
}
