import Foundation

/// A line for the automatic tests' account of what happened (see `TestRig.note`). In a release
/// build it's nothing at all: the words aren't even put together.
nonisolated func rigNote(_ line: @autoclosure () -> String) {
    #if DEBUG
    if TestRig.active { TestRig.note(line()) }
    #endif
}

#if DEBUG
import SwiftUI
import UIKit

/// What the automatic tests need of Quire: a place of its own on disk with chats already in it, an
/// OpenRouter that answers from inside the app, and a running account of where the screen stands.
/// Only in debug builds, and only when a test asks for it with `-quire-test`. The IPA is built for
/// release, where none of this exists.
enum TestRig {
    nonisolated static let arguments = ProcessInfo.processInfo.arguments
    nonisolated static let active = arguments.contains("-quire-test")
    /// First-launch setup is what's being tested: nothing is seeded, and there's no key.
    nonisolated static let fresh = arguments.contains("-quire-fresh")

    /// Text selected as UIKit alone would have it, without the thread scrolling on under a handle:
    /// something to measure Quire's own against.
    nonisolated static let plainSelection = arguments.contains("-quire-plain-selection")

    nonisolated static func value(_ name: String) -> String? {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    /// Where the tests and the app leave notes for each other. A simulated iPhone shares the Mac's
    /// own disk, so both sides can reach it.
    nonisolated static let shared = URL(fileURLWithPath: "/tmp/quire-test", isDirectory: true)

    static weak var app: AppModel?
    static weak var stage: ChatStage?
    static weak var chrome: ChromeState?
    /// The windows of the chat last seen.
    static weak var panels: ChatPanels?
    private static weak var thread: UICollectionView?

    // MARK: On disk

    /// A folder for this run alone, seeded unless the test carries on from the last launch.
    static func prepareRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Quire-test", isDirectory: true)
        if !arguments.contains("-quire-keep") {
            try? FileManager.default.removeItem(at: root)
            SetupRecord.set(fresh ? nil : .done)
            if !fresh { seed(root) }
        }
        return root
    }

    private static func seed(_ root: URL) {
        let messages = root.appendingPathComponent("messages", isDirectory: true)
        try? FileManager.default.createDirectory(at: messages, withIntermediateDirectories: true)
        let coder = JSONEncoder()
        var chats: [Chat] = []
        // `old`: kept as builds up to 2.0.8 kept a chat, every reply with a whole copy of what was
        // sent for it.
        func make(_ id: String, _ title: String, turns: Int, ago: Double, old: Bool = false, reply: (Int) -> String) {
            var chat = Chat(id: id, modelId: "test/quick", memoryEnabled: true)
            chat.title = title
            chat.titled = true
            chat.updatedAt = nowMs() - ago * 60_000
            chat.createdAt = chat.updatedAt - 60_000
            var list: [Message] = []
            var parent: String? = nil
            for n in 0..<turns {
                let ask = Message(id: "\(id)-q\(n)", chatId: id, parentId: parent, role: .user, content: "Question \(n + 1) about \(title.lowercased())",
                                  createdAt: chat.createdAt + Double(n) * 100, status: .complete)
                var answer = Message(id: "\(id)-a\(n)", chatId: id, parentId: ask.id, role: .assistant, content: reply(n), modelId: "test/quick",
                                     createdAt: chat.createdAt + Double(n) * 100 + 50, status: .complete)
                if old {
                    let sent = list.filter { $0.role != .system } + [ask]
                    let body: JSONValue = ["model": "test/quick", "stream": true, "messages": .array(sent.map(RequestBuilder.param(for:)))]
                    answer.requestSnapshot = body.text(pretty: true)
                }
                list += [ask, answer]
                parent = answer.id
            }
            chat.activeLeafId = parent
            chat.lastPreview = "Answer \(turns)"
            try? coder.encode(list).write(to: messages.appendingPathComponent("\(id).json"))
            chats.append(chat)
        }
        make("quick", "Quick chat", turns: 1, ago: 1) { _ in "A short answer, and nothing more." }
        make("reading", "Reading chat", turns: 3, ago: 2) { _ in passage(paragraphs: 14) }
        make("long", "Long chat", turns: Int(value("-quire-turns") ?? "") ?? 80, ago: 3, old: arguments.contains("-quire-old")) { n in
            "## Part \(n + 1)\n\n" + passage(paragraphs: 3) + "\n\n- one thing\n- **another** thing\n\n```swift\nlet n = \(n)\nprint(n)\n```\n"
        }
        make("pictures", "Fourth chat", turns: 2, ago: 4) { _ in passage(paragraphs: 2) }
        try? coder.encode(chats).write(to: root.appendingPathComponent("chats.json"))
        var settings = AppSettings()
        settings.defaultModelId = "test/quick"
        settings.memory.extractionModelId = "test/quick"
        settings.modelDefaultsSettled = true
        settings.ui.theme = value("-quire-theme").flatMap(ThemeChoice.init(rawValue:)) ?? .light
        settings.ui.showContext = true
        try? coder.encode(settings).write(to: root.appendingPathComponent("settings.json"))
        let folder = Folder(id: "garden", name: "Garden", order: 0)
        try? coder.encode([folder]).write(to: root.appendingPathComponent("folders.json"))
    }

