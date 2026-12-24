import XCTest

/// Chats of hundreds of turns: opened, scrolled back through, written in, and shrunk on disk by an
/// update, without a stumble.
@MainActor
final class LongChatTests: QuireCase {
    /// The longest the main thread went without a beat while something was done.
    private func longestSilence(_ work: () -> Void) -> Double {
        let from = probe()?.beat ?? 0, began = Date()
        work()
        let beats = (probe()?.beat ?? 0) - from
        return Date().timeIntervalSince(began) - Double(beats) / 60
    }

    func testAVeryLongChatOpensScrollsAndTakesAMessage() {
        launch(extra: ["-quire-turns", "400"])
        let began = Date()
        tap(row("Long chat"))
        XCTAssert(waitFor(10) { $0.inChat }, "it opens")
        print("QUIRE long chat in front after \(String(format: "%.2f", Date().timeIntervalSince(began))) s")
        pause(0.6)
        shot("long chat, at its end")
        let x = size.width / 2
        var last = probe()?.offset ?? 0
        let lost = longestSilence {
            for n in 0..<14 {
                play([.drag([CGPoint(x: x, y: size.height * 0.25), CGPoint(x: x, y: size.height * 0.75)], at: 0, lasting: 0.25, rest: 0)])
                pause(0.7)
                let now = probe()?.offset ?? 0
                if now >= last { print(account(20)) }
                XCTAssertLessThan(now, last, "flick \(n) goes further back")
                last = now
            }
        }
        print("QUIRE long chat: \(String(format: "%.2f", lost)) s of the scroll without a beat")
        shot("long chat, scrolled back")
        // Held still, nothing moves: rows measured above don't push the words about.
        pause(0.8)
        let still = probe()?.offset ?? 0
        pause(0.8)
        XCTAssertEqual(probe()?.offset ?? 0, still, accuracy: 0.5, "the page stands still")
        // Written in from up there: the message goes at the end, and the reply is followed.
        let had = probe()?.messages ?? 0
        tap(box)
        XCTAssert(waitFor(6) { $0.box }, "the box opens")
        pause(0.5)
        app.typeText("Hello from the middle")
        XCTAssert(waitFor(3) { $0.draft == "Hello from the middle" }, "typing lands")
        app.buttons["Send"].tap()
        XCTAssert(waitFor(3) { ($0.messages ?? 0) == had + 2 }, "the message is sent")
        XCTAssert(waitFor(12) { !$0.generating }, "and answered")
        pause(0.6)
        shot("long chat, answered")
        tap(circle)
        if !waitFor(1.5, { $0.atPlace }) { tap(CGPoint(x: x, y: size.height * 0.3)); pause(0.6); tap(circle) }
        XCTAssert(waitFor(2) { $0.atPlace }, "and left")
    }

    /// A chat kept as 2.0.8 kept it, found by an update: it shrinks on its own, open or not, and
    /// reads the same after.
    func testAnUpdateShrinksALongChat() {
        launch(extra: ["-quire-turns", "120", "-quire-old"])
        guard let before = probe()?.long else { return XCTFail("no chat on disk") }
        open("Long chat")
        let count = probe()?.messages
        XCTAssert(waitFor(20) { ($0.long ?? .max) < before / 5 }, "it shrinks from \(before)")
        print("QUIRE size  long chat on disk: \(before) bytes, then \(probe()?.long ?? 0)")
        XCTAssertEqual(probe()?.messages, count, "with every message still there")
        XCTAssert(waitFor(1) { $0.inChat }, "and the chat still open")
        shot("a chat after it shrank")
    }
}
