import XCTest
@testable import ProductiumCore

/// v2.1 §4.3: details asked after a task is added, and estimates that learn per unit.
final class TaskDetailsTests: XCTestCase {
    func record(_ kind: TaskKind, pages: Int, actual: Int) -> TaskRecord {
        var r = TaskRecord(id: UUID(), title: "Essay", kind: kind, category: nil, subject: nil, topics: [], estimate: 120, actual: actual,
                           putOff: 0, leadDays: 3, createdAt: Fx.mon(0), due: Fx.mon(23), closedAt: Fx.mon(23), outcome: .done, why: nil, hour: nil)
        r.detailKind = TaskDetails.Kind(kind)
        r.units = pages
        return r
    }

    func testPagesAtYourOwnRateRedoTheEstimate() throws {
        var history = TaskHistory()
        history.records = [record(.essay, pages: 4, actual: 240), record(.essay, pages: 2, actual: 100), record(.essay, pages: 3, actual: 150)]
        XCTAssertEqual(TaskDetailEstimates.rate(.written, history: history).minutes, 50, "the median of 60, 50, 50")
        var essay = WorkItem(title: "History essay", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 120)
        essay.needsDetails = true
        let line = TaskDetailEstimates.apply(TaskDetails(kind: .written, units: 4, sources: 2), to: &essay, history: history)
        XCTAssertEqual(line, "4 pages at 50 min a page (your last 3): 2 hr → 3 hr 50 min")
        XCTAssertEqual(essay.estimateMinutes, 230)
        XCTAssertEqual(essay.originalEstimate, 120)
        XCTAssertNil(essay.needsDetails)
        XCTAssertEqual(essay.details?.units, 4)
    }

    func testATestUsesHowReadyYouFeelAndOtherKindsUseTheTrackRecord() throws {
        let quiz = WorkItem(title: "Math test", kind: .test, due: Fx.mon(9, plusDays: 5), estimateMinutes: 120)
        XCTAssertEqual(TaskDetailEstimates.estimate(TaskDetails(kind: .test, readiness: 1, covers: "units 3 and 4"), item: quiz,
                                                    history: TaskHistory())?.minutes, 180)
        var history = TaskHistory()
        history.records = (0..<3).map { _ in
            TaskRecord(id: UUID(), title: "Lab", kind: .assignment, category: nil, subject: nil, topics: [], estimate: 60, actual: 90,
                       putOff: 0, leadDays: 3, createdAt: Fx.mon(0), due: Fx.mon(23), closedAt: Fx.mon(23), outcome: .done, why: nil, hour: nil)
        }
        let lab = WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(23, plusDays: 3), estimateMinutes: 60)
        XCTAssertEqual(TaskDetailEstimates.estimate(TaskDetails(kind: .other, note: "write up"), item: lab, history: history)?.line,
                       "Your last 3 assignments took 1.5× your first estimate: 1 hr → 1 hr 30 min")
    }

    func testNewTasksNeedDetailsAndTodaySaysSoOnce() {
        var s = BoxState()
        _ = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Chem lab report", due: "2026-11-18", minutes: 90, kind: "assignment"))],
                             to: &s, now: Fx.mon(12), calendar: Fx.cal, approved: true)
        XCTAssertEqual(s.items.first?.needsDetails, true)
        var plan = Plan(generatedAt: Fx.mon(8), blocks: [], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        plan.days = [DayBudget(day: Fx.mon(0, plusDays: 1), share: 45, cap: 120, queue: [], asks: [s.items[0].id: 45])]
        XCTAssertEqual(TaskDetailEstimates.missing(items: s.items, plan: plan, now: Fx.mon(12), calendar: Fx.cal).count, 1, "it starts tomorrow")
    }
}

extension TaskDetailsTests {
    func testTheBoardGetsTheQueueAndTheTasksWaitingForDetails() throws {
        var essay = WorkItem(title: "History essay", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 120)
        essay.needsDetails = true
        var plan = Plan(generatedAt: Fx.mon(8), blocks: [], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        plan.days = [DayBudget(day: Fx.mon(0), share: 40, cap: 120, queue: [QueueItem(id: UUID(), itemId: essay.id, title: "History essay", minutes: 40)],
                               asks: [essay.id: 40])]
        let day = DeskDay.make(entries: [], plan: plan, items: [essay], book: DayRuleBook(), tree: CategoryTree(), schoolDay: false,
                               xpGoal: 120, now: Fx.mon(12), calendar: Fx.cal)
        XCTAssertEqual(day.queue.map(\.minutes), [40])
        XCTAssertEqual(day.needsDetails.first?.detailKind, "written")
        XCTAssertEqual(day.xpGoal, 120)
        let wire = #"{"answers":[{"taskId":"\#(essay.id.uuidString)","details":{"kind":"written","units":4,"final":true}}],"cursor":3}"#
        let got = try JSONDecoder().decode(DeskDay.DetailsAnswers.self, from: Data(wire.utf8))
        XCTAssertEqual(got.answers.first?.details, TaskDetails(kind: .written, units: 4, final: true))
    }

    func testTheBoardGetsTodaysNumbers() {
        func entry(_ title: String, _ start: Date, _ end: Date, _ category: CategoryID) -> Entry {
            Entry(title: title, start: start, end: end, category: category, source: .you, createdAt: start)
        }
        let entries = [entry("Math", Fx.mon(9), Fx.mon(10), CategoryTree.studying), entry("Robotics", Fx.mon(10), Fx.mon(10, 30), CategoryTree.extracurricular),
                       entry("Lunch", Fx.mon(10, 30), Fx.mon(11), CategoryTree.meals), entry("?", Fx.mon(11), Fx.mon(11, 15), CategoryTree.unlabelled),
                       entry("Yesterday", Fx.mon(9, plusDays: -1), Fx.mon(12, plusDays: -1), CategoryTree.studying)]
        let plan = Plan(generatedAt: Fx.mon(8), blocks: [], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        let day = DeskDay.make(entries: entries, plan: plan, items: [], book: DayRuleBook(), tree: CategoryTree(), schoolDay: false,
                               standing: DayStanding(share: 90, done: 60, line: "Still on pace", onPace: true), now: Fx.mon(12), calendar: Fx.cal)
        XCTAssertEqual(day.tracked.map(\.title), ["Work", "Essentials"])
        XCTAssertEqual(day.tracked.map(\.minutes), [90, 30])
        XCTAssertEqual(day.tracked.first?.colour, "blue")
        XCTAssertGreaterThanOrEqual(day.untracked, 45)
        XCTAssertEqual(day.budget, DeskDay.Budget(share: 90, done: 60, line: "Still on pace", onPace: true))
    }
}
