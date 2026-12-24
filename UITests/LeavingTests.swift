import XCTest

/// Going into a chat and out of it at every speed. After each, Quire has to be back at its place
/// with nothing left over it, and still answer a touch.
@MainActor
final class LeavingTests: QuireCase {
    private var stuck: [String] = []

    /// At rest, and alive: at a place, a row still opens its chat and the circle still leaves it;
    /// in a chat (some touches come too soon to leave one, which isn't being stuck), the circle
    /// leaves it first.
    private func check(_ name: String, leaves: Bool = false, extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        var trouble: String? = nil
        if !waitFor(6, { $0.atPlace || $0.inChat }) {
            trouble = "never came to rest"
        } else {
            if probe()?.inChat == true {
                if leaves { print("QUIRE stayed in the chat: \(name)\n\(account(25))") }
                if !leave() { trouble = "still in the chat" }
            }
            if trouble == nil {
                // One tap that comes to nothing is a tap lost, told apart from a screen that takes none.
                var opened = false
                for n in 1...4 where !opened {
                    tap(quick)
                    opened = waitFor(n == 1 ? 3 : 4) { $0.inChat }
                    if !opened { print("QUIRE LOST  tap \(n) on a row: \(name)\n\(account(12))") }
                }
                if !opened {
                    trouble = "a chat no longer opens"
                } else {
                    tap(circle)
                    if !waitFor(6, { $0.atPlace }) { trouble = "the circle no longer leaves" }
                }
            }
        }
        guard let trouble else {
            print("QUIRE ok    \(name)")
            return
        }
        let note = "\(name): \(trouble); \(probe()?.line ?? "no note")"
        print("QUIRE STUCK \(note)\n\(account())\n\(dump())")
        shot("stuck \(name)")
        stuck.append(note)
        launch(extra: extra)
        quick = row("Quick chat")
    }

    /// Out of the chat in front as a person would: with the box raised a swipe, otherwise the circle.
    private func leave() -> Bool {
        for _ in 0..<3 {
            if probe()?.box == true {
                play([.drag([CGPoint(x: 100, y: size.height * 0.3), CGPoint(x: 380, y: size.height * 0.3)], at: 0, lasting: 0.12, rest: 0)])
            } else {
                tap(circle)
            }
            if waitFor(3, { $0.atPlace }) { return true }
        }
        return false
    }

    private var quick: CGPoint = .zero
    private let gaps: [Double] = [0.02, 0.05, 0.08, 0.11, 0.14, 0.17, 0.2, 0.24, 0.28, 0.33, 0.4, 0.5, 0.7]

    private func finish(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssert(stuck.isEmpty, "\(stuck.count) ways to get stuck:\n" + stuck.joined(separator: "\n"), file: file, line: line)
    }

    func testCircleSoonAfterOpening() {
        launch()
        quick = row("Quick chat")
        let long = row("Long chat")
        for gap in gaps {
            play([.tap(quick, at: 0), .tap(circle, at: 0.06 + gap)])
            check("circle \(gap) after a row")
            play([.tap(long, at: 0), .tap(circle, at: 0.06 + gap)])
            check("circle \(gap) after a long chat's row")
            play([.tap(newChat, at: 0), .tap(circle, at: 0.06 + gap)])
            check("circle \(gap) after New chat")
        }
        finish()
    }

    func testSwipeSoonAfterOpening() {
        launch()
        quick = row("Quick chat")
        let y = size.height * 0.45
        for gap in gaps {
            for (from, lasting) in [(120.0, 0.08), (120.0, 0.2), (3.0, 0.1), (3.0, 0.25)] {
                play([.tap(quick, at: 0), .drag([CGPoint(x: from, y: y), CGPoint(x: 360, y: y + 6)], at: 0.06 + gap, lasting: lasting, rest: 0)])
                check("swipe from \(from) in \(lasting), \(gap) after a row", leaves: true)
            }
        }
        finish()
    }

    func testTouchesWhileLeaving() {
        launch()
        quick = row("Quick chat")
        let y = size.height * 0.45
        for gap in gaps {
            tap(quick)
            waitFor(4) { $0.inChat }
            play([.tap(circle, at: 0), .tap(quick, at: 0.06 + gap), .tap(circle, at: 0.12 + gap * 2)])
            check("circle, row, circle at \(gap)")
            tap(quick)
            waitFor(4) { $0.inChat }
            pause(0.4)
            play([.drag([CGPoint(x: 100, y: y), CGPoint(x: 360, y: y)], at: 0, lasting: 0.1, rest: 0)])
            check("one quick swipe", leaves: true)
            tap(quick)
            waitFor(4) { $0.inChat }
            play([.drag([CGPoint(x: 100, y: y), CGPoint(x: 360, y: y)], at: 0, lasting: 0.1, rest: 0),
                  .drag([CGPoint(x: 100, y: y), CGPoint(x: 360, y: y)], at: 0.12 + gap, lasting: 0.1, rest: 0)])
            check("two swipes \(gap) apart", leaves: true)
            tap(quick)
            waitFor(4) { $0.inChat }
            // A finger holding the chat part way while another taps the circle.
            play([.drag([CGPoint(x: 100, y: y), CGPoint(x: 220, y: y)], at: 0, lasting: 0.15, rest: 0.3 + gap), .tap(circle, at: 0.15 + gap)])
            check("circle under a held swipe at \(gap)", leaves: true)
        }
        finish()
    }

