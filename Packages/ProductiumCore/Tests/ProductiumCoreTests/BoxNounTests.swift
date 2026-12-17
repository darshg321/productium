import XCTest
@testable import ProductiumCore

/// v1.2 C3 / E3 / I2: categories, places and goals through the box, with Undo.
final class BoxNounTests: XCTestCase {
    let cal = Fx.cal

    func testGoalAddChangeRemoveAndContext() {
        var s = BoxState(entries: Fx.timetable)
        let r = BoxApplier.apply([BoxOp(.goal, .add, BoxFields(category: "Work › Studying", target: 600, period: "week"))], to: &s, now: Fx.mon(9), calendar: cal)
        XCTAssertEqual(r.lines, ["Goal: Studying at least 10 hr a week"])
        XCTAssertEqual(s.goals.first?.measure, .category(CategoryTree.studying))
        let ctx = BoxContext.make(BoxContextInput(now: Fx.mon(9), calendar: cal, state: s))
        XCTAssertTrue(ctx.contains("Goals: \(s.goals[0].ref) Studying · 0 min of 10 hr (week)"), ctx)
        _ = BoxApplier.apply([BoxOp(.goal, .add, BoxFields(category: "unproductive", target: 60, atMost: true))], to: &s, now: Fx.mon(9), calendar: cal)
        XCTAssertEqual(s.goals.last?.measure, .group(.unproductive))
        let ch = BoxApplier.apply([BoxOp(.goal, .change, ref: s.goals[0].ref, BoxFields(target: 480))], to: &s, now: Fx.mon(9), calendar: cal)
        XCTAssertEqual(s.goals[0].target, 480)
        BoxApplier.undo(ch, in: &s)
        XCTAssertEqual(s.goals[0].target, 600)
        _ = BoxApplier.apply([BoxOp(.goal, .remove, ref: s.goals[0].ref)], to: &s, now: Fx.mon(9), calendar: cal)
        XCTAssertEqual(s.goals.count, 1)
        XCTAssertEqual(BoxApplier.apply([BoxOp(.goal, .add, BoxFields(category: "tasks", target: 3))], to: &s, now: Fx.mon(9), calendar: cal).lines,
                       ["Goal: Tasks done at least 3 a day"])
    }

