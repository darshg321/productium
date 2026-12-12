import XCTest
@testable import ProductiumCore

final class InsightInputTests: XCTestCase {
    func testTheStateFillsWhatTheAppDoesNotCompute() {
        var s = AppState()
        s.goals = [Goal(title: "Read", measure: .category(CategoryTree.free), period: .week, target: 180, origin: .ai, createdAt: Fx.mon(8)),
                   Goal(title: "Gym", measure: .tasksDone, period: .week, target: 2, createdAt: Fx.mon(8))]
        s.entries = Fx.timetable
        s.inference.answers = (0..<10).map { .init(id: "q\($0)", kind: .walk, answer: "Yes", at: Fx.mon(9)) }
        let x = InsightInput.make(state: s, trigger: .asked, question: "Why?", aboutMe: .empty, routines: [], deferrals: [],
                                  days: [], summary: nil, metrics: "m", goals: ["Gym 1/2"], now: Fx.mon(20), calendar: Fx.cal)
        XCTAssertEqual(x.trigger, .asked)
        XCTAssertEqual(x.question, "Why?")
        XCTAssertEqual(x.metrics, "m")
        XCTAssertEqual(x.goals, ["Gym 1/2"])
        XCTAssertEqual(x.goalList.map(\.title), ["Read"])
        XCTAssertEqual(x.entries, s.entries)
        XCTAssertEqual(x.answers.count, 8)
        XCTAssertTrue(x.answers[0].hasPrefix("Yes (walk, "))
    }
}
