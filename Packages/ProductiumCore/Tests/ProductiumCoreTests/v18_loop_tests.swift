import XCTest
@testable import ProductiumCore

final class V18NextActionTests: XCTestCase {
    func testOneRecommendationWithAReasonAndAtMostTwoAlternates() {
        let items = (0..<4).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, plusDays: 1 + $0), estimateMinutes: 45) }
        let now = Fx.mon(15, 30)
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let next = NextActions.make(plan: plan, items: items, entries: [], running: nil, now: now, calendar: Fx.cal)
        XCTAssertLessThanOrEqual(next.count, 3)
        XCTAssertFalse(try XCTUnwrap(next.first).reason.isEmpty)
        let skipped = NextActions.make(plan: plan, items: items, entries: [], running: nil, skipped: [next[0].itemId], now: now, calendar: Fx.cal)
        XCTAssertNotEqual(skipped.first?.itemId, next[0].itemId, "Not Now moves to the next one without changing the plan")
    }

    func testUnfinishedWorkFromEarlierTodayIsContinue() {
        let a = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let b = WorkItem(title: "Math", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 45)
        let worked = Entry(title: "Essay", start: Fx.mon(16), end: Fx.mon(16, 40), category: CategoryTree.studying, taskId: a.id,
                           source: .you, createdAt: Fx.mon(16, 40))
        let now = Fx.mon(17)
        var input = Fx.input(now: now, items: [a, b])
        input.entries.append(worked)
        let plan = Planner.plan(input)
        let next = NextActions.make(plan: plan, items: [a, b], entries: [worked], running: nil, now: now, calendar: Fx.cal)
        XCTAssertTrue(next.contains { $0.itemId == a.id && $0.kind == .resume })
    }
}

final class V18MixedHomeTests: XCTestCase {
    func entry(_ title: String, _ h: Int, _ m: Int, _ minutes: Int, _ category: CategoryID, source: EntrySource = .you, note: String? = nil) -> Entry {
        Entry(title: title, start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(minutes) * 60), category: category,
              note: note, source: source, createdAt: Fx.mon(h, m))
    }

    func slices(_ es: [Entry]) -> [LogSlice] {
        TimeLog.past(es, in: DateInterval(start: Fx.mon(15), end: Fx.mon(19)), now: Fx.mon(19), calendar: Fx.cal)
    }

    func testShortThingsAfterGettingHomeAreOneStretchButALongOneStaysSeparate() {
        let home = entry("Commute", 15, 0, 20, CategoryTree.travel, source: .sensor, note: "From school")
        let es = [home, entry("Snack", 15, 20, 10, CategoryTree.meals), entry("Texting", 15, 30, 8, CategoryTree.messaging),
                  entry("Shower", 15, 40, 20, "essentials.shower"), entry("Math", 16, 0, 60, CategoryTree.studying)]
        let s = slices(es)
        XCTAssertEqual(s.filter { $0.category == CategoryTree.homeTime }.map(\.minutes), [18])
        XCTAssertTrue(s.contains { $0.entry?.title == "Shower" && $0.minutes == 20 }, "15+ minutes stays its own")
    }

    func testOnlyAnArrivalLeavesTheTimeUnknown() {
        let s = slices([entry("Commute", 15, 0, 20, CategoryTree.travel, source: .sensor, note: "From school"),
                        entry("Math", 17, 0, 60, CategoryTree.studying)])
        XCTAssertFalse(s.contains { $0.category == CategoryTree.homeTime })
        XCTAssertTrue(s.contains { $0.entry == nil && $0.minutes >= 90 })
    }

    func testGettingHomeFromALocationVisitCounts() {
        var state = AppState()
        state.places = [SavedPlace(id: "home", name: "Home", latitude: 43.7, longitude: -79.4)]
        state.trace.add(PlaceVisit(latitude: 43.75, longitude: -79.3, arrival: Fx.mon(8), departure: Fx.mon(14, 50)))
        state.trace.add(PlaceVisit(latitude: 43.7, longitude: -79.4, arrival: Fx.mon(15, 15)))
        state.entries = [entry("Snack", 15, 20, 10, CategoryTree.meals), entry("Texting", 15, 30, 8, CategoryTree.messaging),
                         entry("Math", 16, 0, 60, CategoryTree.studying)]
        let range = DateInterval(start: Fx.mon(15), end: Fx.mon(19))
        let s = state.past(in: range, now: Fx.mon(19), calendar: Fx.cal)
        XCTAssertEqual(s.filter { $0.category == CategoryTree.homeTime }.map(\.minutes), [18])
        XCTAssertFalse(slices(state.entries).contains { $0.category == CategoryTree.homeTime }, "no arrival, no stretch")
    }

    func testOneStaySplitInTwoIsOneArrival() {
        var trace = LocationTrace()
        let home = SavedPlace(id: "home", name: "Home", latitude: 43.7, longitude: -79.4)
        trace.add(PlaceVisit(latitude: 43.7, longitude: -79.4, arrival: Fx.mon(15), departure: Fx.mon(16)))
        trace.add(PlaceVisit(latitude: 43.7, longitude: -79.4, arrival: Fx.mon(16, 5)))
        let arrivals = trace.homeArrivals(home: home, book: PlaceBook(), in: DateInterval(start: Fx.mon(0), end: Fx.mon(23)))
        XCTAssertEqual(arrivals, [Fx.mon(15)])
    }
}

