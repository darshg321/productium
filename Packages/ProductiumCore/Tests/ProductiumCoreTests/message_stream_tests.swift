import XCTest
@testable import ProductiumCore

final class MessageStreamTests: XCTestCase {
    func testAToolCallIsPutBackTogetherAndItsReplyShowsAsItArrives() throws {
        var s = MessageStream()
        var seen: [String] = []
        let lines = [
            "event: message_start",
            #"data: {"type":"message_start","message":{"id":"m1","model":"sonnet","role":"assistant","content":[],"usage":{"input_tokens":120,"cache_read_input_tokens":4000}}}"#,
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"tu1","name":"apply","input":{}}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"reply\": \"Logged AS"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"IC 8:57\\u20139:30, \\\"lab\\\".\", \"ops\": [{\"noun\": \"entry\", \"verb\": \"add\", \"fields\": {\"title\": \"reply\"}}"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"]}"}}"#,
            #"data: {"type":"content_block_stop","index":0}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":42}}"#,
            #"data: {"type":"message_stop"}"#,
        ]
        for l in lines { if s.feed(l) { seen.append(s.reply) } }
        XCTAssertEqual(seen, ["Logged AS", "Logged ASIC 8:57–9:30, \"lab\"."], "first words while the ops are still being written")
        XCTAssertTrue(s.finished)
        let res = try JSONDecoder().decode(AIResponse.self, from: try XCTUnwrap(s.response))
        XCTAssertEqual(res.stop_reason, "tool_use")
        XCTAssertEqual(res.usage?.output_tokens, 42)
        XCTAssertEqual(res.usage?.cache_read_input_tokens, 4000)
        let result = try XCTUnwrap(BoxResult.read(res, timeZone: Fx.cal.timeZone))
        XCTAssertEqual(result.reply, "Logged ASIC 8:57–9:30, \"lab\".")
        XCTAssertEqual(result.ops.count, 1)
    }

    func testBlankTextAndThinkingBeforeTheToolCall() {
        var s = MessageStream()
        let lines = [
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"They mean the task."}}"#,
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\n\n"}}"#,
            #"data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"c1","name":"apply","input":{}}}"#,
            #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"reply\":\"Done: Day"}}"#,
        ]
        for l in lines { s.feed(l) }
        XCTAssertEqual(s.reply, "Done: Day")
    }

    func testPlainTextAndErrors() {
        var s = MessageStream()
        s.feed(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
        XCTAssertTrue(s.feed(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#))
        XCTAssertEqual(s.reply, "Hi")
        XCTAssertNil(s.response, "not until the stream ends")
        s.feed(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)
        XCTAssertEqual(s.error, "Overloaded")
        XCTAssertNil(MessageStream.partialString(named: "reply", in: #"{"ops": [{"fields": {"reply": "no"#), "only the top-level field")
        XCTAssertEqual(MessageStream.partialString(named: "reply", in: #"{"ops": [], "reply": "half a sen"#), "half a sen")
    }

    func testOnlyHardMessagesAndFailedTurnsGoToOpus() {
        XCTAssertEqual(BoxRouting.route(text: "walked the dog from 4 to 4:30", images: 0).model, AIModel.sonnet)
        XCTAssertEqual(BoxRouting.route(text: "", images: 1), AIRoute(model: AIModel.opus, effort: "medium"), "a screenshot")
        XCTAssertEqual(BoxRouting.route(text: String(repeating: "Period 1 Math 8:30\n", count: 8), images: 0).model, AIModel.opus, "a timetable")
        let sonnet = AIFeature.box.route
        var failed = BoxReceipt()
        failed.problems = ["Couldn't find task t12ab34"]
        XCTAssertTrue(BoxRouting.shouldEscalate(route: sonnet, asked: 1, receipt: failed))
        XCTAssertFalse(BoxRouting.shouldEscalate(route: BoxRouting.route(text: "x", images: 0, retry: true), asked: 1, receipt: failed), "once")
        var partly = failed
        partly.lines = ["Logged Dinner"]
        XCTAssertFalse(BoxRouting.shouldEscalate(route: sonnet, asked: 2, receipt: partly), "something worked: the reply says what didn't")
        XCTAssertFalse(BoxRouting.shouldEscalate(route: sonnet, asked: 0, receipt: BoxReceipt()), "a question, not a failure")
    }

    func testAColdConversationIsArchivedNotReplayed() {
        var convo = Conversation(startedAt: Fx.mon(8))
        convo.add(ConversationTurn(at: Fx.mon(8), text: "hi", userContent: .string("hi"), assistantContent: .array([]), reply: "Hello"))
        var archive = ConversationArchive()
        XCTAssertFalse(convo.startFreshIfCold(archive: &archive, now: Fx.mon(8, 10)), "still warm")
        XCTAssertTrue(convo.startFreshIfCold(archive: &archive, now: Fx.mon(9)))
        XCTAssertTrue(convo.turns.isEmpty)
        XCTAssertEqual(archive.conversations.first?.turns.first?.text, "hi", "Past Prompts keeps it")
    }
}
