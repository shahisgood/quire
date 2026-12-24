import XCTest
@testable import Quire

/// Models as OpenRouter's list describes them, one of each kind that matters to what's asked of it.
@MainActor
enum Catalogue {
    static func model(_ id: String, reasoning: String?, tools: Bool = true) -> ORModel {
        let parameters = ["max_tokens", "temperature"] + (tools ? ["tools"] : []) + (reasoning == nil ? [] : ["reasoning"])
        let listed = parameters.map { "\"\($0)\"" }.joined(separator: ",")
        let json = """
        {"id":"\(id)","name":"\(id)","created":1,"context_length":200000,
         "architecture":{"input_modalities":["text"],"output_modalities":["text"]},
         "pricing":{"prompt":"0.000001","completion":"0.000002"},
         "supported_parameters":[\(listed)]\(reasoning.map { ",\"reasoning\":\($0)" } ?? "")}
        """
        return ORParse.model(JSONValue.parse(Data(json.utf8))!)!
    }

    /// Always thinks, at any of five levels.
    static let always = model("test/always", reasoning: #"{"mandatory":true,"supported_efforts":["max","xhigh","high","medium","low"],"default_effort":"medium"}"#)
    /// Can be told not to, and has no Extra high.
    static let threeLevels = model("test/three", reasoning: #"{"mandatory":false,"default_enabled":true,"supported_efforts":["max","high","low","none"],"default_effort":"high"}"#)
    /// Its highest is Extra high; it has no Max.
    static let noMax = model("test/nomax", reasoning: #"{"mandatory":false,"default_enabled":true,"supported_efforts":["xhigh","medium","low","none"],"default_effort":"xhigh"}"#)
    /// Thinks or doesn't, with a budget.
    static let budget = model("test/budget", reasoning: #"{"mandatory":false,"default_enabled":true,"supports_max_tokens":true}"#)
    static let onlyOn = model("test/onlyon", reasoning: #"{"mandatory":true}"#)
    static let plain = model("test/plain", reasoning: nil, tools: false)
    static let all = [always, threeLevels, noMax, budget, onlyOn]
}

@MainActor
final class ThinkingTests: XCTestCase {
    private func sent(_ e: ReasoningEffort, _ m: ORModel) -> String? {
        RequestBuilder.reasoningPayload(ReasoningSettings(mode: .effort, effort: e), model: m)?["effort"]?.stringValue
    }

    func testMaxAndExtraHighAreTwoLevels() {
        XCTAssertEqual(sent(.max, Catalogue.always), "max")
        XCTAssertEqual(sent(.xhigh, Catalogue.always), "xhigh")
        XCTAssertNotEqual(ReasoningEffort.max.rawValue, ReasoningEffort.xhigh.rawValue)
    }

    func testALevelAModelLacksBecomesTheNearestAtOrAbove() {
        XCTAssertEqual(sent(.xhigh, Catalogue.threeLevels), "max")
        XCTAssertEqual(sent(.medium, Catalogue.threeLevels), "high")
        XCTAssertEqual(sent(.minimal, Catalogue.threeLevels), "low")
        XCTAssertEqual(sent(.max, Catalogue.noMax), "xhigh")
    }

    func testNothingIsSentThatAModelDoesntList() {
        for m in Catalogue.all {
            let listed = Set((m.reasoningEfforts ?? []))
            var settings = ReasoningEffort.allCases.map { ReasoningSettings(mode: .effort, effort: $0) }
            settings += [ReasoningSettings(mode: .off), ReasoningSettings(mode: .budget, maxTokens: 5000)]
            for s in settings {
                let p = RequestBuilder.reasoningPayload(s, model: m)
                if let e = p?["effort"]?.stringValue { XCTAssertTrue(listed.contains(e), "\(m.id) sent \(e)") }
                if m.reasoningMandatory == true { XCTAssertNotEqual(p?["enabled"]?.boolValue, false, "\(m.id) was asked to stop thinking") }
                if p?["max_tokens"] != nil { XCTAssertEqual(m.reasoningTakesBudget, true, "\(m.id) was sent a budget") }
            }
            XCTAssertNil(RequestBuilder.reasoningPayload(ReasoningSettings(auto: true), model: m), "left to itself, nothing is asked")
        }
    }

    /// Builds before 2.0.9 and the web app know no Max: they read it as Extra high, and nothing else changes.
    func testMaxInAFileReadsAsExtraHighElsewhere() throws {
        let written = try JSONEncoder().encode(ReasoningSettings(mode: .effort, effort: .max))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any])
        XCTAssertEqual(object["effort"] as? String, "xhigh")
        XCTAssertEqual(try JSONDecoder().decode(ReasoningSettings.self, from: written).effort, .max)
        for e in ReasoningEffort.allCases {
            let s = ReasoningSettings(mode: .effort, effort: e, maxTokens: 3, exclude: true, auto: false)
            XCTAssertEqual(try JSONDecoder().decode(ReasoningSettings.self, from: JSONEncoder().encode(s)), s)
        }
    }

    func testWebSearchGoesTheNewWayWhereAModelTakesTools() {
        var g = GenerationSettings.defaults
        g.webSearch = WebSearchSettings(enabled: true, maxResults: 7)
        let new = RequestBuilder.body(modelId: Catalogue.always.id, model: Catalogue.always, settings: g, messages: [])
        XCTAssertEqual(new["tools"], [["type": "openrouter:web_search", "parameters": ["max_results": 7, "max_uses": 5]]])
        XCTAssertNil(new["plugins"])
        let old = RequestBuilder.body(modelId: Catalogue.plain.id, model: Catalogue.plain, settings: g, messages: [])
        XCTAssertEqual(old["plugins"], [["id": "web", "max_results": 7]])
        XCTAssertNil(old["tools"])
        g.webSearch = nil
        let none = RequestBuilder.body(modelId: Catalogue.always.id, model: Catalogue.always, settings: g, messages: [])
        XCTAssertNil(none["tools"])
        XCTAssertNil(none["plugins"])
    }
}
