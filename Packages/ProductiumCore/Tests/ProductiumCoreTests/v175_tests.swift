import XCTest
@testable import ProductiumCore

final class V175Tests: XCTestCase {
    let cal = Fx.cal

    func testWorkWithoutTasksUsesTargetAndLoggedSocialMediaCounts() {
        let now = Fx.mon(17)
        var s = AppState()
        s.prefs.dailyWorkTarget = 90
        let idle = Entry(title: "Free time", start: Fx.mon(0), end: now, category: CategoryTree.free, source: .you, createdAt: now)
        s.entries = [idle]
        let rest = DayScore.make(now, state: s, now: now, calendar: cal)
        XCTAssertLessThan(rest.score, 100)
        XCTAssertEqual(rest.deadlines, 15)
        s.entries = [
            Entry(title: "Film reel", start: Fx.mon(14), end: Fx.mon(15), category: CategoryTree.work, source: .you, createdAt: now),
            Entry(title: "Social media", start: Fx.mon(15), end: Fx.mon(15, 20), category: CategoryTree.other, source: .you, createdAt: now),
            Entry(title: "Scrolling", start: Fx.mon(15, 10), end: Fx.mon(15, 30), category: CategoryTree.scrolling, source: .sensor, createdAt: now),
        ]
        let score = DayScore.make(now, state: s, now: now, calendar: cal)
        let rings = DayRings.make(now, state: s, now: now, calendar: cal)
        XCTAssertEqual(score.workMinutes, 60)
        XCTAssertEqual(score.askedMinutes, 90)
        XCTAssertEqual(score.scrollingMinutes, 30)
        XCTAssertEqual(rings.workMinutes, score.workMinutes)
        XCTAssertEqual(rings.workGoal, score.askedMinutes)
        XCTAssertEqual(rings.limitMinutes, score.scrollingMinutes)
        XCTAssertEqual(rings.limitGoal, score.limitGoal)
        XCTAssertEqual(BoardDay(day: DayKeys.key(now, cal), score).work, score.workMinutes)
    }

    func testStaleVisitCannotTakeLaterEntriesAndHomeFixWinsForSleep() throws {
        let now = Fx.mon(13)
        let mall = Place(name: "Mall", latitude: 43.55, longitude: -79.71, createdAt: now)
        let home = Place(name: "Home", latitude: 43.60, longitude: -79.71, createdAt: now)
        var s = AppState()
        s.schema = 9
        s.placeBook.places = [mall, home]
        s.trace.visits = [PlaceVisit(latitude: mall.latitude, longitude: mall.longitude, arrival: Fx.mon(14, plusDays: -2))]
        s.trace.points = [TracePoint(at: Fx.mon(3), latitude: home.latitude, longitude: home.longitude, accuracy: 15)]
        s.entries = [
            Entry(title: "Sleep", start: Fx.mon(1), end: Fx.mon(8), category: CategoryTree.sleep, placeId: mall.id, source: .health),
            Entry(title: "Work", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.work, placeId: mall.id, source: .you),
        ]
        XCTAssertEqual(Migrations.upgrade(&s, from: 9, now: now), [9, 10])
        XCTAssertEqual(s.entries[0].placeId, home.id)
        XCTAssertNil(s.entries[1].placeId)

        s.trace.points = []
        s.trace.visits.append(PlaceVisit(latitude: home.latitude, longitude: home.longitude, arrival: Fx.mon(7, 45), departure: Fx.mon(8)))
        s.entries[0].placeId = nil
        EntryBuilder.places(&s.entries, visits: s.trace.visits, book: s.placeBook, since: Fx.mon(0), now: now, calendar: cal)
        XCTAssertEqual(s.entries[0].placeId, home.id)
        XCTAssertNil(s.entries[1].placeId)
    }

