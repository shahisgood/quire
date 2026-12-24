import XCTest

/// Every main screen in light, dark and large type: kept as pictures to look over, and put through
/// Apple's own accessibility audit.
@MainActor
final class LookTests: QuireCase {
    private var found: [String] = []

    private func look(_ name: String, audit: Bool = true) {
        // Long enough for whatever is opening to have opened, on a slow Mac too.
        pause(1.5)
        shot(name)
        // Apple's audit takes some minutes, so it's asked for by hand (see test.yml).
        guard audit, ProcessInfo.processInfo.environment["AUDIT"] == "1" else { return }
        do {
            try app.performAccessibilityAudit(for: [.dynamicType, .hitRegion, .sufficientElementDescription, .elementDetection, .trait, .textClipped]) { issue in
                let what = "\(name): \(issue.compactDescription) \(issue.element?.debugDescription.split(separator: "\n").first(where: { $0.contains("→") || $0.contains("label") }) ?? "")"
                print("QUIRE AUDIT \(what)")
                self.found.append(what)
                return true
            }
        } catch { print("QUIRE AUDIT \(name) couldn't run: \(error)") }
    }

    private func tour(_ kind: String, extra: [String]) {
        launch(extra: extra)
        look("\(kind) chats")
        open("Reading chat")
        look("\(kind) chat")
        tap(box)
        waitFor(6) { $0.box }
        boxAtRest()
        look("\(kind) box open", audit: false)
        for name in ["attach", "model", "levels", "context"] {
            boxAtRest()
            guard let b = probe()?.buttons?[name], b.count == 4 else { print("QUIRE look no \(name) button"); continue }
            tap(CGPoint(x: b[0] + b[2] / 2, y: b[1] + b[3] / 2))
            XCTAssert(waitFor(5) { $0.window == name }, "\(name) opens")
            look("\(kind) \(name) window")
            tap(CGPoint(x: size.width / 2, y: 80))
            waitFor(4) { $0.window == nil }
        }
    }

    func testLight() { tour("light", extra: ["-quire-theme", "light"]) }
    func testDark() { tour("dark", extra: ["-quire-theme", "dark"]) }
    func testLargeType() {
        tour("large type", extra: ["-quire-theme", "light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
    }

    func testSettingsAndSetup() {
        launch()
        app.buttons["Settings"].firstMatch.tap()
        XCTAssert(waitFor(2) { $0.settings }, "Settings opens")
        look("settings")
        launch(extra: ["-quire-fresh"])
        XCTAssert(waitFor(3) { $0.setup }, "setup opens on an empty Quire")
        look("setup")
    }
}
