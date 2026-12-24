import XCTest
@testable import Quire

@MainActor
final class SetupTests: XCTestCase {
    func testAnEmptyQuireOpensSetup() {
        XCTAssertEqual(SetupRecord.decide(stage: nil, hasKey: false, hasChats: false), .open(seed: true))
        XCTAssertEqual(SetupRecord.decide(stage: .done, hasKey: false, hasChats: false), .none)
    }
}