    func testLeavingWithTheKeyboard() {
        launch()
        quick = row("Quick chat")
        let y = size.height * 0.35
        for gap in gaps {
            tap(quick)
            waitFor(4) { $0.inChat }
            play([.tap(box, at: 0), .drag([CGPoint(x: 100, y: y), CGPoint(x: 380, y: y)], at: 0.06 + gap, lasting: 0.12, rest: 0)])
            check("swipe \(gap) after the box was tapped", leaves: true)
            tap(quick)
            waitFor(4) { $0.inChat }
            play([.tap(box, at: 0), .tap(circle, at: 0.06 + gap)])
            pause(0.6)
            if probe()?.front != nil {
                play([.drag([CGPoint(x: 100, y: y), CGPoint(x: 380, y: y)], at: 0, lasting: 0.12, rest: 0)])
            }
            check("circle \(gap) after the box was tapped")
        }
        finish()
    }

    /// Into a chat and straight out of it, over and over: Quire has stopped for good at the first
    /// touch after one of these.
    func testInAndOutOverAndOver() {
        launch()
        quick = row("Quick chat")
        let long = row("Long chat")
        for n in 1...220 {
            let into = n % 5 == 0 ? long : (n % 7 == 0 ? newChat : quick)
            tap(into)
            let arrived = waitFor(6) { $0.inChat }
            if arrived { tap(circle) }
            guard arrived, waitFor(6, { $0.atPlace }) else {
                check("in and out, time \(n)")
                continue
            }
            // Touched again at once, as someone in a hurry would.
            if n % 3 == 0 {
                play([.drag([CGPoint(x: 200, y: size.height * 0.5), CGPoint(x: 206, y: size.height * 0.42)], at: 0, lasting: 0.1, rest: 0)])
            }
        }
        print("QUIRE went in and out 220 times")
        finish()
    }

    /// Whatever a pair of thumbs might do, at random, from a seed that says how to play it again.
    func testThumbsAtRandom() { thumbs(1...60) }

    func testMoreThumbsAtRandom() { thumbs(61...130) }

    /// The first of them again while something else reads the screen, as VoiceOver does: 2.0.8
    /// stopped for good twice this way.
    func testThumbsWhileTheScreenIsRead() { thumbs(1...60, read: true) }

    private func thumbs(_ seeds: ClosedRange<Int>, read: Bool = false) {
        launch()
        quick = row("Quick chat")
        let long = row("Long chat")
        let w = size.width, h = size.height
        for seed in seeds {
            var random = Seeded(UInt64(seed))
            var steps: [Step] = []
            var log: [String] = []
            var t = 0.0
            for _ in 0..<Int.random(in: 4...9, using: &random) {
                t += Double.random(in: 0.03...0.45, using: &random)
                switch Int.random(in: 0..<9, using: &random) {
                case 0, 1: steps.append(.tap(quick, at: t)); log.append("row")
                case 2: steps.append(.tap(long, at: t)); log.append("long")
                case 3, 4: steps.append(.tap(circle, at: t)); log.append("circle")
                case 5: steps.append(.tap(newChat, at: t)); log.append("new")
                case 6: steps.append(.press(circle, at: t, held: 0.45)); log.append("hold"); t += 0.45
                case 7:
                    let lasting = Double.random(in: 0.05...0.3, using: &random)
                    let far = CGFloat.random(in: 0.3...0.95, using: &random) * w
                    steps.append(.drag([CGPoint(x: 40, y: h * 0.45), CGPoint(x: far, y: h * 0.46)], at: t, lasting: lasting, rest: 0))
                    log.append("swipe")
                    t += lasting
                default: steps.append(.tap(CGPoint(x: w * 0.6, y: h * 0.3), at: t)); log.append("page")
                }
                t += 0.06
            }
            play(steps, name: "seed \(seed)")
            if read { for _ in 0..<5 { _ = app.frame } }
            // Whatever is up is put away as a person would, and then the screen has to answer.
            pause(1)
            for _ in 0..<4 where probe()?.atPlace != true {
                if probe()?.box == true {
                    play([.drag([CGPoint(x: 100, y: h * 0.3), CGPoint(x: 380, y: h * 0.3)], at: 0, lasting: 0.12, rest: 0)])
                } else {
                    tap(circle)
                }
                if read { _ = app.frame }
                pause(0.8)
            }
            // Recent items a hold left up are let go of first.
            tap(CGPoint(x: w / 2, y: h * 0.12))
            pause(0.4)
            if probe()?.atPlace != true { tap(circle); pause(0.8) }
            check("seed \(seed): \(log.joined(separator: " "))")
        }
        finish()
    }
}

/// The same numbers every time for the same seed.
struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
