import XCTest
@testable import ProductiumCore

final class StepTests: XCTestCase {
    func testAStepInheritsWhatPlacesItsParent() {
        var parent = WorkItem(title: "Essay", kind: .essay, subject: "English", due: Fx.mon(21, plusDays: 3), importance: 5,
                              difficulty: 3, topics: ["hamlet"], color: "red")
        parent.category = CategoryTree.studying
        parent.notBefore = Fx.mon(8, plusDays: 1)
        let prior = UUID()
        let step = WorkItem.step(of: parent, title: "Draft", minutes: 2, after: prior, notes: "Pages", createdAt: Fx.mon(15))
        XCTAssertEqual(step.parentId, parent.id)
        XCTAssertEqual(step.prerequisiteStep, prior)
        XCTAssertEqual(step.estimateMinutes, 5)
        XCTAssertEqual([step.due, step.notBefore], [parent.due, parent.notBefore])
        XCTAssertEqual([step.subject, step.category, step.color, step.notes], ["English", CategoryTree.studying, "red", "Pages"])
        XCTAssertEqual(step.topics, ["hamlet"])
        XCTAssertEqual([step.importance, step.difficulty], [5, 3])
        let next = WorkItem.step(of: parent, title: "Edit", minutes: 30, after: step.id, createdAt: Fx.mon(15, 1))
        XCTAssertEqual([next, step].sorted(by: WorkItem.stepOrder).map(\.title), ["Draft", "Edit"])
    }
}

final class TaskIntakeTests: XCTestCase {
    func testDeadlineCandidatesKeepConflictsAndRejectUnsupportedEvidence() {
        let source = TaskSourceLink(board: "board", request: "op-approval", elementIds: ["prompt", "image"],
                                    fileIds: ["file-image"], text: "Due Friday 20 November.")
        let deadlines = TaskIntakeSuggestion.deadlines([
            .init(date: "2026-11-20", quote: "Friday 20 November"),
            .init(date: "2026-11-21T11:00", quote: "Nov 21 at 11", fileId: "file-image"),
            .init(date: "2026-11-22", quote: "unsupported"),
            .init(date: "2026-11-25", quote: "Nov 25", fileId: "other-file"),
            .init(date: "2026-11-31", quote: "Friday 20 November"),
        ], source: source, sentFiles: ["file-image"], calendar: Fx.cal)
        XCTAssertEqual(deadlines.map(\.precision), [.day, .time])
        XCTAssertEqual(deadlines.map(\.date), [Fx.mon(23, 59, plusDays: 4), Fx.mon(11, plusDays: 5)])
        XCTAssertEqual(deadlines.last?.fileId, "file-image")
        XCTAssertTrue(deadlines.allSatisfy { $0.timeZone == Fx.cal.timeZone.identifier && $0.sourceKey == source.key })
    }

    func testRetryPreservesCompletedStepsAndDoesNotDuplicateTask() throws {
        var state = AppState()
        let now = Fx.mon(16)
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 2))
        let source = TaskSourceLink(board: "board", request: "op-create", elementIds: ["rubric"])
        let steps = [TaskApprovalStep(title: "Outline", doneWhen: "Three claims written", minutes: 30),
                     TaskApprovalStep(title: "Draft", doneWhen: "Write each section", minutes: 60)]
        let receipt = try TaskApproval.save(parent, replacing: false, steps: steps, source: source, in: &state, now: now, calendar: Fx.cal)
        let first = state.items[1].id
        XCTAssertEqual(state.items[2].prerequisiteStep, first)
        XCTAssertEqual(state.items[2].sourceLinks, [source])
        state.items[1].isDone = true
        let retry = try TaskApproval.save(parent, replacing: false, steps: steps, source: source, in: &state, now: now, calendar: Fx.cal)
        XCTAssertEqual(retry, receipt)
        XCTAssertEqual(state.items.count, 3)
        let refinement = TaskSourceLink(board: "board", request: "op-refine", elementIds: ["rubric"])
        _ = try TaskApproval.save(state.items[0], replacing: true, steps: steps + [.init(title: "Submit")], source: refinement,
                                  in: &state, now: now, calendar: Fx.cal)
        XCTAssertEqual(state.items.count, 4)
        XCTAssertEqual(state.items[1].id, first)
        XCTAssertTrue(state.items[1].isDone)
        XCTAssertEqual(state.items.last?.prerequisiteStep, state.items[2].id)
    }

    func testApprovedStepsAreOrderedAndReportAnImpossiblePrerequisite() throws {
        let now = Fx.mon(15)
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(19), estimateMinutes: 60)
        var state = AppState()
        try TaskApproval.save(parent, replacing: false, steps: [.init(title: "Outline"), .init(title: "Draft")],
                              in: &state, now: now, calendar: Fx.cal)
        let first = state.items[1].id, next = state.items[2].id
        let fit = Planner.plan(Fx.input(now: now, items: state.items, entries: []))
        XCTAssertEqual(fit.minutes(for: first), 30)
        XCTAssertEqual(fit.minutes(for: next), 30)
        XCTAssertLessThanOrEqual(try XCTUnwrap(fit.study(for: first).last?.end), try XCTUnwrap(fit.study(for: next).first?.start))
        state.items[1].notBefore = parent.due
        let blocked = Planner.plan(Fx.input(now: now, items: state.items, entries: []))
        XCTAssertEqual(blocked.shortfalls[first], 30)
        XCTAssertEqual(blocked.shortfalls[next], 30)
        XCTAssertTrue(blocked.study(for: next).isEmpty)
    }
}
