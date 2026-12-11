import XCTest
@testable import ProductiumCore

final class AccountabilityTests: XCTestCase {
    let cal = Fx.cal

    func testUnfocusedTaskTimeCountsHalf() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 2))
        var e = Entry(title: "Essay", start: Fx.mon(15), end: Fx.mon(16), category: CategoryTree.studying, taskId: essay.id,
                      source: .you, createdAt: Fx.mon(16))
        e.focus = 1
        let a = Accountability.day(Fx.mon(0), asked: [essay.id: 60], entries: [e], items: [essay], now: Fx.mon(23), calendar: cal)
        XCTAssertEqual(a.did, 30)
        XCTAssertEqual(a.short, 30)
        XCTAssertEqual(a.behind, [essay.id])
    }

    func testAnEarlierAskNeverOutgrowsAShortenedTask() {
        var state = AppState()
        var item = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(20, plusDays: 3))
        item.estimateMinutes = 30
        state.items = [item]
        state.dayPlans[DayKeys.key(Fx.mon(0), cal)] = [item.id: 90]
        XCTAssertEqual(Accountability.asked(on: Fx.mon(0), state: state, calendar: cal)[item.id], 30)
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
        XCTAssertEqual(Accountability.asked(on: day, state: state, calendar: cal)[item.id], item.estimateMinutes)
    }

    func testUnfocusedWorkCountsHalfInTheWorkRing() {
        let task = UUID()
        var e = Entry(title: "Essay", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, taskId: task, source: .you,
                      createdAt: Fx.mon(17))
        e.focus = 1
        let item = WorkItem(id: task, title: "Essay", kind: .essay, due: Fx.mon(12, plusDays: 3))
        let acct = Accountability.day(Fx.mon(12), asked: [task: 60], entries: [e], items: [item], now: Fx.mon(18), calendar: Fx.cal)
        XCTAssertEqual(acct.did, 30)
        let slices = TimeLog.past(.plain([e]), in: Days.dayInterval(Fx.mon(12), Fx.cal), now: Fx.mon(18), calendar: Fx.cal)
        XCTAssertEqual(slices.first { $0.entry != nil }?.minutes, 60, "tracked time is unchanged")
    }
}
