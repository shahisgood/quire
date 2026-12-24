import XCTest

/// The message box's buttons and windows: each answers wherever a thumb lands on it, and a tap
/// anywhere else puts its window away.
@MainActor
final class BoxTests: QuireCase {
    private var wrong: [String] = []

    /// Quire has stopped answering, so there's no more to learn from this test.
    private struct Silent: Error {}

    private func expect(_ ok: Bool, _ what: String) throws {
        print("QUIRE \(ok ? "ok   " : "WRONG") \(what)")
        if !ok {
            print(account(30))
            wrong.append(what)
            shot(what)
            pause(1)
            if silent {
                print("QUIRE SILENT \(what)\n\(dump())")
                throw Silent()
            }
        }
    }

    private func finish(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssert(wrong.isEmpty, "\(wrong.count) wrong:\n" + wrong.joined(separator: "\n"), file: file, line: line)
    }

    private func button(_ name: String) -> CGRect {
        guard let b = probe()?.buttons?[name], b.count == 4 else { return .zero }
        return CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
    }

    private func closed() -> Bool { waitFor(1) { $0.window == nil } }

    /// Taps all over a button and round its edges, as far out as Apple's 44 points reach.
    func testEveryPartOfTheButtonsAnswers() throws {
        launch(land: "chat:quick")
        waitFor(8) { $0.inChat }
        for typing in [false, true] {
            if typing {
                tap(box)
                waitFor(5) { $0.box }
            }
            let state = typing ? "open" : "folded"
            // Open, the model's button starts where +'s own reach ends.
            let side = typing ? 19 : 21
            for (dx, dy) in [(0, 0), (-21, 0), (side, 0), (0, -21), (0, 21), (-17, -17), (17, 17), (-17, 17), (17, -17)] {
                boxAtRest()
                let r = button("attach")
                tap(CGPoint(x: r.midX + CGFloat(dx), y: r.midY + CGFloat(dy)))
                try expect(waitFor(1) { $0.window == "attach" }, "\(state): + answers \(dx), \(dy) from its middle")
                pause(0.3)
                if probe()?.window != nil { tap(CGPoint(x: r.midX, y: r.midY)) }
                try expect(closed(), "\(state): + closes its window")
                pause(0.35)
                if probe()?.box != typing { tap(typing ? box : CGPoint(x: size.width / 2, y: size.height * 0.3)); pause(0.6) }
            }
            guard typing else { continue }
            for name in ["model", "levels"] {
                for (dx, dy) in [(0.0, -1.0), (0, 1), (-1, 0), (1, 0)] {
                    boxAtRest()
                    let r = button(name)
                    tap(CGPoint(x: r.midX + dx * (r.width / 2 - 2), y: r.midY + dy * 24))
                    try expect(waitFor(1) { $0.window == name }, "\(name) answers at \(dx), \(dy)")
                    pause(0.3)
                    tap(CGPoint(x: size.width / 2, y: size.height * 0.16))
                    try expect(closed(), "\(name) closes with a tap on the chat")
                    pause(0.35)
                }
            }
        }
        finish()
    }

    /// A tap anywhere but its own button closes a window, and does nothing else.
    func testATapOutsideClosesAWindow() throws {
        launch(land: "chat:quick")
        waitFor(8) { $0.inChat }
        for typing in [false, true] {
            if typing {
                tap(box)
                waitFor(5) { $0.box }
            }
            boxAtRest()
            let state = typing ? "open" : "folded"
            let r = button("attach")
            // Folded, the text is beside +; open, it's above.
            let text = typing ? CGPoint(x: size.width / 2, y: r.minY - 24) : CGPoint(x: size.width * 0.6, y: r.midY)
            let edge = typing ? CGPoint(x: size.width - 60, y: r.midY) : CGPoint(x: size.width - 26, y: r.midY)
            for (where_, p) in [("the chat", CGPoint(x: size.width / 2, y: size.height * 0.16)), ("the text", text),
                                ("the box's empty end", edge), ("the bar", CGPoint(x: size.width / 2, y: 80))] {
                tap(CGPoint(x: r.midX, y: r.midY))
                try expect(waitFor(1) { $0.window == "attach" }, "\(state): attach opens")
                pause(0.4)
                tap(p)
                try expect(closed(), "\(state): a tap on \(where_) closes it")
                pause(0.4)
                try expect(probe()?.box == typing, "\(state): and leaves the keyboard as it was")
                try expect(probe()?.inChat == true, "\(state): and the chat")
            }
        }
        finish()
    }

