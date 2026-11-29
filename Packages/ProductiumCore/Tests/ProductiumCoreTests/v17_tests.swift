import XCTest
@testable import ProductiumCore

final class V17Tests: XCTestCase {
    let cal = Fx.cal

    func testGroupActivitySharesOnlyTodayAndRedactsImportedTitlesAndMetadata() throws {
        var state = AppState()
        state.entries = [
            Entry(title: "Yesterday", start: Fx.mon(17, plusDays: -1), end: Fx.mon(18, plusDays: -1),
                  category: CategoryTree.work, source: .you),
            Entry(title: "Private calendar title", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.work,
                  note: "Private note", source: .calendar),
            Entry(title: "Drawing", start: Fx.mon(11), end: nil, category: CategoryTree.work,
                  topics: ["Private topic"], placeId: UUID(), taskId: UUID(), source: .you),
            Entry(title: "Dinner", start: Fx.mon(18), end: Fx.mon(19), category: CategoryTree.meals, source: .plan),
        ]
        let activity = GroupActivity.make(state: state, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(activity.current?.title, "Drawing")
        XCTAssertNil(activity.current?.end)
        XCTAssertEqual(activity.last?.title, state.categories.node(CategoryTree.work)?.name)
        XCTAssertEqual(activity.schedule.map(\.title), [try XCTUnwrap(activity.last?.title), "Dinner"])
        XCTAssertEqual(activity.planned?.map(\.title), [try XCTUnwrap(activity.last?.title), "Dinner"], "the calendar event and the plan")
        let payload = try JSONEncoder().encode(activity)
        let json = try XCTUnwrap(String(data: payload, encoding: .utf8))
        for value in ["Private", "Yesterday", "placeId", "taskId", "topics", "note"] { XCTAssertFalse(json.contains(value)) }
        XCTAssertEqual(try JSONDecoder().decode(GroupActivity.self, from: payload), activity)
    }

    func testLocalRelabelTrimsRunningAndStartsTheNextEntry() throws {
        let active = Entry(title: "Studying", start: Fx.mon(15), end: nil, category: CategoryTree.work, source: .you, createdAt: Fx.mon(15))
        let now = Fx.mon(18)
        let context = QuickContext(now: now, calendar: cal, entries: [active], items: [])
        let parsed = try XCTUnwrap(QuickParse.parse("change the last 75 minutes to chatting and now start makeup", context))
        XCTAssertEqual(parsed.kind, .relabel)
        var state = BoxState(entries: [active])
        let receipt = BoxApplier.apply(parsed.ops, to: &state, now: now, calendar: cal, approved: true)
        XCTAssertTrue(receipt.problems.isEmpty)
        XCTAssertEqual(state.entries.first { $0.id == active.id }?.end, Fx.mon(16, 45))
        XCTAssertEqual(state.entries.first { $0.title == "Chatting" }?.end, now)
        XCTAssertEqual(TimeLog.running(state.entries)?.title, "Makeup")
        let split = QuickParse.parse("3:30 to 4 is chatting and 4 to now is makeup", context)
        XCTAssertEqual(split?.ops.map(\.fields.title), ["Chatting", "Makeup"])
        let afterMidnight = QuickContext(now: Fx.mon(0, 15, plusDays: 1), calendar: cal, entries: [], items: [])
        XCTAssertNil(QuickParse.parse("8:15 to 12:15 is chatting", afterMidnight))
        XCTAssertEqual(QuickParse.parse("productium development since since 5:30", context)?.ops.first?.fields.title,
                       "Productium development")
    }

    func testShorteningRecentLogDoesNotRequireApprovalButOldLogDoes() {
        let dinner = Entry(title: "Dinner", start: Fx.mon(16), end: Fx.mon(19), category: CategoryTree.meals, source: .you, createdAt: Fx.mon(16))
        let shorten = BoxOp(.entry, .change, ref: EntryRef.entry(dinner.id), BoxFields(end: "17:10"))
        var recent = BoxState(entries: [dinner])
        XCTAssertTrue(BoxApplier.apply([shorten], to: &recent, now: Fx.mon(20), calendar: cal).held.isEmpty)
        XCTAssertEqual(recent.entries.first?.end, Fx.mon(17, 10))
        var old = BoxState(entries: [dinner])
        let held = BoxApplier.apply([shorten], to: &old, now: Fx.mon(22), calendar: cal)
        XCTAssertEqual(held.held.count, 1)
        XCTAssertTrue(held.honest("Done", asked: 1).hasPrefix("Waiting for your approval"))
    }

    func testOverrunAndSliverThresholds() throws {
        let prior = Entry(title: "Dinner", start: Fx.mon(18, plusDays: -1), end: Fx.mon(18, 40, plusDays: -1),
                          category: CategoryTree.meals, source: .you, createdAt: Fx.mon(18, plusDays: -1))
        let running = Entry(title: "Dinner", start: Fx.mon(18), end: nil, category: CategoryTree.meals, source: .you)
        let overrun = try XCTUnwrap(EntryOverrun.estimate(running, entries: [prior], tree: CategoryTree()))
        XCTAssertEqual(overrun.usualEnd, Fx.mon(18, 40))
        XCTAssertEqual(overrun.askAt, Fx.mon(19))
        var entries = [running]
        TimeLog.stop(at: Fx.mon(18, 2), entries: &entries, calendar: cal)
        XCTAssertTrue(entries.isEmpty)
        entries = [running]
        TimeLog.stop(at: Fx.mon(18, 3), entries: &entries, calendar: cal)
        XCTAssertEqual(entries.first?.minutes(), 3)
    }

    func testRecapCountsWholeCompletedNightsOnly() throws {
        let days = [Fx.mon(0), Fx.mon(0, plusDays: 1)]
        let now = Fx.mon(2, plusDays: 1)
        let measured = Entry(title: "Sleep", start: Fx.mon(23, plusDays: -1), end: Fx.mon(7), category: CategoryTree.sleep, source: .health)
        let assumed = Entry(title: "Sleep", start: Fx.mon(22), end: Fx.mon(7, plusDays: 1), category: CategoryTree.sleep, source: .plan)
        let ready = Entry(title: "Get ready", start: Fx.mon(6, 40), end: Fx.mon(7, 20), category: CategoryTree.gettingReady, source: .plan)
        let entries = [measured, assumed, ready]
        let scores = days.map { DayScore.make($0, asked: [:], entries: entries, items: [], tree: CategoryTree(), now: now, calendar: cal) }
        let recap = try XCTUnwrap(WeekRecap.make(days: days, scores: scores, before: [], entries: entries, tree: CategoryTree(),
                                                   moods: [], now: now, calendar: cal))
        XCTAssertEqual(recap.sleepPerNight, 480)
        XCTAssertEqual(recap.days[0].night?.start, measured.start)
        XCTAssertNil(recap.days[1].night)
        XCTAssertFalse(Days.on(days[0], entries, now: now, calendar: cal).contains { $0.entry.id == ready.id })
    }

    func testLateMeasuredNightReplacesThePreviousEveningPlan() {
        let wind = Entry(title: "Wind down", start: Fx.mon(21, 30, plusDays: -1), end: Fx.mon(22, plusDays: -1),
                         category: CategoryTree.windDown, source: .plan)
        let planned = Entry(title: "Sleep", start: Fx.mon(22, plusDays: -1), end: Fx.mon(7), category: CategoryTree.sleep, source: .plan)
        let measured = Entry(title: "Sleep", start: Fx.mon(3), end: Fx.mon(11), category: CategoryTree.sleep, source: .sensor)
        let previous = Days.on(wind.start, [wind, planned, measured], now: Fx.mon(12), calendar: cal)
        XCTAssertTrue(previous.isEmpty)
    }

    func testPhoneGapLogsWithoutSleepQuestion() throws {
        let day = Fx.mon(0)
        let now = Fx.mon(9)
        let bed = Fx.mon(23, 30, plusDays: -1), wake = Fx.mon(7, 30)
        let health = SleepEstimator.fill([], days: [day], markers: [], motion: [], phoneUse: [bed, wake], sleepNeedMinutes: 540, calendar: cal)
        var entries: [Entry] = []
        EntryBuilder.sleep(health, entries: &entries, now: now, calendar: cal)
        XCTAssertEqual(entries.first?.start, bed)
        XCTAssertEqual(entries.first?.end, wake)
        XCTAssertNil(TrackPrompts.sleepQuestion(entries: entries, now: now, log: PromptLog(), calendar: cal))
    }

    func testAskedIncludesLaterWorkAndDropsFinishedTime() {
        let day = Fx.mon(0)
        var first = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(22))
        first.state = .done
        first.doneAt = Fx.mon(13)
        let later = WorkItem(title: "Data test", kind: .test, due: Fx.mon(22))
        let key = DayKeys.key(day, cal)
        var state = AppState()
        state.dayPlans[key] = [first.id: 120]
        state.planHistory[key] = [PlannedBlock(kind: .review, start: Fx.mon(16), end: Fx.mon(17), title: later.title, itemId: later.id)]
        let done = Entry(title: first.title, start: Fx.mon(12, 20), end: Fx.mon(13), category: CategoryTree.work,
                         taskId: first.id, source: .you, createdAt: Fx.mon(12, 20))
        let asked = Accountability.asked(on: day, state: state, calendar: cal)
        let account = Accountability.day(day, asked: asked, entries: [done], items: [first, later], now: Fx.mon(22), calendar: cal)
        XCTAssertEqual(account.asked, 100)
        XCTAssertEqual(account.did, 40)
    }