final class V18ActivityMergeTests: XCTestCase {
    func testSimilarNamesAreSuggestedAndAMergeCanBeUndone() {
        var grid = QuickStarts()
        let a = QuickStart(title: "Math HW", category: CategoryTree.studying, createdAt: Fx.mon(8))
        let b = QuickStart(title: "Math homework", category: CategoryTree.studying, createdAt: Fx.mon(8))
        let c = QuickStart(title: "Music", category: CategoryTree.free, createdAt: Fx.mon(8))
        grid.buttons = [a, b, c]
        let s = ActivityIdentity.suggestions(grid, entries: [])
        XCTAssertEqual(s.count, 1)
        let merge = s[0]
        XCTAssertTrue(ActivityIdentity.merge(merge.from.id, into: merge.into.id, in: &grid, at: Fx.mon(9)))
        XCTAssertEqual(grid.button(for: merge.from.title)?.id, merge.into.id)
        ActivityIdentity.undo(try! XCTUnwrap(grid.merges?.last), in: &grid)
        XCTAssertEqual(grid.button(for: merge.from.title)?.id, merge.from.id)
        ActivityIdentity.keepApart(merge, in: &grid)
        XCTAssertTrue(ActivityIdentity.suggestions(grid, entries: []).isEmpty)
    }

    func testLocalCommandsNeedAnExactName() {
        var grid = QuickStarts()
        grid.buttons = [QuickStart(title: "Reading", category: CategoryTree.free, createdAt: Fx.mon(8))]
        XCTAssertEqual(LocalCommand.parse("start reading", grid: grid, running: nil), .start(grid.buttons[0]))
        XCTAssertNil(LocalCommand.parse("start reading chapter 3", grid: grid, running: nil))
        XCTAssertNil(LocalCommand.parse("stop", grid: grid, running: nil))
        XCTAssertNil(LocalCommand.parse("I read for an hour", grid: grid, running: nil))
    }
}

final class V18ProgressTests: XCTestCase {
    func testFinishedStepsCountInAnyOrderTowardPermanentMilestones() {
        var items = (0..<6).map { WorkItem(title: "Step \($0)", kind: .assignment, due: Fx.mon(23, plusDays: 3)) }
        for i in [4, 1, 2] { items[i].isDone = true; items[i].doneAt = Fx.mon(18) }
        let p = StepProgress.make(items: items, history: TaskHistory(), now: Fx.mon(20), calendar: Fx.cal)
        XCTAssertEqual(p.total, 3)
        XCTAssertEqual(p.thisWeek, 3)
        XCTAssertEqual(p.milestone, 5)
        XCTAssertEqual(p.toNext, 2)
    }
}