    nonisolated static func passage(paragraphs: Int) -> String {
        let line = "The river bends twice before it reaches the mill, and each bend holds a little more of the evening than the last. "
        return (1...paragraphs).map { "Paragraph \($0). " + String(repeating: line, count: 3) }.joined(separator: "\n\n")
    }

    // MARK: What the tests see

    nonisolated private static let account: FileHandle? = {
        let file = shared.appendingPathComponent("account.txt")
        try? FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        // The last run's account is kept beside it, to be read whole once the tests are over.
        let kept = shared.appendingPathComponent("accounts", isDirectory: true)
        try? FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: file, to: kept.appendingPathComponent("\(Int(Date().timeIntervalSince1970)).txt"))
        FileManager.default.createFile(atPath: file.path, contents: nil)
        return try? FileHandle(forWritingTo: file)
    }()

    /// What Quire did and when, written out as it happens, so that it's there to be read even once
    /// the main thread has stopped.
    nonisolated static func note(_ line: String) {
        account?.write(Data(String(format: "%.3f  %@\n", CACurrentMediaTime(), line).utf8))
    }

    private static var beat = 0
    private static var ticker: Timer?

    /// Where the screen stands, written out twenty times a second from the main thread. A note that
    /// has stopped changing is itself an answer: the main thread is stuck.
    static func watch(app: AppModel, stage: ChatStage, chrome: ChromeState) {
        guard active else { return }
        self.app = app
        self.stage = stage
        self.chrome = chrome
        guard ticker == nil else { return }
        _ = watchTouches
        try? FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private static var tickedAt: CFTimeInterval = 0

    private static func tick() {
        guard let app, let stage, let chrome else { return }
        // A main thread kept busy: touches wait for it, and arrive together once it's free.
        let now = CACurrentMediaTime()
        if tickedAt > 0, now - tickedAt > 0.12 { note("main thread busy for \(Int((now - tickedAt) * 1000)) ms") }
        tickedAt = now
        follow()
        beat += 1
        guard beat % 3 == 0 else { return }
        let ask = shared.appendingPathComponent("ask")
        if FileManager.default.fileExists(atPath: ask.path) {
            try? FileManager.default.removeItem(at: ask)
            try? dump().write(to: shared.appendingPathComponent("dump.txt"), atomically: true, encoding: .utf8)
        }
        var note: [String: Any] = [
            "beat": beat, "time": Date().timeIntervalSince1970, "progress": Double(stage.progress),
            "place": app.place.rawValue, "path": app.path.count, "settings": app.settingsOpen, "search": app.searchOpen,
            "setup": app.setupOpen, "box": chrome.boxFocused, "strip": chrome.photoRow, "grid": chrome.photoGrid,
            "generating": app.isAnyGenerating, "toast": app.toasts.current?.text ?? "",
        ]
        note["front"] = app.chatInFront
        note["shown"] = stage.shown
        if let text = ReplyUITextView.holder, text.isFirstResponder {
            note["selected"] = text.selectedRange.length
            if text.selectedRange.length > 0, let range = text.selectedTextRange {
                note["handles"] = [range.start, range.end].map { p in
                    let r = text.convert(text.caretRect(for: p), to: nil)
                    return [Double(r.midX), Double(r.minY), Double(r.maxY)]
                }
            }
        }
        if let cv = threadView() {
            note["offset"] = Double(cv.contentOffset.y)
            note["foot"] = Double(cv.bounds.height - cv.contentInset.bottom + cv.frame.minY)
        }
        note["window"] = panels?.open.map { "\($0)" }
        if let panels {
            note["buttons"] = Dictionary(uniqueKeysWithValues: panels.origins.map { ("\($0.key)", [$0.value.minX, $0.value.minY, $0.value.width, $0.value.height].map(Double.init)) })
        }
        note["long"] = (try? FileManager.default.attributesOfItem(atPath: app.store.messagesDir.appendingPathComponent("long.json").path)[.size]) as? Int
        if let id = app.chatInFront, let s = app.sessions[id] {
            note["messages"] = s.path.count
            note["draft"] = s.draft
        }
        guard let data = try? JSONSerialization.data(withJSONObject: note) else { return }
        try? data.write(to: shared.appendingPathComponent("probe.json"), options: .atomic)
    }

    /// Every window's touches go in the account as they land and lift, with how long each took to
    /// reach the app, so that a touch that did nothing can be told from one that never came.
    private static let watchTouches: Void = {
        guard let theirs = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let ours = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.rigSendEvent(_:))) else { return }
        method_exchangeImplementations(theirs, ours)
    }()

    fileprivate static func saw(_ event: UIEvent, in window: UIWindow) {
        for t in event.allTouches ?? [] where t.window === window && t.phase != .moved && t.phase != .stationary {
            let p = t.location(in: window)
            let name = t.phase == .began ? "down" : (t.phase == .ended ? "up" : "taken away")
            let on = t.view.map { String(describing: type(of: $0)) } ?? "nothing"
            let late = Int((CACurrentMediaTime() - t.timestamp) * 1000)
            note("touch \(name) \(Int(p.x)),\(Int(p.y)), \(late) ms late, \(String(describing: type(of: window))) on \(on.prefix(48))")
        }
    }

    /// The thread of the chat in front.
    private static func threadView() -> UICollectionView? {
        if let thread, thread.window != nil { return thread }
        // None while a place is showing, and nothing to look for.
        guard stage?.shown != nil else { return nil }
        var queue: [UIView] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var seen = 0
        while seen < queue.count, seen < 3000 {
            let v = queue[seen]
            seen += 1
            if let cv = v as? ThreadCollectionView {
                thread = cv
                return cv
            }
            queue += v.subviews
        }
        return nil
    }

    /// While a file called `trace` is there, every frame of the thread and of what's selected in it,
    /// for a test of how a selection moves. Written out once the file goes.
    private static var trace: [String]? = nil

    private static func follow() {
        let asked = FileManager.default.fileExists(atPath: shared.appendingPathComponent("trace").path)
        if asked {
            var line = String(format: "%.3f", CACurrentMediaTime())
            if let cv = threadView() { line += String(format: " %.1f", cv.contentOffset.y) } else { line += " -1" }
            if let text = ReplyUITextView.holder, text.isFirstResponder { line += " \(text.selectedRange.location) \(text.selectedRange.length)" } else { line += " -1 0" }
            if trace == nil { trace = [] }
            if trace?.last.map({ $0.drop(while: { $0 != " " }) }) != line.drop(while: { $0 != " " }) { trace?.append(line) }
        } else if let lines = trace {
            trace = nil
            try? lines.joined(separator: "\n").write(to: shared.appendingPathComponent("trace.txt"), atomically: true, encoding: .utf8)
        }
    }

    /// Everything that decides who gets a touch: what each part of the screen answers with, every
    /// gesture recognizer that isn't at rest, and who has the keyboard.
    private static func dump() -> String {
        var out = ""
        if UIApplication.shared.value(forKey: "ignoringInteractionEvents") as? Bool == true { out += "TOUCHES IGNORED by the whole app\n" }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for w in windows {
            out += "WINDOW \(type(of: w)) key=\(w.isKeyWindow) hidden=\(w.isHidden) level=\(w.windowLevel.rawValue) enabled=\(w.isUserInteractionEnabled) \(w.frame)\n"
            let size = w.bounds.size
            for (name, p) in [("header", CGPoint(x: size.width / 2, y: 90)), ("gear", CGPoint(x: size.width - 40, y: 80)),
                              ("upper", CGPoint(x: size.width / 2, y: size.height * 0.3)), ("middle", CGPoint(x: size.width / 2, y: size.height * 0.5)),
                              ("lower", CGPoint(x: size.width / 2, y: size.height * 0.75)), ("circle", CGPoint(x: 43, y: size.height - 53)),
                              ("foot", CGPoint(x: size.width / 2, y: size.height - 53)), ("new", CGPoint(x: size.width - 43, y: size.height - 53))] {
                var chain: [String] = []
                var v = w.hitTest(p, with: nil)
                while let u = v, chain.count < 7 {
                    chain.append("\(String(describing: type(of: u)).prefix(60))\(u.isUserInteractionEnabled ? "" : "(off)")")
                    v = u.superview
                }
                out += "  \(name): \(chain.isEmpty ? "nothing" : chain.joined(separator: " < "))\n"
            }
            var queue: [UIView] = [w]
            var seen = 0
            while !queue.isEmpty, seen < 6000 {
                let v = queue.removeFirst()
                seen += 1
                if !v.isUserInteractionEnabled, v.bounds.width > 300, v.bounds.height > 300 {
                    out += "  OFF \(type(of: v)) \(v.frame)\n"
                }
                for g in v.gestureRecognizers ?? [] where g.state != .possible {
                    out += "  GESTURE \(type(of: g)) state=\(g.state.rawValue) touches=\(g.numberOfTouches) on \(type(of: v)) name=\(g.name ?? "-")\n"
                }
                if v.isFirstResponder { out += "  FIRST RESPONDER \(type(of: v))\n" }
                queue += v.subviews
            }
            out += "  views seen: \(seen)\n"
            var vcs: [UIViewController] = w.rootViewController.map { [$0] } ?? []
            while !vcs.isEmpty {
                let vc = vcs.removeFirst()
                if let p = vc.presentedViewController { out += "  PRESENTED \(type(of: p)) by \(type(of: vc)) leaving=\(p.isBeingDismissed) arriving=\(p.isBeingPresented)\n"; vcs.append(p) }
                if let nav = vc as? UINavigationController {
                    out += "  NAV \(nav.viewControllers.count) deep, transition=\(nav.transitionCoordinator != nil), frame \(nav.view.frame), pop=\(nav.interactivePopGestureRecognizer?.isEnabled ?? false)/\(nav.interactivePopGestureRecognizer?.state.rawValue ?? -1)\n"
                }
                vcs += vc.children
            }
        }
        return out
    }
}

