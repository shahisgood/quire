import XCTest

/// Selecting words in a reply, as in any other app: held to pick a word, a handle dragged, and the
/// chat scrolling on under a finger held at its edge.
@MainActor
final class SelectionTests: QuireCase {
    private typealias Frames = [(time: Double, offset: Double, start: Int, length: Int)]

    /// Every change in a trace, for reading in the log.
    private func tell(_ name: String, _ frames: Frames) {
        guard let t0 = frames.first?.time else { print("QUIRE trace \(name): nothing"); return }
        print("QUIRE trace \(name) (\(frames.count) frames)")
        for f in frames { print(String(format: "  %.3f  y %.1f  %d+%d", f.time - t0, f.offset, f.start, f.length)) }
    }

    /// How often the length went back on itself by more than a letter or two while it should only
    /// have grown: the flicker of two hands on one selection.
    private func reversals(_ frames: Frames) -> Int {
        var n = 0
        for (a, b) in zip(frames, frames.dropFirst()) where b.length < a.length - 2 { n += 1 }
        return n
    }

    private func reading(extra: [String] = []) {
        launch(extra: extra)
        open("Reading chat")
        let x = size.width / 2
        // Up into the last reply, so there's text to go to both ways. Slowly, and as often as it
        // takes to be far enough: how far a drag gets depends on how many frames see it.
        let end = probe()?.offset ?? 0
        for _ in 0..<8 where end - (probe()?.offset ?? 0) < 700 {
            play([.drag([CGPoint(x: x, y: size.height * 0.3), CGPoint(x: x, y: size.height * 0.62)], at: 0, lasting: 1, rest: 0.3)])
            threadAtRest()
        }
        threadAtRest()
        print("QUIRE reading \(Int(end - (probe()?.offset ?? 0))) above the end")
        if end - (probe()?.offset ?? 0) < 300 { print(account(30)) }
        pause(0.6)
    }

    private func nothingPicked() {
        print(account(25))
        if silent { print("QUIRE SILENT\n\(dump())") }
        shot("nothing picked")
        XCTFail("nothing picked")
    }

    private var middle: CGPoint { CGPoint(x: size.width * 0.45, y: size.height * 0.42) }

    func testHoldingPicksAWord() {
        reading()
        play([.press(middle, at: 0, held: 0.8)])
        pause(0.8)
        shot("a word picked")
        guard let p = probe() else { return XCTFail("no note") }
        XCTAssertGreaterThan(p.selected ?? 0, 0, "a word is picked")
        XCTAssertLessThan(p.selected ?? 0, 24, "and only a word")
        XCTAssert(app.menuItems["Copy"].waitForExistence(timeout: 2) || app.buttons["Copy"].exists, "with Copy over it")
        // A tap elsewhere lets it go, and leaves the chat where it was.
        let y = p.offset ?? 0
        tap(CGPoint(x: size.width * 0.5, y: size.height * 0.2))
        pause(0.6)
        XCTAssertEqual(probe()?.selected ?? 0, 0, "a tap elsewhere lets it go")
        XCTAssertEqual(probe()?.offset ?? 0, y, accuracy: 1)
    }

    /// The end handle taken down to the message box and held there: the chat scrolls on and the
    /// selection grows with it, without a flicker.
    func testAHandleHeldAtTheFootScrollsOn() {
        reading()
        play([.press(middle, at: 0, held: 0.7)])
        pause(0.8)
        guard let before = probe(), let end = before.handles?.last, let foot = before.foot else { return nothingPicked() }
        let grip = CGPoint(x: end[0], y: end[2] + 6)
        let frames = traced([.drag([grip, CGPoint(x: size.width * 0.5, y: foot - 90), CGPoint(x: size.width * 0.55, y: foot - 14)],
                                   at: 0, lasting: 0.9, rest: 2.2, held: 0.12)], name: "end handle at the foot")
        tell("end handle at the foot", frames)
        shot("end handle at the foot")
        let moved = (frames.last?.offset ?? 0) - (frames.first?.offset ?? 0)
        print("QUIRE result end handle: moved \(Int(moved)), length \(before.selected ?? 0) to \(frames.last?.length ?? 0), back on itself \(reversals(frames)) times")
        XCTAssertGreaterThan(moved, 250, "the chat scrolls on under a held handle")
        XCTAssertGreaterThan(frames.last?.length ?? 0, 400, "and the selection with it")
        XCTAssertEqual(reversals(frames), 0, "steadily")
        pause(0.5)
        XCTAssertGreaterThan(probe()?.selected ?? 0, 400, "and it stays as the finger lifts")
    }