    func testTheContextSendsEachSeriesOnceAndThePlanAsBudgets() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 3), estimateMinutes: 180)
        let input = Fx.input(now: Fx.mon(9), items: [essay], routines: Routine.defaults)
        let plan = Planner.plan(input)
        var skipped = Fx.timetable
        skipped[1].marks[DayKeys.key(Fx.mon(12, plusDays: 2), cal)] = .skipped
        var s = BoxState(entries: skipped, items: [essay])
        s.planned = PlanEntries.from(plan, now: Fx.mon(9), calendar: cal)
        var c = BoxContextInput(now: Fx.mon(9), calendar: cal, state: s)
        c.plan = plan
        c.mood = MoodEntry(at: Fx.mon(8, 50), mood: 2, energy: 3)
        c.next = NextActions.make(plan: plan, items: [essay], entries: skipped, running: nil, now: Fx.mon(9), calendar: cal).first
        c.standing = "Still on pace"
        let ctx = BoxContext.make(c)
        XCTAssertEqual(ctx.components(separatedBy: "\"School\"").count - 1, 1, "the series, once")
        XCTAssertEqual(ctx.components(separatedBy: "–15:00 School").count - 1, 0, "not again on each of nine days")
        XCTAssertTrue(ctx.contains("Soccer practice [skipped]"), "a day that differs from its series is still listed")
        XCTAssertTrue(ctx.contains("Mood today: 2/5, energy 3/5 at 08:50"))
        XCTAssertTrue(ctx.contains("today: share \(plan.days![0].share)m, done 0m"), ctx)
        XCTAssertTrue(ctx.contains("\(Ref.task(essay.id)) \"Essay\" "))
        XCTAssertTrue(ctx.contains("Standing: Still on pace"))
        XCTAssertTrue(ctx.contains("Next: \"Essay\""))
        let planned = ctx.components(separatedBy: "[planned]").count - 1
        XCTAssertGreaterThan(planned, 0)
        XCTAssertLessThan(planned, 14, "routines planned past tomorrow add nothing")
    }

    func testThisIsTheLibrary() {
        var s = BoxState()
        let none = BoxApplier.apply([BoxOp(.place, .add, BoxFields(title: "Library"))], to: &s, now: Fx.mon(16), calendar: cal)
        XCTAssertEqual(none.problems.count, 1, "no location: says so")
        s.here = PlaceVisit(latitude: 49.26, longitude: -123.25, arrival: Fx.mon(15, 30))
        let r = BoxApplier.apply([BoxOp(.place, .add, BoxFields(title: "Library"))], to: &s, now: Fx.mon(16), calendar: cal)
        XCTAssertEqual(r.lines, ["Named this place Library"])
        XCTAssertEqual(s.places.place(for: s.here!)?.title, "Library")
        let ctx = BoxContext.make(BoxContextInput(now: Fx.mon(16), calendar: cal, state: s))
        XCTAssertTrue(ctx.contains("Library (here)"))
        let ref = s.places.places[0].ref
        _ = BoxApplier.apply([BoxOp(.place, .change, ref: ref, BoxFields(title: "Koerner Library"))], to: &s, now: Fx.mon(16), calendar: cal)
        XCTAssertEqual(s.places.places[0].name, "Koerner Library")
        let gone = BoxApplier.apply([BoxOp(.place, .remove, ref: ref)], to: &s, now: Fx.mon(16), calendar: cal)
        XCTAssertTrue(s.places.places.isEmpty)
        BoxApplier.undo(gone, in: &s)
        XCTAssertEqual(s.places.places.count, 1)
    }

    func testPutVolleyballUnderExtracurricularAndMerge() {
        var s = BoxState()
        s.categories.add("Volleyball", under: CategoryTree.free)
        s.categories.add("Vball", under: CategoryTree.free)
        s.entries = [Entry(title: "vball", start: Fx.mon(16), end: Fx.mon(17), category: "free.vball", source: .you)]
        let r = BoxApplier.apply([BoxOp(.category, .change, ref: "free.volleyball", BoxFields(category: CategoryTree.extracurricular)),
                                  BoxOp(.category, .remove, ref: "free.vball", BoxFields(category: "free.volleyball"))],
                                 to: &s, now: Fx.mon(18), calendar: cal)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.categories.pathText("free.volleyball"), "Work › Extracurricular › Volleyball")
        XCTAssertTrue(s.categories.node("free.volleyball")!.yours, "the taxonomy pass leaves it alone now")
        XCTAssertEqual(s.entries[0].category, "free.volleyball", "no time lost in the merge")
        XCTAssertNil(s.categories.node("free.vball"))
        XCTAssertEqual(BoxApplier.apply([BoxOp(.category, .remove, ref: CategoryTree.scrolling)], to: &s, now: Fx.mon(18), calendar: cal).problems.count, 1)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.entries[0].category, "free.vball")
        XCTAssertNotNil(s.categories.node("free.vball"))
    }

    func testTrackRecordIsInTheContext() {
        var c = BoxContextInput(now: Fx.mon(9), calendar: cal, state: BoxState())
        c.trackRecord = ["reading: dropped 4 of 5"]
        XCTAssertTrue(BoxContext.make(c).contains("Track record: reading: dropped 4 of 5"))
    }
}

final class BoxFixTests: XCTestCase {
    func testStartedAtCorrectsAPastEntryButMovesAFutureOne() {
        let cal = Fx.cal
        var s = BoxState()
        let past = Entry(title: "Volleyball", start: Fx.mon(15), end: Fx.mon(17), category: CategoryTree.extracurricular, source: .you, createdAt: Fx.mon(17))
        let later = Entry(title: "Study", start: Fx.mon(19), end: Fx.mon(20), category: CategoryTree.studying, source: .you, createdAt: Fx.mon(12))
        s.entries = [past, later]
        _ = BoxApplier.apply([BoxOp(.entry, .change, ref: EntryRef.entry(past.id), BoxFields(start: "15:30")),
                          BoxOp(.entry, .change, ref: EntryRef.entry(later.id), BoxFields(start: "19:30"))], to: &s, now: Fx.mon(18), calendar: cal)
        XCTAssertEqual(s.entries.first { $0.title == "Volleyball" }?.end, Fx.mon(17))
        XCTAssertEqual(s.entries.first { $0.title == "Study" }?.end, Fx.mon(20, 30))
    }

    func testTimesWrittenAsTextDecode() throws {
        let l = try JSONDecoder().decode(PlannerLimits.self, from: Data(#"{"noStudyAfter":"22:00","wake":{"hour":7,"minute":5}}"#.utf8))
        XCTAssertEqual(l.noStudyAfter, TimeOfDay(22))
        XCTAssertEqual(l.wake, TimeOfDay(7, 5))
    }
}
