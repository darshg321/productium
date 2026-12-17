import XCTest
@testable import ProductiumCore

/// v2.1 §8: the Now Live Activity only when useful (work session > paused > class ending > leave > bedtime > Free Now).
final class NowActivityTests: XCTestCase {
    let cal = Fx.cal
    let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(12, plusDays: 3), estimateMinutes: 120)

    func plan(blocks: [PlannedBlock] = [], ask: Int = 40) -> Plan {
        var p = Plan(generatedAt: Fx.mon(8), blocks: blocks, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        p.days = [DayBudget(day: Fx.mon(0), share: ask, cap: 120, queue: [QueueItem(id: UUID(), itemId: essay.id, title: "Essay", minutes: ask)],
                            asks: [essay.id: ask])]
        return p
    }

    func input(_ now: Date, entries: [Entry] = Fx.timetable, plan: Plan = .empty, xpToday: Int = 0) -> NowInput {
        NowInput(now: now, calendar: cal, entries: entries, plan: plan, items: [essay], tree: CategoryTree(), schoolDay: true,
                 xpToday: xpToday)
    }

    func testNothingShowsMostOfTheDay() {
        XCTAssertNil(NowActivity.make(input(Fx.mon(10))), "school is on: nothing to do about it")
        XCTAssertNil(NowActivity.make(input(Fx.mon(16, 10, plusDays: 1))), "untracked time is drafted, not asked about")
        XCTAssertNil(NowActivity.make(input(Fx.mon(23, 30))))
        XCTAssertNil(NowActivity.make(input(Fx.mon(16, 30), entries: Fx.timetable + [Fx.told("Gaming", Fx.mon(16), nil)])),
                     "only a work session shows")
    }

    func testAWorkSessionShowsItsXPAndCountsDownItsShareOfTheQueue() throws {
        var item = essay
        item.firstStep = "outline"
        let r = Entry(title: "Essay", start: Fx.mon(16), end: nil, category: CategoryTree.studying, taskId: essay.id, source: .you)
        var x = input(Fx.mon(16, 10), entries: [r], plan: plan(), xpToday: 25)
        x.items = [item]
        let s = try XCTUnwrap(NowActivity.make(x))
        XCTAssertEqual(s.card.kind, .running)
        XCTAssertEqual(s.card.xpBefore, 15, "today's 25 XP less this session's 10")
        XCTAssertEqual(s.card.xpGoal, DailyGoal.standard)
        XCTAssertEqual(s.card.ends, Fx.mon(16, 40), "today's ask of 40 minutes")
        XCTAssertEqual(s.card.buttons.map(\.label), ["Pause", "Done", "Stop"])
        XCTAssertEqual(s.card.detail, "First: outline · due Thu Nov 19")
        XCTAssertEqual(s.card.subtitle, "10 of 40 min today")

        let study = NowActivity.make(input(Fx.mon(16, 30), entries: [Fx.told("Homework", Fx.mon(16), nil, CategoryTree.studying)]))
        XCTAssertEqual(study?.card.buttons.map(\.action), ["pause", "stop"])
    }

    func testAClassEndingIntoFreeTimeOffersTheTopItemThenFreeNow() throws {
        let sleep = PlannedBlock(kind: .sleep, start: Fx.mon(22, 30), end: Fx.mon(7, plusDays: 1), title: "Sleep")
        let s = try XCTUnwrap(NowActivity.make(input(Fx.mon(14, 52), plan: plan(blocks: [sleep]))))
        XCTAssertEqual(s.card.kind, .classEnding)
        XCTAssertEqual(s.card.title, "School ends in 8 min")
        XCTAssertEqual(s.card.subtitle, "Free 7 hr 30 min · top item: Essay")
        XCTAssertEqual(s.card.buttons.map(\.action), ["task:\(essay.id.uuidString)"])
        XCTAssertEqual(s.until, Fx.mon(15))
        XCTAssertEqual(s.then?.kind, .freeNow)
        XCTAssertNil(NowActivity.make(input(Fx.mon(14, 40), plan: plan(blocks: [sleep]))), "not yet")
        XCTAssertNil(NowActivity.make(input(Fx.mon(14, 52))), "no work left")
    }

    func testLeavingAndBedtimeCountDown() throws {
        var p = plan(blocks: [PlannedBlock(kind: .sleep, start: Fx.mon(22, 45), end: Fx.mon(7, plusDays: 1), title: "Sleep")], ask: 0)
        p.wakePlans = [WakePlan(day: Fx.mon(0), wake: Fx.mon(7), leaveBy: Fx.mon(8), firstCommitment: nil, reason: "")]
        XCTAssertEqual(NowActivity.make(input(Fx.mon(7, 45), plan: p))?.card.title, "Leave at 8:00")
        XCTAssertNil(NowActivity.make(input(Fx.mon(7, 30), plan: p)), "more than 20 minutes ahead")
        let bed = try XCTUnwrap(NowActivity.make(input(Fx.mon(22, 20), plan: p)))
        XCTAssertEqual(bed.card.kind, .bedtime)
        XCTAssertEqual(bed.card.title, "In bed by 22:45")
        XCTAssertEqual(bed.card.ends, Fx.mon(22, 45))
        var off = input(Fx.mon(22, 20), plan: p)
        off.prompts[.bedtime] = .off
        XCTAssertNil(NowActivity.make(off))
    }

    func testFreeNowForFifteenMinutesAfterTheWindowOpens() {
        let work = PlannedBlock(kind: .work, start: Fx.mon(19), end: Fx.mon(19, 40), title: "Essay", itemId: essay.id)
        let p = plan(blocks: [work])
        XCTAssertEqual(NowActivity.make(input(Fx.mon(19, 5), plan: p))?.card.title, "Free now: Essay")
        XCTAssertNil(NowActivity.make(input(Fx.mon(19, 20), plan: p)))
        XCTAssertNil(NowActivity.make(input(Fx.mon(18, 50), plan: p)))
    }
}

final class QuietHoursTests: XCTestCase {
    func testOneQuietRuleAndOnlyPromptsKeepStudyBlocksQuiet() {
        var plan = Plan(generatedAt: Fx.mon(8), blocks: [PlannedBlock(kind: .work, start: Fx.mon(19), end: Fx.mon(20), title: "Math")],
                        warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        XCTAssertTrue(TrackPrompts.isQuiet(Fx.mon(19, 30), plan: plan, calendar: Fx.cal, studyBlocks: true))
        XCTAssertFalse(TrackPrompts.isQuiet(Fx.mon(19, 30), plan: plan, calendar: Fx.cal, studyBlocks: false))
        XCTAssertTrue(TrackPrompts.isQuiet(Fx.mon(TrackPrompts.quietFrom), plan: plan, calendar: Fx.cal, studyBlocks: false))
        XCTAssertTrue(TrackPrompts.isQuiet(Fx.mon(TrackPrompts.quietUntil - 1), plan: plan, calendar: Fx.cal, studyBlocks: false))
        XCTAssertFalse(TrackPrompts.isQuiet(Fx.mon(TrackPrompts.quietUntil), plan: plan, calendar: Fx.cal, studyBlocks: false))
        plan.wakePlans = [WakePlan(day: Fx.mon(0), wake: Fx.mon(7), leaveBy: nil, firstCommitment: nil, reason: "")]
        XCTAssertTrue(TrackPrompts.isQuiet(Fx.mon(6, 30), plan: plan, calendar: Fx.cal, studyBlocks: false), "before the planned wake")
    }
}
