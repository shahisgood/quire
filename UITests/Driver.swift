import XCTest

/// Where the screen stands, as the app last wrote it down (see `TestRig`).
struct Probe: Decodable {
    var beat: Int
    var time: Double
    var progress: Double
    var front: String?
    var shown: String?
    var place: String
    var path: Int
    var settings: Bool
    var search: Bool
    var setup: Bool
    var box: Bool
    var strip: Bool
    var grid: Bool
    var generating: Bool
    var toast: String
    var selected: Int?
    var messages: Int?
    var draft: String?
    /// The selection's two ends in a reply: across, and the top and bottom of the line each is on.
    var handles: [[Double]]?
    /// How far down the thread is, and where the message box starts below it.
    var offset: Double?
    var foot: Double?
    /// The window open over the chat, and where the buttons that open them are.
    var window: String?
    var buttons: [String: [Double]]?
    /// How much room the long chat takes on disk.
    var long: Int?

    /// A place is showing, whole, with no chat left over it.
    var atPlace: Bool { front == nil && shown == nil && progress == 0 }
    /// A chat is showing, all the way in.
    var inChat: Bool { front != nil && shown == front && progress == 1 }

    var line: String {
        "front=\(front.map { String($0.prefix(8)) } ?? "none") shown=\(shown.map { String($0.prefix(8)) } ?? "none") progress=\(String(format: "%.3f", progress)) box=\(box) place=\(place) settings=\(settings) search=\(search) beat=\(beat)"
    }
}

/// One step of a performance: a finger, and when it lands.
enum Step {
    case tap(CGPoint, at: Double)
    case press(CGPoint, at: Double, held: Double)
    /// A finger that lands, holds still if it's told to, moves through the points in `lasting`,
    /// rests, and lifts.
    case drag([CGPoint], at: Double, lasting: Double, rest: Double, held: Double = 0)
}

@MainActor
class QuireCase: XCTestCase {
    let app = XCUIApplication()
    private static let shared = URL(fileURLWithPath: "/tmp/quire-test", isDirectory: true)

