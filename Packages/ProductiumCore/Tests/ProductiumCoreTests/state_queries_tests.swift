import XCTest
@testable import ProductiumCore

final class StateQueriesTests: XCTestCase {
    let cal = Fx.cal

    func testPeriodRangeIsTheCalendarDayWeekOrMonth() {
        let wed = Fx.mon(10, plusDays: 2)
        XCTAssertEqual(MetricPeriod.day.range(now: wed, cal: cal), Days.dayInterval(wed, cal))
        let week = MetricPeriod.week.range(now: wed, cal: cal)
        XCTAssertEqual(week.start, Fx.mon(0))
        XCTAssertEqual(week.end, Fx.mon(0, plusDays: 7))
        let month = MetricPeriod.month.range(now: wed, cal: cal)
        XCTAssertEqual(month.start, cal.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        XCTAssertEqual(month.end, cal.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    }

    func testClosedGapsSkipTheNightTheRunningOneAndShortOnes() {
        let now = Fx.mon(12)
        let slices = [LogSlice(start: Fx.mon(2), end: Fx.mon(4), entry: nil),
                      LogSlice(start: Fx.mon(9), end: Fx.mon(10), entry: nil),
                      LogSlice(start: Fx.mon(10, 30), end: Fx.mon(10, 40), entry: nil),
                      LogSlice(start: Fx.mon(11), end: now, entry: nil)]
        XCTAssertEqual(Goals.closedGaps(slices, now: now, calendar: cal).map(\.start), [Fx.mon(9)])
    }

    func testStudyMinutesLeftTodayCountsOnlyTodaysUpcomingSessionsForThoseTasks() {
        let task = UUID(), other = UUID()
        var s = AppState()
        s.plan.blocks = [PlannedBlock(kind: .work, start: Fx.mon(9), end: Fx.mon(9, 30), title: "Done", itemId: task),
                         PlannedBlock(kind: .work, start: Fx.mon(16), end: Fx.mon(16, 45), title: "Later", itemId: task),
                         PlannedBlock(kind: .work, start: Fx.mon(17), end: Fx.mon(17, 30), title: "Other", itemId: other),
                         PlannedBlock(kind: .work, start: Fx.mon(16, plusDays: 1), end: Fx.mon(17, plusDays: 1), title: "Tomorrow", itemId: task)]
        XCTAssertEqual(s.studyMinutesLeftToday(for: [task], now: Fx.mon(12), calendar: cal), 45)
        XCTAssertEqual(s.studyMinutesLeftToday(for: [task, other], now: Fx.mon(12), calendar: cal), 75)
    }

    func testOpenTasksDueOnADayLeaveOutStepsDoneAndOtherDays() {
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23), estimateMinutes: 60)
        let step = WorkItem(title: "Outline", kind: .assignment, due: Fx.mon(20), estimateMinutes: 20, parentId: parent.id)
        let done = WorkItem(title: "Quiz", kind: .quiz, due: Fx.mon(9), estimateMinutes: 20, isDone: true)
        let later = WorkItem(title: "Test", kind: .test, due: Fx.mon(9, plusDays: 1), estimateMinutes: 20)
        var s = AppState()
        s.items = [parent, step, done, later]
        XCTAssertEqual(s.openTasksDue(on: Fx.mon(12), calendar: cal).map(\.id), [parent.id])
    }

    func testRowFactsMatchThePerRowAnswers() {
        let now = Fx.mon(20)
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 2), estimateMinutes: 90)
        let step = WorkItem(title: "Draft", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 60, parentId: parent.id)
        let solo = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(23, plusDays: 1), estimateMinutes: 45)
        let entries = [Entry(title: "Draft", start: Fx.mon(16), end: Fx.mon(16, 40), category: CategoryTree.studying, taskId: step.id, source: .you),
                       Entry(title: "Essay", start: Fx.mon(17), end: Fx.mon(17, 10), category: CategoryTree.studying, taskId: parent.id, source: .you),
                       Entry(title: "Reading", start: Fx.mon(18), end: Fx.mon(18, 30), category: CategoryTree.studying, taskId: solo.id, source: .you)]
        let items = [parent, step, solo]
        let facts = TaskBoard.rowFacts(items: items, entries: entries, now: now)
        for item in items {
            let steps = items.filter { $0.parentId == item.id }
            XCTAssertEqual(facts[item.id]?.steps.map(\.id), steps.map(\.id))
            XCTAssertEqual(facts[item.id]?.left, TaskBoard.minutesLeft(item, steps: steps, factor: 1, entries: entries, now: now))
            XCTAssertEqual(facts[item.id]?.logged, TaskProgress.logged(item.id, entries: entries, now: now))
        }
        XCTAssertEqual(facts[solo.id]?.logged, 30)
    }

    func testGoalSummariesCountDaysOfThisWeekSinceTrackingStarted() {
        let now = Fx.mon(12, plusDays: 2)
        var s = AppState()
        s.entries = [0, 1].map { d in
            Entry(title: "Study", start: Fx.mon(16, plusDays: d), end: Fx.mon(17, plusDays: d), category: CategoryTree.studying,
                  source: .you, createdAt: Fx.mon(16, plusDays: d))
        }
        let goal = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .day, target: 30, createdAt: Fx.mon(8))
        s.goals = [goal]
        XCTAssertEqual(s.trackedDaysThisWeek(now: now, calendar: cal), [Fx.mon(0), Fx.mon(0, plusDays: 1), Fx.mon(0, plusDays: 2)])
        let summary = s.goalSummaries(now: now, calendar: cal).first { $0.goal.id == goal.id }
        XCTAssertEqual(summary?.daysMet, 2)
        XCTAssertEqual(summary?.days, 3)
        XCTAssertEqual(summary?.progress.value, 0)
    }

    func testGapActivitiesPutHistoryBeforeCategoryNamesOncePerRoot() {
        var s = AppState()
        s.entries = [Entry(title: "Chess", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.studying, source: .you),
                     Entry(title: "chess", start: Fx.mon(11), end: Fx.mon(12), category: CategoryTree.studying, source: .you),
                     Entry(title: "Planned", start: Fx.mon(13), end: Fx.mon(14), category: CategoryTree.studying, source: .plan)]
        let root = s.categories.path(CategoryTree.studying).first!.id
        let work = s.gapActivities().first { $0.root.id == root }!.activities
        XCTAssertEqual(work.first, GapActivity(name: "chess", category: CategoryTree.studying))
        XCTAssertEqual(work.filter { CategoryRules.key($0.name) == "chess" }.count, 1)
        XCTAssertFalse(work.contains { $0.name == "Planned" })
    }
}