    func testScheduleHidesObsoletePlanAndTrimsOnlySensorTime() throws {
        let now = Fx.mon(23)
        let plannedSleep = Entry(title: "Sleep", start: Fx.mon(2), end: Fx.mon(9), category: CategoryTree.sleep, source: .plan)
        let ready = Entry(title: "Get ready", start: Fx.mon(9), end: Fx.mon(9, 30), category: CategoryTree.gettingReady, source: .plan)
        let sleep = Entry(title: "Sleep", start: Fx.mon(2), end: Fx.mon(11), category: CategoryTree.sleep, source: .you, createdAt: now)
        let travel = Entry(title: "Commute", start: Fx.mon(10, 53), end: Fx.mon(11, 30), category: CategoryTree.travel, source: .you, createdAt: now)
        let scroll = Entry(title: "Scrolling", start: Fx.mon(21, 30), end: Fx.mon(22), category: CategoryTree.scrolling, source: .sensor)
        let media = Entry(title: "Media", start: Fx.mon(21, 40), end: Fx.mon(21, 50), category: CategoryTree.free, source: .you, createdAt: now)
        let logged = [sleep, travel, scroll, media]
        let visible = Days.on(now, logged + [plannedSleep, ready], now: now, calendar: cal)
        XCTAssertFalse(visible.contains { $0.source == .plan })
        XCTAssertEqual(visible.first { $0.entry.id == sleep.id }?.end, travel.start)
        XCTAssertEqual(visible.filter { $0.entry.id == scroll.id }.map(\.minutes), [10, 10])
        XCTAssertEqual(Set(visible.map(\.id)).count, visible.count)
        XCTAssertEqual(visible.first { $0.entry.id == media.id }?.end, media.end)

        var s = BoxState(entries: logged)
        s.planned = [plannedSleep, ready]
        let receipt = BoxApplier.apply([BoxOp(.schedule, .tidy)], to: &s, now: now, calendar: cal)
        XCTAssertTrue(s.planned.isEmpty)
        XCTAssertEqual(s.entries.filter { $0.source == .you }, [sleep, travel, media])
        XCTAssertEqual(s.entries.filter { $0.source == .sensor }.count, 2)
        BoxApplier.undo(receipt, in: &s)
        XCTAssertEqual(Set(s.entries), Set(logged))
    }

    func testConfirmingSleepDoesNotEatNextLogAndReplanKeepsIt() {
        let now = Fx.mon(12)
        let trip = Entry(title: "Commute", start: Fx.mon(10, 53), end: Fx.mon(11), category: CategoryTree.travel, source: .you, createdAt: now)
        let sleep = Entry(title: "Sleep", start: Fx.mon(2), end: Fx.mon(11), category: CategoryTree.sleep, source: .you, createdAt: now)
        var entries = [trip]
        TimeLog.insert(sleep, now: now, entries: &entries, calendar: cal)
        XCTAssertEqual(entries.first { $0.id == sleep.id }?.end, trip.start)
        let logged = entries
        let future = Entry(title: "Future", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.other, source: .plan)
        entries.append(future)
        PlanEntries.replace(in: &entries, with: [], now: now)
        XCTAssertEqual(entries, logged)
        entries = [sleep]
        TimeLog.insert(trip, now: now, entries: &entries, calendar: cal)
        XCTAssertEqual(entries.filter { $0.category == CategoryTree.sleep }.map(\.end), [trip.start])
    }

    func testLocalLogAndCurrentRelabel() throws {
        let now = Fx.mon(12, 38)
        let current = Entry(title: "English", start: Fx.mon(11), end: nil, category: CategoryTree.school, source: .you, createdAt: Fx.mon(11))
        let context = QuickContext(now: now, calendar: cal, entries: [current], items: [])
        let scroll = try XCTUnwrap(QuickParse.parse("log social media from 9 to 9:30", context)?.ops.first)
        XCTAssertEqual(scroll.fields.title, "Social media")
        XCTAssertEqual(scroll.fields.category, CategoryTree.scrolling)
        let q = try XCTUnwrap(QuickParse.parse("change 12 to 12:30 to commute and 12:30 to current to getting starbucks", context))
        var s = BoxState(entries: [current])
        _ = BoxApplier.apply(q.ops, to: &s, now: now, calendar: cal)
        XCTAssertEqual(TimeLog.running(s.entries)?.title, "Getting starbucks")
        XCTAssertEqual(TimeLog.running(s.entries)?.start, Fx.mon(12, 30))
    }

    func testCategoryMoveAndCategoryStartButton() throws {
        let now = Fx.mon(17)
        let e = Entry(title: "Psych", start: Fx.mon(16), end: now, category: CategoryTree.other, source: .you, createdAt: now)
        var s = BoxState(entries: [e])
        let receipt = BoxApplier.apply([BoxOp(.category, .move, ref: "Psych", BoxFields(category: "Studying")),
                                        BoxOp(.category, .add, BoxFields(title: "Chatting", category: "free"))], to: &s, now: now, calendar: cal)
        XCTAssertTrue(receipt.problems.isEmpty)
        XCTAssertTrue(s.categories.isUnder(s.entries[0].category, CategoryTree.work))
        XCTAssertEqual(s.categories.nodes.filter { $0.parentId == nil && $0.name.plainKey == "free" }.count, 0)
        var state = AppState()
        state.categories = s.categories
        var me = AboutMe.empty
        _ = BoxSideOps.apply([BoxOp(.quick_start, .add, BoxFields(category: "Psych"))], to: &state, aboutMe: &me, now: now, calendar: cal)
        XCTAssertEqual(state.quickStarts.live.first?.title, "Psych")
        XCTAssertEqual(state.quickStarts.live.first?.category, s.entries[0].category)
        let tile = state.quickStarts.ranked(entries: [], now: now, covered: ["psych"], calendar: cal)
        XCTAssertEqual(tile.row.map(\.title), ["Psych"])
    }