    override func setUp() async throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: Self.shared, withIntermediateDirectories: true)
    }

    /// Opens Quire on its seeded chats, at Chats unless told otherwise.
    func launch(land: String = "chats", extra: [String] = []) {
        for file in ["probe.json", "dump.txt", "ask", "standstill", "sampled"] { try? FileManager.default.removeItem(at: Self.shared.appendingPathComponent(file)) }
        app.terminate()
        app.launchArguments = ["-quire-test", "-quire-land", land, "-ApplePersistenceIgnoreState", "YES"] + extra
        app.launch()
        _ = waitFor(8) { _ in true }
        pause(0.5)
        size = app.frame.size
    }

    // MARK: Reading

    func probe() -> Probe? {
        guard let data = try? Data(contentsOf: Self.shared.appendingPathComponent("probe.json")) else { return nil }
        return try? JSONDecoder().decode(Probe.self, from: data)
    }

    @discardableResult
    func waitFor(_ seconds: Double, _ test: (Probe) -> Bool) -> Bool {
        let limit = Date().addingTimeInterval(seconds)
        repeat {
            // A note written more than a second ago is from a main thread that has stopped.
            if let p = probe(), Date().timeIntervalSince1970 - p.time < 1, test(p) { return true }
            pause(0.03)
        } while Date() < limit
        return false
    }

    func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Who answers a touch on each part of the screen, and what's still under way.
    func dump() -> String {
        let file = Self.shared.appendingPathComponent("dump.txt")
        try? FileManager.default.removeItem(at: file)
        FileManager.default.createFile(atPath: Self.shared.appendingPathComponent("ask").path, contents: Data())
        for _ in 0..<60 {
            pause(0.05)
            if let s = try? String(contentsOf: file, encoding: .utf8) { return s }
        }
        // The Mac it runs on takes a sample of what Quire is stuck in (see `watch-for-a-standstill.sh`).
        let sampled = Self.shared.appendingPathComponent("sampled")
        FileManager.default.createFile(atPath: Self.shared.appendingPathComponent("standstill").path, contents: Data())
        for _ in 0..<300 where !FileManager.default.fileExists(atPath: sampled.path) { pause(0.1) }
        try? FileManager.default.removeItem(at: sampled)
        return "NO ANSWER from the main thread"
    }

    /// The last of what Quire says it did.
    func account(_ lines: Int = 40) -> String {
        let all = (try? String(contentsOf: Self.shared.appendingPathComponent("account.txt"), encoding: .utf8)) ?? ""
        return all.split(separator: "\n").suffix(lines).map { "    " + $0 }.joined(separator: "\n")
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    // MARK: Places on the screen

    /// Asked for once a launch: every question to Quire takes a moment of its main thread.
    private(set) var size = CGSize(width: 402, height: 874)
    var circle: CGPoint { CGPoint(x: 43, y: size.height - 53) }
    var newChat: CGPoint { CGPoint(x: size.width - 43, y: size.height - 53) }
    var box: CGPoint { CGPoint(x: size.width * 0.55, y: size.height - 53) }
    func row(_ title: String) -> CGPoint {
        let f = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.frame
        return CGPoint(x: f.midX, y: f.midY)
    }

    // MARK: Touching

    func play(_ steps: [Step], name: String = "performance") {
        var fingers: [QTFinger] = []
        for step in steps {
            switch step {
            case .tap(let p, let at):
                let f = QTFinger.down(at: p, time: at)
                f.lift(at: at + 0.06)
                fingers.append(f)
            case .press(let p, let at, let held):
                let f = QTFinger.down(at: p, time: at)
                f.lift(at: at + held)
                fingers.append(f)
            case .drag(let points, let at, let lasting, let rest, let held):
                guard let first = points.first else { continue }
                let f = QTFinger.down(at: first, time: at)
                let legs = points.count - 1
                let each = max(2, Int((lasting / Double(max(legs, 1))) / 0.008))
                var t = at + held
                if held > 0 { f.move(to: first, time: t) }
                for i in 0..<legs {
                    for n in 1...each {
                        let u = CGFloat(n) / CGFloat(each)
                        t += lasting / Double(legs * each)
                        f.move(to: CGPoint(x: points[i].x + (points[i + 1].x - points[i].x) * u,
                                           y: points[i].y + (points[i + 1].y - points[i].y) * u), time: t)
                    }
                }
                // A finger that rests still trembles. Without that, the last thing seen of it is it
                // moving, and a scroll it lets go of flies on.
                if rest > 0.05, let end = points.last {
                    for n in 1...max(1, Int(rest / 0.016)) {
                        f.move(to: CGPoint(x: end.x, y: end.y + (n % 2 == 0 ? 0.2 : -0.2)), time: t + Double(n) * 0.016 * 0.98)
                    }
                }
                f.lift(at: t + max(rest, 0.004))
                fingers.append(f)
            }
        }
        let began = Date()
        do { try QTPlayer.play(fingers, name: name) } catch {
            // The simulator now and then never says that it has played something. What the test
            // looks at next says whether it did; how long Quire itself was silent is in its account.
            print("QUIRE UNPLAYED \(name) after \(String(format: "%.1f", Date().timeIntervalSince(began))) s: \(error)\n\(account(12))")
        }
    }

    /// Every frame of the thread and of what's selected in it while `steps` are played and for a
    /// moment after: when, how far down, where the selection starts, and how long it is.
    func traced(_ steps: [Step], name: String, after: Double = 0.3) -> [(time: Double, offset: Double, start: Int, length: Int)] {
        let ask = Self.shared.appendingPathComponent("trace"), answer = Self.shared.appendingPathComponent("trace.txt")
        try? FileManager.default.removeItem(at: answer)
        FileManager.default.createFile(atPath: ask.path, contents: Data())
        pause(0.1)
        play(steps, name: name)
        pause(after)
        try? FileManager.default.removeItem(at: ask)
        for _ in 0..<60 {
            pause(0.05)
            guard let text = try? String(contentsOf: answer, encoding: .utf8) else { continue }
            return text.split(separator: "\n").compactMap { line in
                let f = line.split(separator: " ").compactMap { Double($0) }
                return f.count == 4 ? (f[0], f[1], Int(f[2]), Int(f[3])) : nil
            }
        }
        return []
    }

    /// Waits for the message box to come to rest: where its + is, twice running.
    func boxAtRest() {
        var last: [Double]? = nil
        for _ in 0..<40 {
            let now = probe()?.buttons?["attach"]
            if now != nil, now == last { return }
            last = now
            pause(0.2)
        }
    }

    /// Waits for the thread to stop where it is.
    func threadAtRest() {
        var last: Double? = nil
        for _ in 0..<40 {
            let now = probe()?.offset
            if now != nil, now == last { return }
            last = now
            pause(0.25)
        }
    }

    /// Quire hasn't written its note for two seconds: its main thread has stopped.
    var silent: Bool { (probe().map { Date().timeIntervalSince1970 - $0.time } ?? 99) > 2 }

    func open(_ title: String) {
        tap(row(title))
        XCTAssert(waitFor(8) { $0.inChat }, "\(title) opens")
        pause(0.4)
    }

    func tap(_ p: CGPoint) { play([.tap(p, at: 0)], name: "tap") }
}
