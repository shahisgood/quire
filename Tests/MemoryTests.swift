import XCTest
@testable import Quire

@MainActor
final class MemoryTests: XCTestCase {
    func testAShortWordMakesNoCall() {
        let u = Message(chatId: "c", parentId: nil, role: .user, content: "Continue", status: .complete)
        let r = Message(chatId: "c", parentId: nil, role: .assistant, content: "x", status: .complete)
        XCTAssertNil(MemoryLogic.exchange(user: u, assistant: r))
    }

    func testAnAnswerIsReadOrSaidToBeUnreadable() {
        XCTAssertNil(MemoryLogic.parseOperations(""))
        XCTAssertNil(MemoryLogic.parseOperations("I couldn't find anything"))
        XCTAssertEqual(MemoryLogic.parseOperations("```json\n{\"operations\":[{\"op\":\"none\"}]}\n```")?.first?.op, "none")
    }

    func testWordsInEveryScript() {
        XCTAssertEqual(MemoryLogic.words("Живу в Осло"), ["живу", "осло"])
    }

    func testTheRequestLeavesRoomForAModelThatThinks() {
        let exchange = MemoryLogic.Exchange(user: "I live in Oslo now", assistant: "Nice", userId: "u")
        let body = MemoryLogic.extractionBody(modelId: Catalogue.always.id, model: Catalogue.always, memory: [], batch: [exchange], routing: nil)
        XCTAssertNotEqual(body["reasoning"]?["enabled"]?.boolValue, false, "a model that always thinks isn't asked to stop")
        XCTAssertNotNil(body["max_tokens"])
    }
}