    /// + a moment after the box has folded, opened, or let a window go.
    func testPlusWhileTheBoxMoves() throws {
        launch(land: "chat:quick")
        waitFor(8) { $0.inChat }
        let chat = CGPoint(x: size.width / 2, y: size.height * 0.3)
        boxAtRest()
        let r = button("attach")
        let plus = CGPoint(x: r.midX, y: r.midY)
        for gap in [0.05, 0.12, 0.2, 0.3, 0.45] {
            tap(box)
            waitFor(5) { $0.box }
            boxAtRest()
            tap(chat)
            // From the moment + is back where it's seen to be.
            waitFor(3) { p in !p.box && (p.buttons?["attach"].map { abs($0[1] - r.minY) < 2 } ?? false) }
            pause(gap)
            tap(plus)
            try expect(waitFor(1.5) { $0.window == "attach" }, "+ \(gap) after the box folded")
            if probe()?.window == nil { tap(plus); pause(0.6) }
            pause(0.4)
            play([.tap(plus, at: 0), .tap(plus, at: 0.06 + gap)])
            pause(0.5)
            try expect(waitFor(1.5) { $0.window == "attach" }, "+ closes and opens again \(gap) later")
            pause(0.3)
            tap(chat)
            try expect(closed(), "and closes with a tap on the chat")
            pause(0.4)
        }
        // Held, the strip of photos rises; let go and tapped away, + is a button again at once.
        play([.press(plus, at: 0, held: 0.8)])
        try expect(waitFor(1) { $0.strip }, "a hold raises the photos")
        try expect(probe()?.window == nil, "and opens nothing else")
        tap(chat)
        try expect(waitFor(1) { !$0.strip }, "a tap on the chat puts them away")
        pause(0.3)
        tap(plus)
        try expect(waitFor(1) { $0.window == "attach" }, "+ answers the next tap")
        // The photo grid, in the keyboard's place, goes with a tap on the chat as the keyboard does.
        pause(0.4)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch.tap()
        try expect(waitFor(2) { $0.grid }, "Photos opens the grid")
        pause(0.6)
        shot("photo grid")
        tap(chat)
        try expect(waitFor(1) { !$0.grid }, "a tap on the chat puts the grid away")
        finish()
    }

    /// Each window opened and closed over and over: Quire has stopped for good as one opened.
    func testWindowsOverAndOver() throws {
        launch(land: "chat:quick")
        waitFor(8) { $0.inChat }
        tap(box)
        waitFor(5) { $0.box }
        for n in 1...12 {
            for name in ["levels", "model", "attach", "context"] {
                boxAtRest()
                let r = button(name)
                tap(CGPoint(x: r.midX, y: r.midY))
                try expect(waitFor(3) { $0.window == name }, "\(name) opens, time \(n)")
                if n == 1 { pause(0.8); shot("\(name) window") }
                tap(CGPoint(x: size.width / 2, y: 80))
                try expect(waitFor(3) { $0.window == nil }, "\(name) closes, time \(n)")
            }
        }
        finish()
    }

    /// The circle beside the box, under a thumb that rolls as it presses.
    func testTheCircleAnswersARollingThumb() throws {
        launch()
        for (dx, dy) in [(0.0, 0.0), (14.0, 3.0), (-14.0, 6.0), (4.0, -16.0), (16.0, -10.0)] {
            open("Quick chat")
            play([.drag([circle, CGPoint(x: circle.x + dx, y: circle.y + dy)], at: 0, lasting: 0.07, rest: 0.02)])
            try expect(waitFor(1.5) { $0.atPlace }, "the circle answers a thumb that rolls \(dx), \(dy)")
            if probe()?.atPlace != true { tap(circle); waitFor(2) { $0.atPlace } }
            pause(0.3)
        }
        finish()
    }
}
