import XCTest
@testable import ProductiumCore

/// v1.2 A9: a reply is saved before it's sent, retried with back-off, and removed only once applied.
final class OutboxTests: XCTestCase {
    let t0 = Fx.mon(15, 40)

    func testSavedBeforeSendRetriedAndRemovedOnceApplied() throws {
        var box = Outbox()
        let id = try XCTUnwrap(box.add("gym with sam", source: .notification, context: "What are you up to? (15:40)", at: t0))
        XCTAssertEqual(box.due(now: t0).map(\.id), [id], "due at once")
        // Survives a relaunch: it's in the state that's saved before any network call.
        let data = try JSONEncoder().encode(box)
        box = try JSONDecoder().decode(Outbox.self, from: data)
        box.failed(id, error: "offline", at: t0)
        XCTAssertTrue(box.due(now: t0.addingTimeInterval(30)).isEmpty, "waits a minute")
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(61)).count, 1)
        box.failed(id, error: "offline", at: t0.addingTimeInterval(61))
        XCTAssertTrue(box.due(now: t0.addingTimeInterval(61 + 100)).isEmpty, "then two")
        XCTAssertEqual(box.due(now: t0.addingTimeInterval(61 + 121)).first?.attempts, 2)
        box.sent(id)
        XCTAssertTrue(box.items.isEmpty)
    }

    func testDoubleTapIsOneReplyAndEmptyIsNothing() {
        var box = Outbox()
        let a = box.add("done", source: .notification, at: t0)
        let b = box.add(" done ", source: .notification, at: t0.addingTimeInterval(5))
        XCTAssertEqual(a, b)
        XCTAssertNil(box.add("   ", source: .app, at: t0))
        XCTAssertEqual(box.items.count, 1)
    }

    func testSendingAFailedReplyAgainIsTheSameReply() throws {
        var box = Outbox()
        let id = try XCTUnwrap(box.add("math hw 2hrs today", source: .app, at: t0))
        box.failed(id, error: "usage limit", at: t0)
        let later = t0.addingTimeInterval(8 * 60)
        XCTAssertEqual(box.add("math hw 2hrs today", source: .app, at: later), id)
        box.sent(id)
        XCTAssertTrue(box.items.isEmpty, "nothing left to apply twice")
    }

    func testALateAnswerKeepsWhenAndWhatItAnswered() {
        let item = OutboxItem(text: "gym", at: t0, source: .notification, context: "What are you up to? (15:40)")
        XCTAssertEqual(item.boxText(now: t0.addingTimeInterval(60), calendar: Fx.cal), "(Answering: What are you up to? (15:40)) gym")
        XCTAssertEqual(item.boxText(now: t0.addingTimeInterval(3600), calendar: Fx.cal),
                       "(Answering: What are you up to? (15:40)) (Written at Mon 15:40, sent now) gym")
    }

    func testSubscriptionResetAndOldRepliesStayVisible() throws {
        var state = AppState()
        let id = try XCTUnwrap(state.outbox.add("x", source: .app, at: t0))
        let reset = t0.addingTimeInterval(5 * 3600)
        state.outbox.failed(id, error: "Busy", at: t0, retryAt: reset)
        XCTAssertTrue(state.outbox.due(now: reset.addingTimeInterval(-1)).isEmpty)
        XCTAssertEqual(state.outbox.due(now: reset).map(\.id), [id])
        let later = t0.addingTimeInterval(8 * 86400)
        state.prune(now: later)
        XCTAssertTrue(state.outbox.due(now: later).isEmpty)
        XCTAssertEqual(state.outbox.pending(now: later).map(\.id), [id])
    }

    func testAMessageBeingSentIsNotShownAsNotSent() throws {
        var box = Outbox()
        let id = try XCTUnwrap(box.add("bio quiz friday", source: .app, at: t0))
        XCTAssertTrue(box.pending(now: t0.addingTimeInterval(5)).isEmpty)
        XCTAssertEqual(box.untried(now: t0.addingTimeInterval(5)).map(\.id), [id])
        XCTAssertEqual(box.pending(now: t0.addingTimeInterval(Outbox.staleAfter + 60)).map(\.id), [id], "stale")
        box.failed(id, error: "Offline", at: t0)
        XCTAssertEqual(box.pending(now: t0.addingTimeInterval(5)).map(\.id), [id])
        XCTAssertTrue(box.untried(now: t0.addingTimeInterval(120)).isEmpty)
        var deferred = Outbox()
        let d = try XCTUnwrap(deferred.add("x", source: .app, at: t0))
        deferred.deferUntil(t0.addingTimeInterval(3600), error: "Busy", for: d)
        XCTAssertEqual(deferred.pending(now: t0).map(\.id), [d])
    }

    func testAnOldReplyIsntSentByItself() {
        var box = Outbox()
        box.add("delet last annotated bibliography session", source: .app, at: Fx.mon(17, 47))
        XCTAssertEqual(box.due(now: Fx.mon(18)).count, 1)
        XCTAssertTrue(box.due(now: Fx.mon(12, plusDays: 2)).isEmpty)
        XCTAssertEqual(box.pending(now: Fx.mon(12, plusDays: 2)).count, 1)
    }
}
