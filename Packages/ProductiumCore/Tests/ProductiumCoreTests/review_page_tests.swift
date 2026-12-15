import XCTest
@testable import ProductiumCore

/// v2.0 §5.8: Review, one page, three questions.
final class ReviewPageTests: XCTestCase {
    let cal = Fx.cal

    func testThePageAnswersPaceWhereTimeWentAndWhatWeLearned() {
        var state = AppState()
        let math = state.categories.add("Math", under: CategoryTree.studying)!, mathClass = state.categories.add("Math", under: CategoryTree.school)!
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 3), estimateMinutes: 180)
        var asic = WorkItem(title: "asic", kind: .project, due: Fx.mon(23, plusDays: 9))
        asic.openEnded = true
        var side = WorkItem(title: "Robot arm", kind: .project, due: WorkItem.noDue)
        side.undated = true
        state.items = [essay, asic, side]
        state.entries = [
            Entry(title: "Math", start: Fx.mon(9), end: Fx.mon(10), category: mathClass.id, source: .calendar),
            Fx.told("Sleep", Fx.mon(0), Fx.mon(7), CategoryTree.sleep),
            Fx.told("Math homework", math.id, 16, minutes: 40),
            Fx.told("Essay", Fx.mon(17), Fx.mon(18), CategoryTree.projects, task: essay.id),
            Fx.told("asic", Fx.mon(18), Fx.mon(18, 30), CategoryTree.projects, task: asic.id),
            Fx.told("Robot arm", Fx.mon(19), Fx.mon(19, 20), CategoryTree.projects, task: side.id),
            Fx.told("Scrolling", CategoryTree.scrolling, 20, minutes: 25),
            Fx.told("Math homework", math.id, day: -7, 16, minutes: 90),
        ]
        TimeLog.leaveUnlabelled(DateInterval(start: Fx.mon(21), end: Fx.mon(21, 30)), now: Fx.mon(22), entries: &state.entries, calendar: cal)
        state.moods = [MoodEntry(at: Fx.mon(21), mood: 4)]
        state.findings = [ReviewFinding(at: Fx.mon(9), text: "Long sessions get dropped.", evidence: ["Tue: stopped at 20 of 50"],
                                        change: .insight(.knob(key: "planner.maxBlockMinutes", to: 45)))]
        let now = Fx.mon(22)
        state.plan = Planner.plan(Fx.input(now: now, items: state.items, entries: state.entries, categories: state.categories, horizon: 14))
        Levels.refresh(&state.ledger, entries: state.entries, items: state.items, goals: [], tiles: QuickStarts(), tree: state.categories,
                       since: Fx.mon(0, plusDays: -7), now: now, calendar: cal)
        let page = ReviewPages.make(state: state, now: now, calendar: cal)

        XCTAssertEqual(page.load.count, 14, "the next 14 days of load against the budget")
        XCTAssertEqual(page.runways.map(\.title), ["Essay", "asic"], "each deadline's runway; open work has none")
        XCTAssertEqual(page.runways[0].line, "2 hr left · 3 days left")
        XCTAssertEqual(page.runways[1].line, "30 min in · 9 days left", "an open-ended task shows hours put in, not a percentage")

        func minutes(_ g: DayGroup) -> Int { page.groups.first { $0.group == g }!.minutes }
        XCTAssertEqual(minutes(.work), 40 + 60 + 30 + 20)
        XCTAssertEqual(minutes(.fixed), 60)
        XCTAssertEqual(minutes(.sleep), 420)
        XCTAssertEqual(minutes(.unproductive), 25)
        XCTAssertEqual(page.groups.first { $0.group == .work }?.previous, 90, "last week beside it")
        XCTAssertEqual(page.courses, [CourseRow(name: "Math", classMinutes: 60, studyMinutes: 40)], "each course on its own row")
        XCTAssertEqual(page.previousCourses.first?.studyMinutes, 90)
        XCTAssertEqual(page.required, 90, "required against open work")
        XCTAssertEqual(page.open, 20)
        XCTAssertEqual(page.tally.unlabelled, 30)
        XCTAssertGreaterThan(page.tally.open, 0, "still-open time is shown, not hidden")
        XCTAssertEqual(page.weeks.count, 2)
        XCTAssertEqual(page.weeks.last?.work, 150)
        XCTAssertEqual(page.weeks.last?.sleep, 420)
        XCTAssertEqual(page.weeks.last?.mood, 4)
        XCTAssertEqual(page.findings.count, 1)
        XCTAssertNil(ReviewFindings.apply(page.findings[0].id, in: &state, now: now))
        XCTAssertTrue(ReviewPages.make(state: state, now: now, calendar: cal).findings.isEmpty, "applied: it leaves the page")
    }
}