    func testWorkInsideItsPlannedTimeGetsASmallBonus() {
        let task = UUID()
        let item = WorkItem(id: task, title: "Essay", kind: .essay, due: Fx.mon(22, plusDays: 2))
        let session = Entry(title: "Essay", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, taskId: task,
                            source: .plan, createdAt: Fx.mon(7))
        func score(_ from: Int, _ to: Int) -> DayScore {
            let did = Entry(title: "Essay", start: Fx.mon(from), end: Fx.mon(to), category: CategoryTree.studying, taskId: task,
                            source: .you, createdAt: Fx.mon(from))
            return DayScore.make(Fx.mon(12), asked: [task: 60], entries: [session, did], items: [item], tree: CategoryTree(),
                                 now: Fx.mon(22), calendar: cal)
        }
        XCTAssertEqual(score(16, 17).onPlanMinutes, 60)
        XCTAssertEqual(score(16, 17).onPlan, DayScore.onPlanPoints)
        XCTAssertEqual(score(19, 20).onPlanMinutes, 0)
        XCTAssertGreaterThan(score(16, 17).score, score(19, 20).score)
    }

    func testShortenedTaskLowersTodaysAsk() {
        let day = Fx.mon(0)
        let item = WorkItem(title: "Application", kind: .application, due: Fx.mon(22), estimateMinutes: 60)
        var state = AppState()
        state.items = [item]
        state.dayPlans[DayKeys.key(day, cal)] = [item.id: 165]
        state.planHistory[DayKeys.key(day, cal)] = []
        XCTAssertEqual(Accountability.asked(on: day, state: state, calendar: cal)[item.id], 78)
    }

