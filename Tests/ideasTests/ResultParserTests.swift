import XCTest
@testable import ideas

final class ResultParserTests: XCTestCase {
    func testStrictJSONParsing() {
        let raw = """
        {
          "idea_title": "AI 분리배출 코치",
          "one_liner": "사용자가 사진을 찍으면 분리배출 방법을 알려준다",
          "problem": "분리배출이 헷갈린다",
          "solution": "이미지 분류 AI",
          "keywords": ["분리배출", "AI", "리사이클"],
          "score": { "creativity": 4, "feasibility": 4, "impact": 5, "fit_to_criteria": 4 }
        }
        """
        let idea = ResultParser.parse(rawOutput: raw, cliName: "claude", roleName: "심사위원 관점", runID: UUID())
        XCTAssertEqual(idea.title, "AI 분리배출 코치")
        XCTAssertEqual(idea.score.impact, 5)
        XCTAssertEqual(idea.keywords.count, 3)
    }

    func testCodeFenceFallback() {
        let raw = """
        Sure, here is the idea:

        ```json
        { "idea_title": "Carbon Map", "one_liner": "Show campus carbon footprint" }
        ```
        """
        let idea = ResultParser.parse(rawOutput: raw, cliName: "codex", roleName: "기술", runID: UUID())
        XCTAssertEqual(idea.title, "Carbon Map")
    }

    func testEnvelopeUnwrap() {
        // Mirrors `claude -p --output-format json` envelope.
        let raw = """
        {"type":"result","subtype":"success","result":"{ \\"idea_title\\": \\"Envelope Idea\\", \\"keywords\\": [\\"a\\"] }"}
        """
        let idea = ResultParser.parse(rawOutput: raw, cliName: "claude", roleName: "기술", runID: UUID())
        XCTAssertEqual(idea.title, "Envelope Idea")
    }

    func testFallbackOnGarbage() {
        let raw = "I cannot comply with this request."
        let idea = ResultParser.parse(rawOutput: raw, cliName: "claude", roleName: "심사위원 관점", runID: UUID())
        XCTAssertFalse(idea.title.isEmpty)
    }
}
