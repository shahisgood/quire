import XCTest
@testable import Quire

/// Whether a launch opens first-launch setup.
@MainActor
final class SetupTests: XCTestCase {
    private func decide(_ stage: SetupRecord.Stage?, key: Bool = false, chats: Bool = false, settings: Bool = false) -> SetupRecord.Decision {
        SetupRecord.decide(stage: stage, hasKey: key, hasChats: chats, hasSettings: settings)
    }

    func testAnEmptyQuireOpensSetup() {
        XCTAssertEqual(decide(nil), .open(seed: true))
        XCTAssertEqual(decide(.done), .none)
    }

    /// Deleting Quire leaves its key in the phone's Keychain. The key alone isn't a Quire in use.
    func testAKeyLeftByAnEarlierInstallStillOpensSetup() {
        XCTAssertEqual(decide(nil, key: true), .open(seed: true))
    }

    func testAnUpdateFromBeforeSetupIsLeftAlone() {
        XCTAssertEqual(decide(nil, key: true, settings: true), .markDone)
        XCTAssertEqual(decide(nil, chats: true, settings: true), .markDone)
    }

    func testSetupLeftPartWayIsPickedUp() {
        XCTAssertEqual(decide(.started, key: true, settings: true), .open(seed: false))
    }
}