    func testSubtasksAndAccidentalDone() throws {
        let now = Fx.mon(17)
        var s = BoxState()
        _ = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Applications", due: "20:00",
                              subtasks: [BoxSubtask(title: "Waterloo"), BoxSubtask(title: "Toronto")]))], to: &s, now: now, calendar: cal)
        let parent = try XCTUnwrap(s.items.first)
        let child = try XCTUnwrap(s.items.first { $0.parentId == parent.id })
        _ = BoxApplier.apply([BoxOp(.task, .change, ref: Ref.task(parent.id), BoxFields(subtaskMinutes: 120)),
                              BoxOp(.task, .start, ref: Ref.task(child.id))], to: &s, now: now, calendar: cal)
        _ = BoxApplier.apply([BoxOp(.task, .done, ref: Ref.task(child.id))], to: &s, now: now.addingTimeInterval(5), calendar: cal)
        XCTAssertEqual(s.items.filter { $0.parentId == parent.id }.map(\.estimateMinutes), [120, 120])
        XCTAssertTrue(s.items.allSatisfy(\.isOpen))
        XCTAssertNil(TimeLog.running(s.entries))
        XCTAssertTrue(s.taskHistory.records.isEmpty)
        _ = BoxApplier.apply([BoxOp(.task, .start, ref: Ref.task(child.id))], to: &s, now: now, calendar: cal)
        let stop = now.addingTimeInterval(90)
        _ = BoxApplier.apply([BoxOp(.task, .done, ref: Ref.task(child.id))], to: &s, now: stop, calendar: cal)
        XCTAssertTrue(s.items.first { $0.id == child.id }?.isDone == true)
        XCTAssertEqual(s.entries.first { $0.taskId == child.id }?.end, stop)
    }

    func testRoutineSettingsNeedApprovalAndDisablePlan() {
        let now = Fx.mon(0, 30)
        var s = AppState(), me = AboutMe.empty
        let ops = ["assumeRoutines", "planSleep"].map { BoxOp(.setting, .change, BoxFields(title: $0, text: "false")) }
        XCTAssertEqual(BoxSideOps.apply(ops, to: &s, aboutMe: &me, now: now, calendar: cal).problems.count, 2)
        XCTAssertNil(s.prefs.planSleep)
        let held = ops.map { HeldOp(op: $0, why: "Routine preference") }
        XCTAssertEqual(Approvals.from(held, turnId: nil, at: now).map(\.ops), [ops])
        XCTAssertTrue(BoxSideOps.apply(ops, to: &s, aboutMe: &me, now: now, calendar: cal, approved: true).problems.isEmpty)
        let plan = Planner.plan(Fx.input(now: now, items: [], prefs: s.prefs))
        XCTAssertFalse(plan.blocks.contains { $0.kind == .sleep || $0.kind == .windDown })
    }

    func testOldAutomationCardWaitsForCategorySignal() {
        let now = Fx.mon(12)
        var x = SetupProblems.Input(now: now)
        x.oldAutomationSeen = now.addingTimeInterval(-60)
        x.categoryAutomationSeen = now.addingTimeInterval(-23 * 3600)
        XCTAssertFalse(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide })
        x.categoryAutomationSeen = now.addingTimeInterval(-25 * 3600)
        XCTAssertTrue(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide })
    }

    func testStreakShowsWhyEachRecentDayCounted() {
        let now = Fx.mon(11, plusDays: 1)
        var s = AppState()
        s.appOpens = [Fx.mon(0)]
        s.entries = [
            Entry(title: "Sleep", start: Fx.mon(0), end: Fx.mon(8), category: CategoryTree.sleep, source: .health),
            Entry(title: "Work", start: Fx.mon(8), end: Fx.mon(23), category: CategoryTree.work, source: .you, createdAt: now),
        ]
        let streak = TrackingStreak.make(s, now: now, calendar: cal)
        XCTAssertEqual(streak.current, 1)
        XCTAssertEqual(streak.recent.map(\.untracked), [60])
        XCTAssertTrue(streak.boxSummary.contains("60 min untracked (counts)"))
    }

    func testSubscriptionMessageUsesServerTimeZone() {
        let msg = "You've hit your 5-hour limit · resets 6pm (America/Toronto)"
        XCTAssertEqual(SubscriptionReset.fromMessage(msg, now: Fx.mon(14), timeZone: cal.timeZone), Fx.mon(15))
        XCTAssertEqual(SubscriptionReset.fromMessage(msg, now: Fx.mon(16), timeZone: cal.timeZone), Fx.mon(15, plusDays: 1))
        XCTAssertNil(SubscriptionReset.fromMessage("request limit: 30 per minute", now: Fx.mon(14), timeZone: cal.timeZone))
    }
}
