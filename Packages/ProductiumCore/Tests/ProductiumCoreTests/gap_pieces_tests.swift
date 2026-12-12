import XCTest
@testable import ProductiumCore

final class GapPiecesTests: XCTestCase {
    let cal = Fx.cal
    var gap: DateInterval { DateInterval(start: Fx.mon(16), end: Fx.mon(18)) }

    func testDividersCutTheGapToTheMinute() {
        let pieces = GapPieces.cut(gap, at: [Fx.mon(17, 10).addingTimeInterval(20), Fx.mon(16, 20), Fx.mon(16, 20, plusDays: 1)])
        XCTAssertEqual(pieces.map(\.minutes), [20, 50, 50])
        let more = GapPieces.divide(pieces, at: Fx.mon(17, 40))
        XCTAssertEqual(more.map(\.minutes), [20, 50, 30, 20])
        let moved = GapPieces.move(more, divider: 1, to: Fx.mon(16, 5))
        XCTAssertEqual(moved.map(\.minutes), [5, 65, 30, 20])
        XCTAssertEqual(GapPieces.move(more, divider: 1, to: Fx.mon(12)).map(\.minutes), [1, 69, 30, 20], "never past its neighbour")
    }

    func testTypedWordsCutTheGapInOrder() {
        let p = GapPieces.typed("shower 20, dinner 30, then asic", in: gap)
        XCTAssertEqual(p.map(\.title), ["Shower", "Dinner", "Asic"])
        XCTAssertEqual(p.map(\.minutes), [20, 30, 70], "the untimed one takes the rest")
        let q = GapPieces.typed("20 min shower then dinner for 1.5h", in: gap)
        XCTAssertEqual(q.map(\.minutes), [20, 90, 10])
        XCTAssertEqual(q.map(\.title), ["Shower", "Dinner", nil], "what nobody claimed stays open")
        XCTAssertEqual(GapPieces.typed("reading 3h", in: gap).map(\.minutes), [120], "clipped to the gap")
        XCTAssertTrue(GapPieces.typed("  ", in: gap).isEmpty)
    }

    func testGuessIsTheUsualAtThatHourAndNeverATaskOrSleep() {
        var entries = (1...4).map { Fx.told("Dinner", CategoryTree.meals, day: -$0, 17, 0, minutes: 40) }
        entries += (1...5).map { Fx.told("Essay", CategoryTree.studying, day: -$0, 16, 0, minutes: 50) }.map { e in
            var e = e; e.taskId = UUID(); return e
        }
        let pieces = GapPieces.guessed(GapPieces.cut(gap, at: [Fx.mon(17)]), entries: entries, tree: CategoryTree(), calendar: cal)
        XCTAssertNil(pieces[0].guess, "task work isn't guessed")
        XCTAssertEqual(pieces[1].guess, GapGuess(title: "Dinner", category: CategoryTree.meals, why: .usual))
        let two = GapPieces.guessed(GapPieces.cut(gap, at: [Fx.mon(17)]), entries: Array(entries.prefix(2)), tree: CategoryTree(), calendar: cal)
        XCTAssertNil(two[1].guess, "two days isn't a habit")
    }

    func testAnsweredPiecesBecomeEntriesAndTheRestStaysAGap() {
        var pieces = GapPieces.typed("shower 20, dinner 30", in: gap)
        pieces[2].unlabelled = false
        var entries: [Entry] = []
        GapPieces.apply(pieces, entries: &entries, now: Fx.mon(19), calendar: cal) { _ in CategoryTree.essentials }
        XCTAssertEqual(entries.map(\.title), ["Shower", "Dinner"])
        XCTAssertTrue(entries.allSatisfy { !$0.saidAhead && $0.source == .you })
        var closing = CloseDay.make(Fx.mon(12), log: .init(entries: entries, book: DayRuleBook()), now: Fx.mon(19), calendar: cal)
        XCTAssertEqual(closing.gaps.map { Int($0.duration / 60) }, [16 * 60, 130], "the unanswered piece is still part of the gap")
        XCTAssertEqual(CloseDay.leaveRest(Fx.mon(12), entries: &entries, book: DayRuleBook(), now: Fx.mon(19), calendar: cal), 2)
        closing = CloseDay.make(Fx.mon(12), log: .init(entries: entries, book: DayRuleBook()), now: Fx.mon(19), calendar: cal)
        XCTAssertTrue(closing.canClose)
        XCTAssertEqual(closing.tally, TimeLog.Tally(tracked: 50, unlabelled: 19 * 60 - 50, open: 0))
    }

    func testTheStreakCountsClosedDays() {
        let closed: Set<DayKey> = ["2026-11-13", "2026-11-14", "2026-11-15"]
        XCTAssertEqual(CloseDay.streak(closed: closed, today: Fx.mon(12), calendar: cal), 3, "today still open doesn't break it")
        XCTAssertEqual(CloseDay.streak(closed: closed.union(["2026-11-16"]), today: Fx.mon(22), calendar: cal), 4)
        XCTAssertEqual(CloseDay.streak(closed: ["2026-11-13", "2026-11-15"], today: Fx.mon(12), calendar: cal), 1)
        XCTAssertEqual(CloseDay.streak(closed: ["2026-11-13", "2026-11-15"], frozen: ["2026-11-14"], today: Fx.mon(12), calendar: cal), 2,
                       "a freeze holds the streak without counting")
    }
}
