import XCTest
@testable import ProductiumCore

final class ConversationTests: XCTestCase {
    let tool = ConversationPolicy.tool(schema: BoxSchema.result)

    func encoded(_ m: [AIMessage]) throws -> [Data] {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        return try m.map { try enc.encode($0) }
    }

    func reply(_ n: Int) throws -> AIResponse {
        let json = """
        {"id":"msg_\(n)","type":"message","role":"assistant","model":"claude-sonnet-5-5","stop_reason":"tool_use",
         "content":[{"type":"tool_use","id":"toolu_\(n)","name":"apply","input":{"actions":[],"reply":"ok \(n)"}}],
         "usage":{"input_tokens":40,"output_tokens":90,"cache_creation_input_tokens":\(n == 1 ? 3000 : 120),
                  "cache_read_input_tokens":\(n == 1 ? 0 : 3000 + n * 150)}}
        """
        return try JSONDecoder().decode(AIResponse.self, from: Data(json.utf8))
    }


    func testLaterTurnsStartWithTheToolResultAndCarryOnlyADelta() throws {
        var c = Conversation(startedAt: Date())
        let ctx1 = "Now: Mon 08:00\nOpen tasks:\n- id t1 \"Essay\" 0/120m\n- id t2 \"Lab\" 0/60m"
        let first = ConversationPolicy.userContent(for: c, text: "hi", images: [], fullContext: ctx1)
        guard case .array(let b1) = first, case .object(let ctxBlock) = b1[0] else { return XCTFail() }
        XCTAssertNotNil(ctxBlock["cache_control"], "the first turn asks for the 1-hour cache")
        XCTAssertEqual(b1.count, 2)
        c.add(ConversationTurn(at: Date(), text: "hi", userContent: first,
                               assistantContent: try reply(1).rawContent, applied: AppliedReport(changes: ["Done: Lab"]), context: ctx1))
        let ctx2 = "Now: Mon 08:05\nOpen tasks:\n- id t1 \"Essay\" 0/120m"
        let second = ConversationPolicy.userContent(for: c, text: "and the essay?", images: [], fullContext: ctx2)
        guard case .array(let b2) = second, case .object(let result) = b2[0], case .object(let delta) = b2[1],
              case .object(let words) = b2[2] else { return XCTFail() }
        XCTAssertEqual(result["type"], .string("tool_result"))
        XCTAssertEqual(result["tool_use_id"], .string("toolu_1"))
        XCTAssertTrue(AIMessage.text(of: .object(result)).contains("Applied: Done: Lab"))
        let d = AIMessage.text(of: .object(delta))
        XCTAssertTrue(d.contains("- - id t2 \"Lab\""), d)
        XCTAssertTrue(d.contains("+ Now: Mon 08:05"), d)
        XCTAssertFalse(d.contains("Essay"), "unchanged lines aren't repeated")
        XCTAssertEqual(words["text"], .string("Student:\nand the essay?"))
    }

    func testDeltaFallsBackToTheFullContextWhenItWouldBeBigger() {
        let old = (1...5).map { "line \($0)" }.joined(separator: "\n")
        let new = (6...10).map { "other \($0)" }.joined(separator: "\n")
        XCTAssertTrue(ConversationPolicy.delta(from: old, to: new).hasPrefix("Context (the app right now"))
        XCTAssertEqual(ConversationPolicy.delta(from: old, to: old), "Context: unchanged since your last message.")
    }

    func testFailedTurnsStayInTheThreadButNotInHistory() throws {
        var c = Conversation(startedAt: Date())
        let content = ConversationPolicy.userContent(for: c, text: "x", images: [], fullContext: "ctx")
        c.add(ConversationTurn(at: Date(), text: "x", userContent: content, failed: true))
        XCTAssertEqual(c.turns.count, 1)
        XCTAssertTrue(c.messages.isEmpty)
        XCTAssertFalse(c.cacheExpired(now: Date()))
    }