    func testAHandleHeldAtTheTopScrollsBack() {
        reading()
        play([.press(middle, at: 0, held: 0.7)])
        pause(0.8)
        guard let before = probe(), let start = before.handles?.first else { return nothingPicked() }
        let grip = CGPoint(x: start[0], y: start[1] - 6)
        let frames = traced([.drag([grip, CGPoint(x: size.width * 0.5, y: 200), CGPoint(x: size.width * 0.45, y: 128)],
                                   at: 0, lasting: 0.9, rest: 2.2, held: 0.12)], name: "start handle at the top")
        tell("start handle at the top", frames)
        shot("start handle at the top")
        let moved = (frames.last?.offset ?? 0) - (frames.first?.offset ?? 0)
        print("QUIRE result start handle: moved \(Int(moved)), length \(before.selected ?? 0) to \(frames.last?.length ?? 0), back on itself \(reversals(frames)) times")
        XCTAssertLessThan(moved, -250, "the chat scrolls back under a held handle")
        XCTAssertGreaterThan(frames.last?.length ?? 0, 400)
        XCTAssertEqual(reversals(frames), 0, "steadily")
    }

    /// What UIKit does left to itself, told in the log and never failed: something to read Quire's
    /// own against.
    func testUIKitAlone() {
        reading(extra: ["-quire-plain-selection"])
        play([.press(middle, at: 0, held: 0.7)])
        pause(0.8)
        guard let before = probe(), let end = before.handles?.last, let foot = before.foot else { return }
        let grip = CGPoint(x: end[0], y: end[2] + 6)
        tell("UIKit alone, end handle", traced([.drag([grip, CGPoint(x: size.width * 0.5, y: foot - 90), CGPoint(x: size.width * 0.55, y: foot - 14)],
                                                     at: 0, lasting: 0.9, rest: 1.2, held: 0.12)], name: "plain handle"))
        tap(CGPoint(x: size.width * 0.5, y: size.height * 0.16))
        pause(0.6)
        tell("UIKit alone, held and dragged", traced([.drag([middle, CGPoint(x: size.width * 0.6, y: middle.y + 40), CGPoint(x: size.width * 0.3, y: foot - 120)],
                                                           at: 0, lasting: 0.9, rest: 0.6, held: 0.8)], name: "plain hold"))
        shot("UIKit alone")
    }

    /// Held and dragged in one movement, without lifting between.
    func testHoldingAndDraggingOn() {
        reading()
        guard let foot = probe()?.foot else { return XCTFail("no note") }
        let frames = traced([.drag([middle, CGPoint(x: size.width * 0.5, y: foot - 90), CGPoint(x: size.width * 0.55, y: foot - 14)],
                                   at: 0, lasting: 0.9, rest: 2.2, held: 0.8)], name: "held and dragged")
        tell("held and dragged", frames)
        shot("held and dragged")
        let moved = (frames.last?.offset ?? 0) - (frames.first?.offset ?? 0)
        print("QUIRE result held and dragged: moved \(Int(moved)), length to \(frames.last?.length ?? 0), back on itself \(reversals(frames)) times")
        XCTAssertGreaterThan(moved, 250)
        XCTAssertGreaterThan(frames.last?.length ?? 0, 400)
        XCTAssertEqual(reversals(frames), 0, "steadily")
    }

    /// With the keyboard up, holding a word puts the keyboard away. What's under the finger stays.
    func testHoldingAWordWithTheKeyboardUp() {
        reading()
        tap(box)
        waitFor(5) { $0.box }
        pause(0.8)
        let frames = traced([.press(CGPoint(x: size.width * 0.45, y: size.height * 0.3), at: 0, held: 1.4)], name: "held over the keyboard", after: 0)
        tell("held over the keyboard", frames)
        let ys = frames.map(\.offset)
        XCTAssertLessThan((ys.max() ?? 0) - (ys.min() ?? 0), 2, "the words stay under the finger")
        XCTAssert(waitFor(2) { ($0.selected ?? 0) > 0 }, "the word is picked")
        shot("held over the keyboard")
    }

    /// The handles at the first and last words of a reply can be taken hold of like any other.
    func testHandlesAtTheEdgesOfAReply() {
        reading()
        play([.press(middle, at: 0, held: 0.7)])
        pause(0.8)
        // The start handle dragged to the start of a line: its knob stands in the margin.
        guard let start = probe()?.handles?.first else { return nothingPicked() }
        play([.drag([CGPoint(x: start[0], y: start[1] - 6), CGPoint(x: 21, y: start[1] - 4)], at: 0, lasting: 0.5, rest: 0.2, held: 0.12)])
        pause(0.6)
        guard let edge = probe()?.handles?.first, let length = probe()?.selected else { return XCTFail("let go") }
        shot("a handle in the margin")
        print("QUIRE result margin: handle at \(edge)")
        play([.drag([CGPoint(x: max(4, edge[0] - 8), y: edge[1] - 6), CGPoint(x: size.width * 0.5, y: edge[1] - 60)], at: 0, lasting: 0.5, rest: 0.2, held: 0.12)])
        pause(0.5)
        XCTAssertGreaterThan(probe()?.selected ?? 0, length, "it moves when it's taken hold of from the margin")
    }
}
