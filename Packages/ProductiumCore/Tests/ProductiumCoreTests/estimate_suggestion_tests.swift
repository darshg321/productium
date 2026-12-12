import XCTest
@testable import ProductiumCore

final class EstimateSuggestionTests: XCTestCase {
    func record(_ kind: TaskKind, estimate: Int, first: Int? = nil, actual: Int, outcome: TaskRecord.Outcome = .done, day: Int) -> TaskRecord {
        TaskRecord(id: UUID(), title: "\(kind.rawValue) \(day)", kind: kind, category: nil, subject: nil, topics: [], estimate: estimate,
                   originalEstimate: first, actual: actual, putOff: 0, leadDays: 3, createdAt: Fx.day(day - 3), due: Fx.day(day),
                   closedAt: Fx.day(day), outcome: outcome, why: nil, hour: nil)
    }

    func history(_ rs: [TaskRecord]) -> TaskHistory {
        var h = TaskHistory()
        rs.forEach { h.add($0) }
        return h
    }

    func testOnlyWithThreeFinishedOfTheSameKind() {
        let two = history([record(.essay, estimate: 240, actual: 360, day: -9), record(.essay, estimate: 240, actual: 360, day: -5),
                           record(.essay, estimate: 240, actual: 0, outcome: .dropped, day: -4), record(.test, estimate: 60, actual: 90, day: -3)])
        XCTAssertNil(EstimateSuggestion.make(history: two, kind: .essay, likely: 300))
        XCTAssertNil(EstimateSuggestion.make(history: two, kind: .other, likely: 300))
    }

    func testAgainstTheFirstEstimate() throws {
        let h = history([record(.essay, estimate: 300, first: 240, actual: 360, day: -9),
                         record(.essay, estimate: 240, actual: 360, day: -6),
                         record(.essay, estimate: 240, actual: 360, day: -2)])
        let s = try XCTUnwrap(EstimateSuggestion.make(history: h, kind: .essay, likely: 300))
        XCTAssertEqual(s.line, "Your last 3 essays took 1.5× your first estimate.")
        XCTAssertEqual(s.minutes, 450)
        XCTAssertEqual(EstimateSuggestion.make(history: h, kind: .essay, likely: nil)?.minutes, 540, "the kind's default when nothing's entered")
        XCTAssertEqual(EstimateSuggestion.make(history: h, kind: .essay, likely: 47)?.minutes, 70, "rounded to 5 minutes")
    }

    func testAboutRightOffersNothing() throws {
        let h = history((1...4).map { record(.quiz, estimate: 60, actual: 62, day: -$0) })
        let s = try XCTUnwrap(EstimateSuggestion.make(history: h, kind: .quiz, likely: 60))
        XCTAssertEqual(s.line, "Your last 4 quizzes took about what you first estimated.")
        XCTAssertNil(s.minutes)
    }

    func testTheTaskBeingEditedIsLeftOut() {
        let mine = record(.essay, estimate: 240, actual: 360, day: -1)
        let h = history([record(.essay, estimate: 240, actual: 360, day: -9), record(.essay, estimate: 240, actual: 360, day: -6), mine])
        XCTAssertNil(EstimateSuggestion.make(history: h, kind: .essay, likely: 240, excluding: mine.id))
    }
}
