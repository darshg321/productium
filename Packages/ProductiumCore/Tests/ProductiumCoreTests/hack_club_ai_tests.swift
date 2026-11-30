import XCTest
@testable import ProductiumCore

final class HackClubAITests: XCTestCase {
    func testToolRequestWithHistoryAndImageBecomesAChatBody() throws {
        let tool = AITool(name: "apply", description: "Apply ops", inputSchema: ["type": "object"])
        let history = [
            AIMessage(role: "user", content: "bio quiz friday"),
            AIMessage(role: "assistant", raw: .array([["type": "tool_use", "id": "t1", "name": "apply", "input": ["ops": .array([])]]])),
            AIMessage(role: "user", raw: .array([["type": "tool_result", "tool_use_id": "t1", "content": "done"],
                                                 ["type": "text", "text": "and this"]])),
            AIMessage(role: "user", content: "photo", images: [AIImage(mediaType: "image/png", base64: "AAA")]),
        ]
        let req = AIRequest(model: AIModel.sonnet, system: "sys", messages: history, tool: tool, maxTokens: 900, effort: "low")
        guard case .object(let b) = HackClubAI.body(req), case .array(let ms)? = b["messages"] else { return XCTFail() }
        XCTAssertEqual(b["model"], "anthropic/claude-sonnet-5.5")
        XCTAssertEqual(b["reasoning"], ["effort": "low"])
        XCTAssertEqual(b["tool_choice"], "auto")
        let roles = ms.compactMap { m -> String? in if case .object(let o) = m { return o["role"]?.stringValue }; return nil }
        XCTAssertEqual(roles, ["system", "user", "assistant", "tool", "user", "user"])
        guard case .object(let call) = ms[2], case .array(let calls)? = call["tool_calls"], case .object(let c) = calls[0],
              case .object(let f)? = c["function"] else { return XCTFail() }
        XCTAssertEqual(c["id"], "t1")
        XCTAssertEqual(f["arguments"], #"{"ops":[]}"#)
        guard case .object(let img) = ms[5], case .array(let parts)? = img["content"], case .object(let p0) = parts[0] else { return XCTFail() }
        XCTAssertEqual(p0["image_url"], ["url": "data:image/png;base64,AAA"])
    }

    func testSchemaRequestUsesResponseFormat() {
        let req = AIRequest(system: "s", messages: [AIMessage(role: "user", content: "u")], schema: Schemas.decomposition, maxTokens: 700)
        guard case .object(let b) = HackClubAI.body(req), case .object(let rf)? = b["response_format"] else { return XCTFail() }
        XCTAssertEqual(rf["type"], "json_schema")
        XCTAssertNil(b["tools"])
    }

    func testReplyBecomesAnAnthropicMessageWithToolUseAndUsage() throws {
        let raw = #"{"id":"x","model":"anthropic/claude-sonnet-5.5","choices":[{"finish_reason":"tool_calls","message":{"role":"assistant","content":null,"tool_calls":[{"id":"c9","type":"function","function":{"name":"apply","arguments":"{\"ops\":[1]}"}}]}}],"usage":{"prompt_tokens":1200,"completion_tokens":80,"prompt_tokens_details":{"cached_tokens":1000}}}"#
        let r = try XCTUnwrap(HackClubAI.reply(Data(raw.utf8), requestedModel: "sonnet"))
        XCTAssertEqual(r.stop_reason, "tool_use")
        XCTAssertEqual(r.structured, ["ops": [1]])
        XCTAssertEqual(r.tokens, TokenCount(input: 200, output: 80, cacheRead: 1000))
        XCTAssertEqual(r.model, "anthropic/claude-sonnet-5.5")
        guard case .array(let blocks)? = r.rawContent, case .object(let b) = blocks[0] else { return XCTFail() }
        XCTAssertEqual(b["id"], "c9", "the conversation finds the tool id for the next tool_result")
        let cost = try XCTUnwrap(HackClubAI.dollars(model: r.model!, tokens: r.tokens))
        XCTAssertEqual(cost, 0.0013, accuracy: 1e-12)
        XCTAssertNil(HackClubAI.dollars(model: "claude-sonnet-5-5", tokens: r.tokens), "claude-server calls cost nothing here")
    }

    func testLedgerCountsDollarsPerDay() {
        var l = UsageLedger()
        l.record(UsageRecord(at: Fx.mon(9), feature: .box, model: "anthropic/claude-sonnet-5.5", tokens: TokenCount(input: 100_000, output: 50_000)))
        l.record(UsageRecord(at: Fx.mon(10), feature: .review, model: "sonnet", tokens: TokenCount(output: 9_000)))
        XCTAssertEqual(l.dollars(on: Fx.mon(12), calendar: Fx.cal), 0.7, accuracy: 1e-9)
        XCTAssertEqual(l.dollarsByFeature(on: Fx.mon(12), calendar: Fx.cal).first?.feature, .box)
    }
}
