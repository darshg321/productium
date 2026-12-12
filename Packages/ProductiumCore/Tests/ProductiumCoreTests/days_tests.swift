import XCTest
@testable import ProductiumCore

final class DaysTests: XCTestCase {
    let cal = Fx.cal
    let task = UUID()

    func session(_ h: Int, _ m: Int = 0, minutes: Int = 30, source: EntrySource = .plan, created: Date? = nil) -> Entry {
        Entry(title: "Data Test", start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(minutes) * 60),
              category: CategoryTree.studying, taskId: task, source: source, createdAt: created ?? Fx.mon(7))
    }

    func testAMovedSessionLeavesNoCopyAndAMissedOneStays() {
        let missed = session(16), running = session(16, 45, minutes: 45)
        var es = [missed, running]
        PlanEntries.replace(in: &es, with: [session(19)], now: Fx.mon(17))
        XCTAssertEqual(es.map(\.start), [Fx.mon(19)], "moved: the past copy and the in-progress one go")
        es = [missed]
        PlanEntries.replace(in: &es, with: [], now: Fx.mon(17))
        XCTAssertEqual(es.map(\.start), [Fx.mon(16)], "not planned again: it stays as planned, not done")
        let tracked = session(16, 5, minutes: 20, source: .you, created: Fx.mon(16, 30))
        es = [missed, tracked]
        PlanEntries.replace(in: &es, with: [session(19)], now: Fx.mon(17))
        XCTAssertTrue(es.contains { $0.id == missed.id }, "a worked session is kept")
    }

    func testTrackedTimeHidesThePastPlannedSessionUnderIt() {
        let planned = session(16, 45, minutes: 90, source: .you, created: Fx.mon(13))
        let other = Entry(title: "Data Test", start: Fx.mon(16, 41), end: Fx.mon(19, 7), category: CategoryTree.studying,
                          taskId: UUID(), source: .you, createdAt: Fx.mon(19, 7))
        let day = Days.dayInterval(Fx.mon(12), cal)
        XCTAssertFalse(Days.expand([planned, other], in: day, now: Fx.mon(20), calendar: cal).contains { $0.entry.id == planned.id })
        XCTAssertTrue(Days.expand([planned], in: day, now: Fx.mon(20), calendar: cal).contains { $0.entry.id == planned.id })
        XCTAssertTrue(Days.expand([planned, other], in: day, now: Fx.mon(17), calendar: cal).contains { $0.entry.id == planned.id },
                      "not yet over: the planner still decides")
    }

    func testAMeasuredNightReplacesThePlannedSleep() {
        let planned = Entry(title: "Sleep", start: Fx.mon(1, 12, plusDays: 1), end: Fx.mon(7, 30, plusDays: 1), category: CategoryTree.sleep,
                            alert: .wake, source: .plan)
        let night = Entry(title: "Sleep", start: Fx.mon(1, 20, plusDays: 1), end: Fx.mon(7, 33, plusDays: 1), category: CategoryTree.sleep,
                          source: .sensor)
        let range = Days.dayInterval(Fx.mon(0, plusDays: 1), cal)
        let after = Days.expand([planned, night], in: range, now: Fx.mon(9, plusDays: 1), calendar: cal)
        XCTAssertEqual(after.filter { $0.category == CategoryTree.sleep }.map(\.source), [.sensor])
        let tonight = Days.expand([planned, night], in: range, now: Fx.mon(3, plusDays: 1), calendar: cal)
        XCTAssertTrue(tonight.contains { $0.source == .plan }, "the night's planned Sleep (and its wake alarm) stays until it ends")
    }

    func testADinnerYouSaidAheadGivesWayToTheOneYouTracked() {
        let said = Entry(title: "Dinner", start: Fx.mon(19, 30), end: Fx.mon(20), category: CategoryTree.meals, source: .you,
                         createdAt: Fx.mon(9))
        let ate = Entry(title: "Eating", start: Fx.mon(19, 50), end: Fx.mon(20, 10), category: CategoryTree.meals, source: .you,
                        createdAt: Fx.mon(20, 58))
        let day = Days.dayInterval(Fx.mon(12), cal)
        XCTAssertFalse(Days.expand([said, ate], in: day, now: Fx.mon(21), calendar: cal).contains { $0.entry.id == said.id })
        XCTAssertTrue(Days.expand([said, ate], in: day, now: Fx.mon(21), calendar: cal).contains { $0.entry.id == ate.id })
    }

    func testDoneClearsEverySessionThatWasntTracked() {
        let item = WorkItem(id: task, title: "Study for Data test", kind: .test, due: Fx.mon(13, plusDays: 1), estimateMinutes: 120)
        let handPlaced = session(9, 40, minutes: 60, source: .you, created: Fx.mon(13))
        let tracked = session(15, 30, minutes: 23, source: .you, created: Fx.mon(15, 53))
        var s = BoxState(entries: [handPlaced.with(start: Fx.mon(9, 40, plusDays: 1)), tracked], items: [item])
        s.planned = [session(22)]
        let r = BoxApplier.apply([BoxOp(.task, .done, ref: Ref.task(task))], to: &s, now: Fx.mon(20, 50), calendar: cal)
        XCTAssertEqual(s.entries.map(\.id), [tracked.id])
        XCTAssertTrue(s.planned.isEmpty)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.entries.count, 2, "Undo brings the sessions back")
    }

    func testLateMeasuredNightReplacesThePreviousEveningPlan() {
        let wind = Entry(title: "Wind down", start: Fx.mon(21, 30, plusDays: -1), end: Fx.mon(22, plusDays: -1),
                         category: CategoryTree.windDown, source: .plan)
        let planned = Entry(title: "Sleep", start: Fx.mon(22, plusDays: -1), end: Fx.mon(7), category: CategoryTree.sleep, source: .plan)
        let measured = Entry(title: "Sleep", start: Fx.mon(3), end: Fx.mon(11), category: CategoryTree.sleep, source: .sensor)
        let previous = Days.on(wind.start, [wind, planned, measured], now: Fx.mon(12), calendar: cal)
        XCTAssertTrue(previous.isEmpty)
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

    /// Plans follow the phone's zone: after a move the timetable is still 8:30–15:00 on the new clock.
    func testRezoneKeepsSeriesOnTheClock() {
        var es = Fx.timetable
        let flight = Entry(title: "Flight", start: Fx.mon(9, plusDays: 2), end: Fx.mon(14, plusDays: 2), category: CategoryTree.travel, source: .you)
        var event = Fx.timetable[1]
        event.source = .calendar
        es += [flight, event]
        XCTAssertEqual(Days.rezone(&es, from: Fx.cal.timeZone, to: Fx.toronto.timeZone), 2)
        let toronto = Fx.toronto
        let monday = toronto.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 12))!
        let school = Days.on(monday, es, now: monday, calendar: toronto).first { $0.title == "School" }!
        XCTAssertEqual(TimeText.clock(school.start, toronto) + "–" + TimeText.clock(school.end, toronto), "8:30–15:00")
        XCTAssertEqual(es[2].start, flight.start, "a one-off is a moment")
        XCTAssertEqual(es[3].start, event.start, "Calendar's own series follow Calendar")
        XCTAssertEqual(Days.rezone(&es, from: Fx.toronto.timeZone, to: Fx.toronto.timeZone), 0)
    }
}

private extension Entry {
    func with(start: Date) -> Entry {
        var e = self
        let len = (end ?? start).timeIntervalSince(self.start)
        e.start = start
        e.end = start.addingTimeInterval(len)
        return e
    }
}
