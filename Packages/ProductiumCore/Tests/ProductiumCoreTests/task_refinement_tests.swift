import XCTest
@testable import ProductiumCore

final class RefinementTests: XCTestCase {
    func testAProposalOnlyChangesStepsAsTheyWere() throws {
        var state = AppState()
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 4))
        try TaskApproval.save(parent, replacing: false, steps: [.init(title: "Outline", minutes: 30), .init(title: "Draft", minutes: 60)],
                              in: &state, now: Fx.mon(15), calendar: Fx.cal)
        XCTAssertTrue(TaskRefinements.request(&state.items[0], items: state.items, now: Fx.mon(15)))
        var r = try XCTUnwrap(state.items[0].refinement)
        let json = #"{"changes":[{"step":1,"minutes":45,"low":30,"high":60,"why":"Outlines took longer"},{"step":2,"minutes":120,"low":90,"high":150,"why":"x"}],"added":[{"title":"Submit","doneWhen":"Uploaded","minutes":10,"afterStep":2}],"note":"Drafting runs long."}"#
        let reply = try JSONDecoder().decode(RefinementReply.self, from: Data(json.utf8))
        let asked = TaskRefinements.numbered(state.items[0], items: state.items).map(\.id)
        TaskRefinements.read(reply, into: &r, asked: asked, items: state.items, now: Fx.mon(16))
        state.items[0].refinement = r
        state.items[2].reviseEstimate(90)
        XCTAssertEqual(TaskRefinements.apply(parent.id, in: &state, now: Fx.mon(17)), 2, "the edited draft step is left alone")
        XCTAssertEqual(state.items[1].estimateMinutes, 45)
        XCTAssertEqual(state.items[2].estimateMinutes, 90)
        XCTAssertEqual(state.items.last?.title, "Submit")
        XCTAssertEqual(state.items.last?.prerequisiteStep, state.items[2].id)
        XCTAssertEqual(state.items[0].due, parent.due)
    }

    func testAnAddedStepGoesLastAndInheritsTheParent() throws {
        var state = AppState()
        var parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 4), topics: ["hamlet"])
        parent.notBefore = Fx.mon(8, plusDays: 1)
        try TaskApproval.save(parent, replacing: false, steps: [.init(title: "Outline", minutes: 30), .init(title: "Draft", minutes: 60)],
                              in: &state, now: Fx.mon(15), calendar: Fx.cal)
        XCTAssertTrue(TaskRefinements.request(&state.items[0], items: state.items, now: Fx.mon(15)))
        var r = try XCTUnwrap(state.items[0].refinement)
        let json = #"{"changes":[],"added":[{"title":"Submit","doneWhen":"","minutes":10}],"note":""}"#
        let asked = TaskRefinements.numbered(state.items[0], items: state.items).map(\.id)
        TaskRefinements.read(try JSONDecoder().decode(RefinementReply.self, from: Data(json.utf8)), into: &r, asked: asked,
                             items: state.items, now: Fx.mon(16))
        state.items[0].refinement = r
        XCTAssertEqual(TaskRefinements.apply(parent.id, in: &state, now: Fx.mon(17)), 1)
        let steps = TaskRefinements.steps(of: parent, in: state.items)
        XCTAssertEqual(steps.map(\.title), ["Outline", "Draft", "Submit"])
        XCTAssertEqual(steps[2].prerequisiteStep, steps[1].id)
        XCTAssertEqual(steps[2].notBefore, parent.notBefore)
        XCTAssertEqual(steps[2].topics, ["hamlet"])
        XCTAssertNil(steps[2].notes)
    }

    func testStepNumbersStayWithTheStepsAskedAbout() throws {
        var state = AppState()
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 4))
        try TaskApproval.save(parent, replacing: false, steps: [.init(title: "Outline", minutes: 30), .init(title: "Draft", minutes: 60)],
                              in: &state, now: Fx.mon(15), calendar: Fx.cal)
        XCTAssertTrue(TaskRefinements.request(&state.items[0], items: state.items, now: Fx.mon(15)))
        let asked = TaskRefinements.numbered(state.items[0], items: state.items).map(\.id)
        state.items[1].isDone = true
        var r = try XCTUnwrap(state.items[0].refinement)
        let json = #"{"changes":[{"step":2,"minutes":120,"low":90,"high":150,"why":"x"}],"added":[],"note":""}"#
        TaskRefinements.read(try JSONDecoder().decode(RefinementReply.self, from: Data(json.utf8)), into: &r, asked: asked,
                             items: state.items, now: Fx.mon(16))
        XCTAssertEqual(r.changes?.map(\.stepId), [state.items[2].id], "step 2 is still Draft after Outline was finished")
    }
}