final class V18RefinementTests: XCTestCase {
    func testAProposalOnlyChangesStepsAsTheyWere() throws {
        var state = AppState()
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 4))
        try TaskApproval.save(parent, replacing: false, steps: [.init(title: "Outline", minutes: 30), .init(title: "Draft", minutes: 60)],
                              in: &state, now: Fx.mon(15), calendar: Fx.cal)
        XCTAssertTrue(TaskRefinements.request(&state.items[0], items: state.items, now: Fx.mon(15)))
        var r = try XCTUnwrap(state.items[0].refinement)
        let json = #"{"changes":[{"step":1,"minutes":45,"low":30,"high":60,"why":"Outlines took longer"},{"step":2,"minutes":120,"low":90,"high":150,"why":"x"}],"added":[{"title":"Submit","doneWhen":"Uploaded","minutes":10,"afterStep":2}],"note":"Drafting runs long."}"#
        let reply = try JSONDecoder().decode(RefinementReply.self, from: Data(json.utf8))
        TaskRefinements.read(reply, into: &r, parent: state.items[0], items: state.items, now: Fx.mon(16))
        state.items[0].refinement = r
        state.items[2].reviseEstimate(90)
        XCTAssertEqual(TaskRefinements.apply(parent.id, in: &state, now: Fx.mon(17)), 2, "the edited draft step is left alone")
        XCTAssertEqual(state.items[1].estimateMinutes, 45)
        XCTAssertEqual(state.items[2].estimateMinutes, 90)
        XCTAssertEqual(state.items.last?.title, "Submit")
        XCTAssertEqual(state.items.last?.prerequisiteStep, state.items[2].id)
        XCTAssertEqual(state.items[0].due, parent.due)
    }
}

final class V18WeekReviewTests: XCTestCase {
    func testLastMinuteWorkIsTheFindingWithItsSample() {
        let now = Fx.mon(9, plusDays: 7)
        var records: [TaskRecord] = []
        var entries: [Entry] = []
        for d in 0..<3 {
            let item = WorkItem(title: "HW \(d)", kind: .assignment, due: Fx.mon(23, plusDays: d + 1), createdAt: Fx.mon(8))
            entries.append(Entry(title: item.title, start: Fx.mon(20, plusDays: d + 1), end: Fx.mon(22, plusDays: d + 1),
                                 category: CategoryTree.studying, taskId: item.id, source: .you, createdAt: Fx.mon(22, plusDays: d + 1)))
            var done = item
            done.isDone = true
            records.append(TaskHistory.record(done, cleared: false, entries: entries, now: Fx.mon(22, 30, plusDays: d + 1), calendar: Fx.cal))
        }
        var history = TaskHistory()
        records.forEach { history.add($0) }
        let x = WeekReview.Input(now: now, calendar: Fx.cal, entries: entries, items: [], history: history, moods: [],
                                 tree: CategoryTree(), dayWork: { _ in 120 }, dayUntracked: { _ in 0 }, trackedSince: Fx.mon(0, plusDays: -14),
                                 experiment: nil)
        let s = WeekReview.make(x)
        XCTAssertEqual(s.finding.kind, .lastMinute)
        XCTAssertEqual(s.finding.evidence, "3 tasks")
        XCTAssertNotNil(s.suggestion)
        XCTAssertEqual(s.workMinutes, 840)
    }

    func testThinDataSaysSo() {
        let x = WeekReview.Input(now: Fx.mon(9), calendar: Fx.cal, entries: [], items: [], history: TaskHistory(), moods: [],
                                 tree: CategoryTree(), dayWork: { _ in 0 }, dayUntracked: { _ in 0 }, trackedSince: nil, experiment: nil)
        XCTAssertEqual(WeekReview.make(x).finding.kind, .thin)
    }
}

final class V18BeliefTests: XCTestCase {
    func testPinnedBeliefsKeepYourValueAndUndoGoesBack() {
        var b = Beliefs()
        let id = "study.schoolDayCapacity"
        CapacityLearner.set(&b, id, observed: 60, n: 15, bounds: 30...600, evidence: "x", now: Fx.mon(9))
        let learned = b.value(id)
        XCTAssertLessThan(learned, 180)
        b.undoLearning(id, now: Fx.mon(10))
        XCTAssertEqual(b.value(id), 180)
        CapacityLearner.set(&b, id, observed: 60, n: 15, bounds: 30...600, evidence: "x", now: Fx.mon(11))
        XCTAssertEqual(b.value(id), 180, "undo pins it")
        b.unpin(id)
        XCTAssertEqual(b.value(id), learned)
    }
}
