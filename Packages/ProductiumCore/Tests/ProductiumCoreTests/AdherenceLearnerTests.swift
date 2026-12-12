import XCTest
@testable import ProductiumCore

// Follow-through and good hours come from the log once a day is over, each day read once.
final class AdherenceLearnerTests: XCTestCase {
    let cal = Fx.cal
    let essay = UUID(), math = UUID(), reading = UUID()

    func worked(_ task: UUID?, _ h: Int, _ m: Int, _ h2: Int, _ m2: Int, category: CategoryID = CategoryTree.studying) -> Entry {
        Entry(title: "w", start: Fx.mon(h, m), end: Fx.mon(h2, m2), category: category, taskId: task, source: .you, createdAt: Fx.mon(h2, m2))
    }

    var blocks: [PlannedBlock] {
        [PlannedBlock(kind: .work, start: Fx.mon(16), end: Fx.mon(17), title: "Essay", itemId: essay),
         PlannedBlock(kind: .work, start: Fx.mon(19), end: Fx.mon(20), title: "Math", itemId: math),
         PlannedBlock(kind: .work, start: Fx.mon(20, 30), end: Fx.mon(21), title: "Reading", itemId: reading)]
    }

    var entries: [Entry] {
        [worked(essay, 16, 10, 17, 0),          // on time
         worked(math, 23, 0, 23, 50),           // done, but after every window
         worked(nil, 7, 0, 7, 40)]              // studying with no task, nothing planned then
    }

    func testJudgedFromTheLog() {
        let d = AdherenceLearner.judge(day: Fx.mon(0), blocks: blocks, entries: entries, items: [], tree: CategoryTree(),
                                       now: Fx.mon(9, 0, plusDays: 1), calendar: cal)
        func status(_ id: UUID) -> OutcomeStatus? { d.sessions.first { $0.itemId == id }?.status }
        XCTAssertEqual([status(essay), status(math), status(reading)], [.done, .done, .skipped], "done at any hour, in any order, is done")
        XCTAssertTrue(d.sessions.allSatisfy { $0.onTimeScore == nil }, "no hour is marked down for a forecast")
        XCTAssertEqual(d.offPlan[7], 40)
        XCTAssertEqual(d.offPlan[23], 50)
        XCTAssertNil(d.offPlan[22])
        XCTAssertEqual(d.offPlan[16], 50, "the hours work happened in")
        XCTAssertEqual(d.asked, 150)
        XCTAssertEqual(d.did, 140)
    }

    func testTheDayIsJudgedByMinutesNotSessions() {
        let asked = [essay: 60]
        let late = [worked(math, 21, 0, 22, 0)]
        let d = AdherenceLearner.judge(day: Fx.mon(0), blocks: Array(blocks.prefix(1)), asked: asked, entries: late, items: [],
                                       tree: CategoryTree(), now: Fx.mon(9, 0, plusDays: 1), calendar: cal)
        XCTAssertEqual(d.score, 1, "an hour was asked and an hour was done, on another task and at another time")
        var learned = LearnedModel()
        for _ in 0..<20 { learned.recordDay(score: 1) }
        XCTAssertGreaterThanOrEqual(learned.loadFactor, 1)
    }

    func testEachDayIsLearnedOnceAndGoodHoursFollowTheWork() {
        var learned = LearnedModel()
        let now = Fx.mon(9, 0, plusDays: 1)
        let history = [DayKeys.key(Fx.mon(0), cal): blocks]
        let first = AdherenceLearner.learn(&learned, history: history, entries: entries, items: [], tree: CategoryTree(), now: now, calendar: cal)
        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(learned.adherenceSamples, 1, "one finished day is one sample")
        XCTAssertEqual(learned.learnedThrough, DayKeys.key(Fx.mon(0), cal))
        let again = AdherenceLearner.learn(&learned, history: history, entries: entries, items: [], tree: CategoryTree(), now: now, calendar: cal)
        XCTAssertTrue(again.isEmpty)
        XCTAssertEqual(learned.adherenceSamples, 1)
        XCTAssertGreaterThan(learned.hourReliability(16), learned.hourReliability(19), "work happened at 16:00, none at 19:00")
        XCTAssertEqual(learned.hourReliability(19), LearnedModel().hourReliability(19), "and 19:00 isn't marked down for it")
        XCTAssertGreaterThan(learned.hourReliability(7), LearnedModel().hourReliability(7), "unplanned work teaches the hour too")
    }

    func testTypedAheadWithoutAYesIsNotWork() {
        let ahead = Entry(title: "w", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, taskId: essay,
                          source: .you, createdAt: Fx.mon(8))
        let d = AdherenceLearner.judge(day: Fx.mon(0), blocks: Array(blocks.prefix(1)), entries: [ahead], items: [], tree: CategoryTree(),
                                       now: Fx.mon(9, 0, plusDays: 1), calendar: cal)
        XCTAssertEqual(d.sessions.first?.status, .skipped)
    }
}
