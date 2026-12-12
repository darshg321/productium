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
    private func sourced(_ item: WorkItem) -> WorkItem {
        var t = item
        t.deadline = TaskDeadline(date: t.due, precision: .time, timeZone: Fx.cal.timeZone, sourceKey: "wb:1", quote: "due Wednesday 9am")
        return t
    }

    func testASourcedDeadlineAsksForAnExtensionInsteadOfMoving() throws {
        let (plain, steps) = essay()
        let root = sourced(plain)
        let input = Fx.input(now: now, items: [root] + steps)
        let plan = Planner.plan(input)
        let d = try XCTUnwrap(FitDecisions.make(plan: plan, items: input.items, now: now).first)
        let outcomes = FitDecisions.outcomes(for: d, input: input, shortfalls: plan.shortfalls)
        XCTAssertEqual(outcomes.map(\.option), [.shorten, .askExtension, .meals, .sleep])
        XCTAssertTrue(try XCTUnwrap(outcomes.first { $0.option == .askExtension }).detail.contains("only once it's granted"))
        var items = input.items
        FitDecisions.apply(.askExtension, to: d, items: &items, shortfalls: plan.shortfalls, entries: [], now: now, calendar: Fx.cal)
        XCTAssertEqual(items, input.items, "asking changes nothing")
        let ask = FitDecisions.extensionRequest(for: d, items: items, now: now, calendar: Fx.cal)
        XCTAssertTrue(ask.contains("“Uni essay”") && ask.contains("Wednesday") && ask.contains("don't change the task"), ask)
    }

    func testGotTheExtensionMovesTheDateAndKeepsTheSource() {
        let (plain, steps) = essay()
        let root = sourced(plain)
        var lastStep = steps[2]
        lastStep.due = root.due
        var items = [root, steps[0], lastStep]
        let newDue = Fx.mon(9, 0, plusDays: 4)
        XCTAssertFalse(FitDecisions.grantExtension(root.id, to: Fx.mon(9), items: &items), "an extension is later")
        XCTAssertTrue(FitDecisions.grantExtension(root.id, to: newDue, items: &items))
        XCTAssertEqual(items[0].due, newDue)
        XCTAssertEqual(items[0].deadline?.quote, "due Wednesday 9am", "the source stays as provenance")
        XCTAssertEqual(items[0].extendedFrom, root.due)
        XCTAssertEqual(items[2].due, newDue, "a step due with it moves too")
        XCTAssertEqual(items[1].due, steps[0].due, "an earlier step stays")
    }

    func testATypedDeadlineStillGoesWhenTheDateMoves() {
        var t = WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23))
        t.deadline = TaskDeadline(date: t.due, timeZone: Fx.cal.timeZone)
        XCTAssertFalse(t.hasSourcedDeadline)
        t.due = Fx.mon(23, plusDays: 1)
        XCTAssertNil(t.deadline)
        XCTAssertNil(t.extendedFrom)
        var s = sourced(WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(23)))
        XCTAssertNil(s.extendedFrom)
        s.due = Fx.mon(23, plusDays: 1)
        XCTAssertEqual(s.extendedFrom, Fx.mon(23))
    }
}