private extension UIWindow {
    /// Stands in for `sendEvent` (the two are exchanged), so the call inside is UIKit's own.
    @objc func rigSendEvent(_ event: UIEvent) {
        if event.type == .touches { TestRig.saw(event, in: self) }
        rigSendEvent(event)
    }
}

// MARK: - OpenRouter, from inside the app

/// Answers for OpenRouter without the network: a small catalogue, a key, and replies streamed a
/// few words at a time. What a request asked for is left in `shared` for a test to read.
nonisolated final class StubOpenRouter: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func stopLoading() { lock.withLock { stopped = true } }
    private var live: Bool { lock.withLock { !stopped } }

    override func startLoading() {
        let path = request.url?.path ?? ""
        if path.hasSuffix("/models") { return answer(Self.models) }
        if path.hasSuffix("/key") { return answer(#"{"data":{"label":"test key","usage":1.5,"limit":null,"is_free_tier":false}}"#) }
        if path.hasSuffix("/generation") { return answer(#"{"data":{"total_cost":0.0001,"native_tokens_prompt":10,"native_tokens_completion":20}}"#) }
        let body = Self.body(of: request)
        try? body.write(to: TestRig.shared.appendingPathComponent("request-\(Int(Date().timeIntervalSince1970 * 1000)).json"))
        let asked = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        guard asked["stream"] as? Bool == true else {
            return answer(#"{"id":"gen-side","model":"test/quick","choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"A title"}}],"usage":{"prompt_tokens":5,"completion_tokens":5,"cost":0.00001}}"#)
        }
        let words = Int(TestRig.value("-quire-words") ?? "") ?? 120
        respond(type: "text/event-stream")
        let queue = DispatchQueue(label: "quire.stub")
        func send(_ n: Int) {
            guard live else { return }
            if n < words {
                let word = n % 40 == 39 ? "words.\\n\\n" : "words "
                chunk(#"{"id":"gen-main","model":"test/quick","choices":[{"delta":{"content":"\#(word)"}}]}"#)
                queue.asyncAfter(deadline: .now() + 0.02) { send(n + 1) }
            } else {
                chunk(#"{"id":"gen-main","model":"test/quick","choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":10,"completion_tokens":120,"cost":0.0002}}"#)
                client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        queue.asyncAfter(deadline: .now() + 0.15) { send(0) }
    }

    private func chunk(_ json: String) { client?.urlProtocol(self, didLoad: Data("data: \(json)\n\n".utf8)) }

    private func respond(type: String) {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    private func answer(_ json: String) {
        respond(type: "application/json")
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            out.append(buffer, count: n)
        }
        return out
    }

    private static let models = #"""
    {"data":[
     {"id":"test/quick","name":"Test: Quick","created":1,"context_length":200000,
      "architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},
      "pricing":{"prompt":"0.000001","completion":"0.000002"},
      "supported_parameters":["tools","reasoning","max_tokens","temperature"],
      "reasoning":{"mandatory":false,"default_enabled":true,"supported_efforts":["max","high","low","none"],"default_effort":"high"}},
     {"id":"test/plain","name":"Test: Plain","created":1,"context_length":32000,
      "architecture":{"input_modalities":["text"],"output_modalities":["text"]},
      "pricing":{"prompt":"0","completion":"0"},"supported_parameters":["max_tokens","temperature"]}
    ]}
    """#
}
#endif