    func testReleasedCapacityPullsNextWorkForwardWithinDailyCap() {
        var moved = WorkItem(title: "Applications", kind: .application, due: Fx.mon(22, plusDays: 5), estimateMinutes: 120)
        moved.notBefore = Fx.mon(0, plusDays: 3)
        var next = WorkItem(title: "Timed write", kind: .essay, due: Fx.mon(22, plusDays: 5), estimateMinutes: 150)
        next.sessionMinutes = 30
        next.maxMinutesPerDay = 90
        let now = Fx.mon(12)
        var input = Fx.input(now: now, items: [moved, next], entries: [])
        let regular = Planner.plan(input)
        input.pullForwardMinutes = 90
        let replanned = Planner.plan(input)
        func today(_ plan: Plan) -> Int {
            plan.study(for: next.id).filter { cal.isDate($0.start, inSameDayAs: now) }.reduce(0) { $0 + $1.minutes }
        }
        XCTAssertGreaterThan(today(replanned), today(regular))
        XCTAssertLessThanOrEqual(today(replanned), 90)
        XCTAssertTrue(replanned.study(for: moved.id).allSatisfy { $0.start >= moved.notBefore! })
    }

    func testQuickStartOpsAndRepeatedToldEntries() throws {
        var state = AppState()
        var about = AboutMe.empty
        _ = BoxSideOps.apply([BoxOp(.quick_start, .add, BoxFields(title: "Chatting")),
                              BoxOp(.quick_start, .change, ref: "Chatting", BoxFields(title: "Talk"))],
                             to: &state, aboutMe: &about, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(state.quickStarts.live.map(\.title), ["Talk"])
        XCTAssertTrue(state.items.isEmpty)
        let entries = (0..<3).map { i in
            Entry(title: "Editing reels", start: Fx.mon(9, plusDays: i), end: Fx.mon(10, plusDays: i), category: CategoryTree.work,
                  source: .you, createdAt: Fx.mon(10, plusDays: i))
        }
        state.quickStarts.suggestFromLog(entries, now: Fx.mon(12, plusDays: 2))
        let button = try XCTUnwrap(state.quickStarts.button(for: "Editing reels"))
        _ = BoxSideOps.apply([BoxOp(.quick_start, .remove, ref: button.title)], to: &state, aboutMe: &about,
                             now: Fx.mon(12), calendar: cal)
        state.quickStarts.suggestFromLog(entries, now: Fx.mon(12, plusDays: 2))
        XCTAssertFalse(state.quickStarts.live.contains { $0.id == button.id })
    }

    func testStreakFreezesAndNonpunitiveBreak() {
        var streak = TrackingStreak()
        streak.record(waking: 1_000, tracked: 800, activeWork: 180, inCurrentMonth: true)
        streak.record(waking: 1_000, tracked: 810, activeWork: 180, inCurrentMonth: true)
        XCTAssertEqual(streak.freezes, 1)
        streak.record(waking: 1_000, tracked: 799, activeWork: 0, inCurrentMonth: true)
        XCTAssertEqual(streak.current, 2)
        XCTAssertEqual(streak.freezes, 0)
        streak.record(waking: 1_000, tracked: 799, activeWork: 0, inCurrentMonth: true)
        XCTAssertEqual(streak.current, 0)
        XCTAssertEqual(streak.longest, 2)
        XCTAssertEqual(streak.daysThisMonth, 2)
        streak.record(waking: 1_000, tracked: 1_000, activeWork: 1_080, inCurrentMonth: true)
        XCTAssertEqual(streak.freezes, 2)
    }
}
