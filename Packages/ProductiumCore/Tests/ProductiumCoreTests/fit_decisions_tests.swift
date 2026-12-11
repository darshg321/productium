import XCTest
@testable import ProductiumCore

final class FitDecisionTests: XCTestCase {
    let now = Fx.mon(15, 30)

    private func essay() -> (WorkItem, [WorkItem]) {
        let root = WorkItem(title: "Uni essay", kind: .essay, due: Fx.mon(9, 0, plusDays: 2), estimateMinutes: 30, importance: 4)
        let steps = ["Brainstorm", "Draft", "Revise"].enumerated().map { i, t in
            var s = WorkItem(title: "Uni essay: \(t)", kind: .essay, due: Fx.mon(9, 0, plusDays: 1 + i / 2), estimateMinutes: 240, importance: 4)
            s.parentId = root.id
            return s
        }
        return (root, steps)
    }

    func testStepsOfOneProjectAreOneDecision() {
        let (root, steps) = essay()
        let items = [root] + steps
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let ds = FitDecisions.make(plan: plan, items: items, now: now)
        XCTAssertEqual(ds.count, 1, "\(plan.shortfalls)")
        XCTAssertEqual(ds[0].id, root.id)
        XCTAssertGreaterThan(ds[0].items.count, 1)
        XCTAssertTrue(ds[0].message(now: now, calendar: Fx.cal).contains("“Uni essay”"))
        XCTAssertFalse(plan.warnings.contains { $0.message.contains("doesn't fit") }, "no Heads Up per step")
    }

    func testAcknowledgedComesBackOnlyWhenWorse() {
        let id = UUID()
        func d(_ m: Int) -> FitDecision { FitDecision(id: id, title: "X", deadline: now, minutes: m, items: [id], critical: false) }
        let dismissed: Set<String> = [d(100).acknowledgeKey]
        XCTAssertTrue(FitDecisions.showing([d(120)], dismissed: dismissed, today: "2026-11-16").isEmpty, "same band")
        XCTAssertTrue(FitDecisions.showing([d(40)], dismissed: dismissed, today: "2026-11-16").isEmpty, "better")
        XCTAssertEqual(FitDecisions.showing([d(200)], dismissed: dismissed, today: "2026-11-16").count, 1, "materially worse")
        let snoozed: Set<String> = [d(40).snoozeKey(on: "2026-11-16")]
        XCTAssertTrue(FitDecisions.showing([d(40)], dismissed: snoozed, today: "2026-11-16").isEmpty)
        XCTAssertEqual(FitDecisions.showing([d(40)], dismissed: snoozed, today: "2026-11-17").count, 1)
    }

    func testOptionsSayWhichOnesMakeItFit() {
        let (root, steps) = essay()
        let input = Fx.input(now: now, items: [root] + steps)
        let plan = Planner.plan(input)
        let d = FitDecisions.make(plan: plan, items: input.items, now: now)[0]
        let outcomes = FitDecisions.outcomes(for: d, input: input, shortfalls: plan.shortfalls)
        XCTAssertEqual(outcomes.map(\.option), [.shorten, .moveDue, .meals, .sleep])
        XCTAssertLessThan(outcomes[0].remaining, d.minutes / 4, "cutting scope by the shortfall nearly fits")
        XCTAssertLessThanOrEqual(outcomes[3].remaining, d.minutes)
    }

    func testShorterMealsOnlyBeforeTheDeadline() {
        var hw = WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 1), estimateMinutes: 30)
        hw.mealMinutes = 15
        let plan = Planner.plan(Fx.input(now: Fx.mon(7), items: [hw]))
        let dinners = plan.blocks.filter { $0.kind == .meal && $0.title == "Dinner" }.sorted { $0.start < $1.start }
        XCTAssertEqual(dinners.first?.minutes, 15)
        XCTAssertGreaterThan(dinners.last?.minutes ?? 0, 15, "after it's due, meals are back to usual")
    }
}
