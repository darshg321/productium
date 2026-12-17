import XCTest
@testable import ProductiumCore

final class DeepSeekAITests: XCTestCase {
    /// Every object that lists properties requires all of them (DeepSeek writes only required keys).
    private func assertAllRequired(_ s: JSONValue, _ path: String = "$", file: StaticString = #filePath, line: UInt = #line) {
        guard case .object(let o) = s else { return }
        if let items = o["items"] { assertAllRequired(items, path + "[]", file: file, line: line) }
        if case .array(let any)? = o["anyOf"] { any.forEach { assertAllRequired($0, path, file: file, line: line) } }
        guard case .object(let props)? = o["properties"] else { return }
        let required = DeepSeekAI.requiredKeys(o)
        XCTAssertEqual(required, Set(props.keys), path, file: file, line: line)
        for (k, p) in props { assertAllRequired(p, path + "." + k, file: file, line: line) }
    }

    func testBoxToolSchemaWritesEveryKeyItNeeds() throws {
        let tool = AITool(name: "apply", description: "Apply ops", inputSchema: BoxSchema.result)
        let req = DeepSeekAI.request(AIRequest(model: AIModel.sonnet, system: "s", messages: [AIMessage(role: "user", content: "u")],
                                               tool: tool, maxTokens: 3000, effort: "low"))
        XCTAssertEqual(req.model, DeepSeekAI.model)
        XCTAssertEqual(req.tool_choice?.name, "apply")
        let schema = try XCTUnwrap(req.tools?.first?.input_schema)
        assertAllRequired(schema)
        guard case .object(let root) = schema, case .object(let props)? = root["properties"], case .object(let ops)? = props["ops"],
              case .object(let item)? = ops["items"], case .object(let op)? = item["properties"],
              case .object(let fields)? = op["fields"] else { return XCTFail("no ops.fields") }
        XCTAssertEqual(op["ref"], ["type": ["string", "null"]])
        guard case .object(let given) = BoxSchema.op, case .object(let givenProps)? = given["properties"] else { return XCTFail() }
        XCTAssertEqual(op["noun"], givenProps["noun"], "required keys keep their schema")
        XCTAssertNil(fields["properties"], "all-optional objects become free objects")
        let said = try XCTUnwrap(fields["description"]?.stringValue)
        XCTAssertTrue(said.contains("title: string"))
        XCTAssertTrue(said.contains("kind: assignment|quiz"))
        XCTAssertTrue(said.contains("subtasks: [{minutes?: integer, title: string}]"))
        XCTAssertEqual(req.thinking, ["type": "enabled", "budget_tokens": .number(Double(DeepSeekAI.thinkingTokens))])
        XCTAssertEqual(req.max_tokens, 3000 + DeepSeekAI.thinkingTokens)
        let box = DeepSeekAI.request(AIRequest(system: BoxPrompt.system(), messages: [AIMessage(role: "user", content: "u")], tool: tool, maxTokens: 3000))
        XCTAssertEqual(box.system, BoxPrompt.system() + "\n\n" + DeepSeekAI.boxNotes, "only the box's prompt gets the notes")
        XCTAssertEqual(req.system, "s")
    }

    func testThinkingIsNotReadOrReplayed() throws {
        let raw = #"""
        {"model":"deepseek/deepseek-v4.1-flash","stop_reason":"tool_use","content":[
         {"type":"thinking","thinking":"They mean this morning.","signature":""},
         {"type":"tool_use","id":"c1","name":"apply","input":{"ops":[],"reply":"Logged."}}],
         "usage":{"input_tokens":4000,"cache_read_input_tokens":6000,"output_tokens":500}}
        """#
        let res = try JSONDecoder().decode(AIResponse.self, from: Data(raw.utf8))
        XCTAssertEqual(res.content.map(\.type), ["tool_use"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(res.rawContent), as: UTF8.self).contains("thinking"))
        let cost = try XCTUnwrap(DeepSeekAI.dollars(model: try XCTUnwrap(res.model), tokens: res.tokens))
        XCTAssertEqual(cost, (4000 * 0.15 + 6000 * 0.003 + 500 * 0.60) / 1_000_000, accuracy: 1e-12)
        XCTAssertNil(DeepSeekAI.dollars(model: "claude-sonnet-5-5", tokens: res.tokens))
        let record = UsageRecord(at: Fx.mon(12), feature: .box, model: res.model!, tokens: res.tokens)
        var ledger = UsageLedger()
        ledger.records = [record, UsageRecord(at: Fx.mon(12), feature: .box, model: "claude-sonnet-5-5", tokens: res.tokens)]
        XCTAssertEqual(ledger.dollars(on: Fx.mon(12), calendar: Fx.cal), cost, accuracy: 1e-12, "Claude fallbacks cost nothing here")
    }

    func testStructuredSchemaIsRewrittenToo() throws {
        let req = DeepSeekAI.request(AIRequest(system: "s", messages: [AIMessage(role: "user", content: "u")],
                                               schema: Schemas.decomposition, maxTokens: 700, effort: "medium"))
        XCTAssertEqual(req.output_config?.effort, "medium")
        assertAllRequired(try XCTUnwrap(req.output_config?.format?.schema))
    }

    func testNullsReadAsMissingKeys() throws {
        let raw = #"""
        {"model":"deepseek/deepseek-v4.1-flash","stop_reason":"tool_use","content":[{"type":"text","text":"\n\n"},
         {"type":"tool_use","id":"c1","name":"apply","input":{"ops":[
           {"noun":"task","verb":"change","ref":"t1","fields":{"due":"2026-11-19","title":null}},
           {"noun":"entry","verb":"start","ref":null,"fields":{"title":"Shower"}}],
          "reply":"Done.","gap":null,"queries":null,"facts":null,"revise_previous":null}}],
         "usage":{"input_tokens":10,"output_tokens":20}}
        """#
        let res = try JSONDecoder().decode(AIResponse.self, from: Data(raw.utf8))
        let r = try XCTUnwrap(BoxResult.read(res, timeZone: Fx.cal.timeZone))
        XCTAssertEqual(r.ops.count, 2)
        XCTAssertTrue(r.unreadable.isEmpty)
        XCTAssertEqual(r.ops[0].ref, "t1")
        XCTAssertNil(r.ops[0].fields.title)
        XCTAssertNil(r.ops[1].ref)
        XCTAssertEqual(r.ops[1].fields.title, "Shower")
        XCTAssertNil(r.gap)
        XCTAssertFalse(r.revisePrevious)
        XCTAssertEqual(r.reply, "Done.")
    }
}