    func testCacheExpiresAfterTheTTLAndArchiveKeepsEverything() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var c = Conversation(startedAt: t0)
        let content = ConversationPolicy.userContent(for: c, text: "Waterloo drafts\nmore", images: [], fullContext: "ctx")
        c.add(ConversationTurn(at: t0, text: "Waterloo drafts\nmore", userContent: content,
                               assistantContent: try reply(1).rawContent, reply: "Noted"))
        XCTAssertFalse(c.cacheExpired(now: t0.addingTimeInterval(ConversationPolicy.cacheTTL - 1)))
        XCTAssertTrue(c.cacheExpired(now: t0.addingTimeInterval(ConversationPolicy.cacheTTL)))
        var a = ConversationArchive()
        a.archive(c, now: t0)
        XCTAssertEqual(a.conversations.first?.title, "Waterloo drafts")
        XCTAssertEqual(a.search("noted").count, 1)
        XCTAssertEqual(a.search("nothing").count, 0)
        XCTAssertEqual(a.remove(c.id)?.turns.count, 1)
        XCTAssertTrue(a.conversations.isEmpty)
    }

    func testClearButtonShowsTheSizeAndExplainsExpiry() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var c = Conversation(startedAt: t0)
        XCTAssertEqual(c.clearTitle, "Clear")
        let content = ConversationPolicy.userContent(for: c, text: "hi", images: [], fullContext: "ctx")
        c.add(ConversationTurn(at: t0, text: "hi", userContent: content, assistantContent: try reply(1).rawContent, reply: "ok",
                               tokens: TokenCount(input: 200, output: 300, cacheRead: 12_000, cacheWrite: 2_000)))
        XCTAssertEqual(c.clearTitle, "Clear · 14k tokens")
        XCTAssertEqual(c.tokenStats.size, 14_200)
        XCTAssertEqual(c.outputLine, "300 tokens out so far")
        XCTAssertNil(c.cacheNote(now: t0.addingTimeInterval(60)))
        let note = c.cacheNote(now: t0.addingTimeInterval(ConversationPolicy.cacheTTL + 1))
        XCTAssertEqual(note, "Cache expired. Your next message re-reads all 14k tokens. Clear to start fresh, or keep going to keep the context.")
    }

    func testRawMessagesRoundTrip() throws {
        let raw: JSONValue = .array([.object(["type": .string("text"), "text": .string("hello")])])
        let m = AIMessage(role: "user", raw: raw)
        let back = try JSONDecoder().decode(AIMessage.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back.raw, raw)
        XCTAssertEqual(back.content, "hello")
    }

    func testOldScreenshotsAreDroppedOnlyAfterTheCacheExpiresAndStayDropped() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000), ttl = ConversationPolicy.cacheTTL
        let shot = AIImage(mediaType: "image/png", base64: "SHOT")
        var c = Conversation(startedAt: t0)
        func turn(_ at: Date, _ n: Int, images: [AIImage] = []) throws {
            let (_, content) = BoxTurn.request(c, context: "ctx \(n)", text: "m\(n)", images: images, now: at)
            c.add(ConversationTurn(at: at, text: "m\(n)", images: images, userContent: content, assistantContent: try reply(n).rawContent))
        }
        try turn(t0, 1, images: [shot])
        let live = BoxTurn.request(c, context: "ctx 2", text: "m2", now: t0.addingTimeInterval(60)).0
        XCTAssertEqual(try encoded(Array(live.messages.prefix(2))), try encoded(c.messages), "a live session gets its history unchanged")
        XCTAssertEqual(live.messages[0].images.count, 1)
        try turn(t0.addingTimeInterval(60), 2, images: [shot])
        guard case .array(let b2) = c.turns[1].userContent, case .object(let result) = b2[0],
              case .array(let inResult)? = result["content"] else { return XCTFail() }
        XCTAssertEqual(inResult.count, 2, "a live session reads the screenshot from the tool result")

        let late = t0.addingTimeInterval(60 + ttl)
        let (expired, content3) = BoxTurn.request(c, context: "ctx 3", text: "m3", images: [shot], now: late)
        XCTAssertEqual(expired.messages.dropLast().flatMap(\.images).count, 0, "nothing cached reads old screenshots")
        XCTAssertTrue(expired.messages[0].content.contains("[image]"))
        XCTAssertEqual(expired.messages.last?.images.count, 1, "the new one is still sent")
        guard case .array(let b3) = content3, case .object(let r3) = b3[0], case .array(let inResult3)? = r3["content"] else { return XCTFail() }
        XCTAssertEqual(inResult3.count, 1, "no session to read the tool result's copy")
        c.add(ConversationTurn(at: late, text: "m3", images: [shot], userContent: content3, assistantContent: try reply(3).rawContent))

        let next = BoxTurn.request(c, context: "ctx 4", text: "m4", now: late.addingTimeInterval(60)).0
        XCTAssertEqual(try encoded(Array(next.messages.dropLast())), try encoded(expired.messages + [AIMessage(role: "assistant", raw: try reply(3).rawContent!)]),
                       "after the gap, the new session's history is what was sent then")
        XCTAssertEqual(next.messages[4].images.count, 1, "the turn sent after the gap keeps its screenshot")
    }
}
