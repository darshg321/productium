import XCTest
@testable import ProductiumCore

final class V174Tests: XCTestCase {
    let cal = Fx.cal

    // MARK: A. Sleep you correct is the night the plan uses

    func testRetimingASensorNightMakesItYoursAndARereadKeepsIt() throws {
        let night = Entry(id: Entry.sensorId("sleep|\(DayKeys.key(Fx.mon(0), cal))"), title: "Sleep", start: Fx.mon(0, 46),
                          end: Fx.mon(3, 50), category: CategoryTree.sleep, source: .sensor, createdAt: Fx.mon(3, 50))
        var bs = BoxState(entries: [night])
        let r = BoxApplier.apply([BoxOp(.entry, .change, ref: EntryRef.entry(night.id), BoxFields(end: "09:24"))], to: &bs,
                                 now: Fx.mon(12), calendar: cal, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        let edited = try XCTUnwrap(bs.entries.first { $0.id == night.id })
        XCTAssertEqual(edited.source, .you)
        XCTAssertEqual(edited.end, Fx.mon(9, 24))

        let yours = SleepEstimator.yours(bs.entries, calendar: cal, now: Fx.mon(12))
        let measured = HealthDay(day: Fx.mon(0), sleepMinutes: 183, bedtime: Fx.mon(0, 46), wake: Fx.mon(3, 50))
        let health = SleepEstimator.fill([measured], days: [Fx.mon(0)], markers: [], motion: [], phoneUse: [], sleepNeedMinutes: 540,
                                         calendar: cal, yours: yours)
        XCTAssertEqual(health.first?.sleepMinutes, 518, "your night beats Health")
        var entries = bs.entries
        EntryBuilder.sleep(health, entries: &entries, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(entries.first { $0.id == night.id }?.end, Fx.mon(9, 24), "a re-read doesn't put the old times back")
    }

    func testAPhoneGuessUnderFourHoursIsNotANight() {
        let health = SleepEstimator.fill([], days: [Fx.mon(0)], markers: [], motion: [],
                                         phoneUse: [Fx.mon(0, 40), Fx.mon(3, 50)], sleepNeedMinutes: 540, calendar: cal)
        XCTAssertNil(health.first?.sleepMinutes)
    }

    func testNoShortNightWarningAfterYouFixLastNight() {
        let health = [HealthDay(day: Fx.mon(0), sleepMinutes: 518, bedtime: Fx.mon(0, 46), wake: Fx.mon(9, 24), sleepSource: .checkIns)]
        let plan = Planner.plan(Fx.input(now: Fx.mon(12), items: [], health: health))
        XCTAssertFalse(plan.warnings.contains { $0.message.contains("Short night") })
    }

    // MARK: D. Transitions only between productive or essential things

    func testNoTransitionNextToScrolling() {
        let work = Entry(title: "Homework", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, source: .you)
        let scroll = Entry(title: "Instagram", start: Fx.mon(17, 5), end: Fx.mon(17, 30), category: CategoryTree.scrolling, source: .you)
        let dinner = Entry(title: "Dinner", start: Fx.mon(17, 40), end: Fx.mon(18), category: CategoryTree.meals, source: .you)
        let slices = TimeLog.past([work, scroll, dinner], in: DateInterval(start: Fx.mon(16), end: Fx.mon(19)), now: Fx.mon(19), calendar: cal)
        XCTAssertNil(slices.first { $0.start == Fx.mon(17) }?.entry, "homework → scrolling isn't a transition")
        XCTAssertNil(slices.first { $0.start == Fx.mon(17, 30) }?.entry, "scrolling → dinner isn't either")
    }

    // MARK: E. The Live Activity doesn't ask in class

    func testCardAfterAClassIsTheNextClassNotWhatAreYouDoing() throws {
        let school = Entry(title: "P1", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.school,
                           repeats: Repeat(.weekdays([2, 3, 4, 5, 6]), from: Fx.mon(0, plusDays: -7)), source: .you, createdAt: Fx.mon(0, plusDays: -7))
        let next = Entry(title: "Lunch", start: Fx.mon(10), end: Fx.mon(11), category: CategoryTree.school,
                         repeats: Repeat(.weekdays([2, 3, 4, 5, 6]), from: Fx.mon(0, plusDays: -7)), source: .you, createdAt: Fx.mon(0, plusDays: -7))
        let last = Entry(title: "P2", start: Fx.mon(11, 5), end: Fx.mon(12), category: CategoryTree.school,
                         repeats: Repeat(.weekdays([2, 3, 4, 5, 6]), from: Fx.mon(0, plusDays: -7)), source: .you, createdAt: Fx.mon(0, plusDays: -7))
        var prompts = PromptSettings()
        prompts[.untracked] = .liveActivity
        prompts[.assumed] = .liveActivity
        let x = NowInput(now: Fx.mon(9, 30), calendar: cal, entries: [school, next, last], plan: .empty, items: [],
                         tree: CategoryTree(), prompts: prompts, schoolDay: true)
        let state = try XCTUnwrap(NowActivity.make(x))
        XCTAssertEqual(state.card.kind, .assumed)
        XCTAssertEqual(state.then?.kind, .assumed)
        XCTAssertEqual(state.then?.title, "Lunch, then more until 12:00")
    }

    // MARK: H. Work is spread out

    func testPacedWorkIsSpreadAndSameDaySessionsAreApart() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, 59, plusDays: 5), estimateMinutes: 240, importance: 3)
        let test = WorkItem(title: "Test", kind: .test, due: Fx.mon(9, 0, plusDays: 7), estimateMinutes: 180, importance: 4)
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 0), items: [essay, test]))
        let blocks = plan.study(for: essay.id).sorted { $0.start < $1.start }
        let perDay = Dictionary(grouping: blocks, by: { cal.startOfDay(for: $0.start) })
        XCTAssertGreaterThanOrEqual(perDay.count, 4, "\(blocks.map(\.start))")
        for (_, day) in perDay {
            for (a, b) in zip(day, day.dropFirst()) { XCTAssertGreaterThanOrEqual(b.start.timeIntervalSince(a.end), 3600) }
        }
    }

    // MARK: I. Screen time by kind of app

    func testKindsAreCountedFromOpenAndCloseAndSwitchingEndsTheLast() {
        var log = ScrollLog()
        log.opened("Scrolling app", at: Fx.mon(19), paused: true, calendar: cal, kind: .scrolling)
        log.opened(.scrolling, app: nil, at: Fx.mon(19).addingTimeInterval(3))
        log.closed(.scrolling, app: nil, at: Fx.mon(19, 20))
        log.opened(.messaging, app: nil, at: Fx.mon(19, 25))
        log.opened(.video, app: "YouTube", at: Fx.mon(19, 40))
        log.closed(.messaging, app: nil, at: Fx.mon(19, 45))
        log.closed(.video, app: nil, at: Fx.mon(20))
        XCTAssertEqual(log.sessions.map(\.app), ["Scrolling", "Messaging", "YouTube"], "the pause and App Opened are one opening")
        XCTAssertEqual(log.sessions.map(\.endSource), [.closed, .otherApp, .closed], "a late close of another kind is ignored")
        XCTAssertEqual(log.minutes(on: Fx.mon(12), calendar: cal), ["Scrolling": 20, "Messaging": 15, "YouTube": 20])
        XCTAssertEqual(log.lastHeard(.messaging).opened, Fx.mon(19, 25))
        XCTAssertNil(log.lastHeard(.messaging).closed)

        var tree = CategoryTree()
        let rules = CategoryRules()
        XCTAssertEqual(AppKinds.category(for: "Scrolling", list: [:], rules: rules, tree: &tree, kind: .scrolling), CategoryTree.scrolling)
        XCTAssertEqual(AppKinds.category(for: "Messaging", list: [:], rules: rules, tree: &tree, kind: .messaging), CategoryTree.messaging)
        let video = AppKinds.category(for: "YouTube", list: [:], rules: rules, tree: &tree, kind: .video)
        XCTAssertEqual(video.flatMap { tree.node($0)?.name }, "Video")
        XCTAssertNil(AppKinds.category(for: "Other Apps", list: [:], rules: rules, tree: &tree, kind: .other))
        XCTAssertTrue(ScrollingApps.isScrolling("Games", [:]))
        XCTAssertFalse(ScrollingApps.isScrolling("Messaging", [:]))
    }

    func testOldSessionsWithoutAKindStillCount() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","app":"Instagram","openedAt":0}"#
        let s = try JSONDecoder().decode(ScrollSession.self, from: Data(old.utf8))
        XCTAssertNil(s.kind)
        XCTAssertEqual(s.countsAs, .scrolling)
    }
}
