import XCTest
@testable import ProductiumCore

/// v1.3 review pass: "I'm showering", transition time, every app's sessions in the log, how much of tomorrow is
/// planned, the week's recap, and OCR rows.
final class ReviewDataTests: XCTestCase {
    let cal = Fx.cal

    func testShortGapsBetweenThingsAreTransition() {
        let a = Entry(title: "Homework", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, source: .you)
        let b = Entry(title: "Dinner", start: Fx.mon(17, 4), end: Fx.mon(17, 30), category: CategoryTree.meals, source: .you)
        let c = Entry(title: "Gaming", start: Fx.mon(17, 50), end: Fx.mon(18), category: CategoryTree.free, source: .you)
        let slices = TimeLog.past(.plain([a, b, c]), in: DateInterval(start: Fx.mon(16), end: Fx.mon(19)), now: Fx.mon(18, 3), calendar: cal)
        let t = slices.first { $0.start == Fx.mon(17) }
        XCTAssertEqual(t?.category, CategoryTree.transition)
        XCTAssertFalse(t?.assumed ?? true, "nothing to confirm")
        XCTAssertNil(slices.first { $0.start == Fx.mon(17, 30) }?.entry, "over 15 minutes is Untracked")
        XCTAssertNil(slices.last?.entry, "the stretch up to now has nothing after it")
        XCTAssertTrue(TimeLog.assumed(slices).isEmpty)
    }

    func testEveryAppIsLoggedScrollingAppsGetTheirOwnCategoryMessagingIsMessaging() {
        var log = ScrollLog()
        log.seen("Instagram", at: Fx.mon(19), scrolling: true)
        log.opened("Instagram", at: Fx.mon(19, 0).addingTimeInterval(5), paused: true, calendar: cal)
        log.seen("Discord", at: Fx.mon(19, 20), scrolling: false)
        log.seen("Calculator", at: Fx.mon(19, 50), scrolling: false)
        log.closed(at: Fx.mon(19, 55))
        XCTAssertEqual(log.sessions.map(\.app), ["Instagram", "Discord", "Calculator"], "the pause automation's repeat is the same opening")
        XCTAssertEqual(log.today(Fx.mon(19), calendar: cal)?.opens, 1)

        var tree = CategoryTree()
        var entries: [Entry] = []
        let list = ["Instagram": true]
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(20), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: list, rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.count, 2, "Calculator counts in Screen Time but isn't a log entry")
        let insta = entries.first { $0.title == "Instagram" }!
        XCTAssertEqual(tree.node(insta.category)?.name, "Instagram")
        XCTAssertTrue(tree.isUnder(insta.category, CategoryTree.scrolling))
        XCTAssertEqual(entries.first { $0.title == "Discord" }?.category, CategoryTree.messaging)

        // What you tracked wins over the phone's guess.
        let work = Entry(title: "Homework", start: Fx.mon(19, 15), end: Fx.mon(19, 50), category: CategoryTree.studying, source: .you)
        let slices = TimeLog.past(.plain(entries + [work]), in: DateInterval(start: Fx.mon(19), end: Fx.mon(20)), now: Fx.mon(20), calendar: cal)
        XCTAssertEqual(slices.first { $0.start <= Fx.mon(19, 30) && $0.end > Fx.mon(19, 30) }?.entry?.title, "Homework",
                       "Discord during homework: the homework counts")
        XCTAssertTrue(slices.first { $0.start == Fx.mon(19) }?.assumed ?? false, "app time is assumed until you say yes")

        let day = log.screenDays(before: Fx.mon(8, plusDays: 1), calendar: cal).first
        XCTAssertEqual(day?.distractingMinutes, 20)
        XCTAssertEqual(day?.totalMinutes, 55)

        // Untick Instagram: its unconfirmed entry goes.
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(20), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: ["Instagram": false], rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.map(\.title), ["Discord"])
    }

    /// iOS 26, Week, as Vision rows (transcribed from real screenshots, 2026-11-22).
    let ios26Week = """
    10:00
    D’s iPhone Devices
    Week Day
    Screen Time Show This Week
    Last Week’s Average
    6h 33min 18% from last week
    10h
    avg
    0
    S M T W T F S
    Social Utilities Productivity & Finance
    23h 25min 6h 33min 4h 55min
    Total Screen Time 45h 55min
    Updated today at 10:00 AM
    Most Used Show Categories
    Instagram
    13h 22min
    Discord
    9h 11min
    Firefox
    5h 46min
    Slack
    2h 46min
    Google Maps
    49min
    """
    let ios26Pickups = """
    10:00
    D’s iPhone Devices
    Last Week
    Show More
    Pickups
    Last Week’s Average
    108 5% from last week
    150
    avg
    0
    S M T W T F S
    Most Pickups Total Pickups
    Friday: 143 755
    First Used After Pickup
    Discord
    158
    Instagram
    141
    Show More
    Notifications
    """

    func testBackToBackSessionsOfOneAppAreOneEntryAndPauseSessionsAreScrolling() {
        var log = ScrollLog()
        for k in 0..<3 {
            log.opened("Scrolling app", at: Fx.mon(21, k * 4), paused: false, calendar: cal)
            log.closed(at: Fx.mon(21, k * 4 + 3))
        }
        var tree = CategoryTree()
        var entries: [Entry] = []
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(22), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: [:], rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.end, Fx.mon(21, 11))
        XCTAssertTrue(tree.isUnder(entries[0].category, CategoryTree.scrolling))
    }
}

final class WeekReviewTests: XCTestCase {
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
            records.append(TaskHistory.record(done, entries: entries, now: Fx.mon(22, 30, plusDays: d + 1), calendar: Fx.cal))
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
    /// Pins every finding, change line, gap note and follow-up (v1.9 split of `make`).
    func testMakePinsEachFindingAndLine() {
        func tasks(_ week: Int, estimate: Int, early: Bool) -> ([Entry], [TaskRecord]) {
            var entries: [Entry] = [], records: [TaskRecord] = []
            for d in 0..<3 {
                let day = d + 1 + week * 7
                let item = WorkItem(title: "HW \(week) \(d)", kind: .assignment, due: Fx.mon(23, plusDays: day),
                                    estimateMinutes: estimate, createdAt: Fx.mon(8, plusDays: week * 7))
                let start = early ? Fx.mon(16, plusDays: day - 1) : Fx.mon(20, plusDays: day)
                entries.append(Entry(title: item.title, start: start, end: start.addingTimeInterval(7200),
                                     category: CategoryTree.studying, taskId: item.id, source: .you, createdAt: start.addingTimeInterval(7200)))
                var done = item
                done.isDone = true
                records.append(TaskHistory.record(done, entries: entries, now: start.addingTimeInterval(7300), calendar: Fx.cal))
            }
            return (entries, records)
        }
        func run(_ e: [Entry], _ r: [TaskRecord], moods: [MoodEntry] = [], work: @escaping (Date) -> Int,
                 untracked: Int = 0, experiment: ReviewExperiment? = nil) -> String {
            var history = TaskHistory()
            r.forEach { history.add($0) }
            let x = WeekReview.Input(now: Fx.mon(9, plusDays: 7), calendar: Fx.cal, entries: e, items: [], history: history, moods: moods,
                                     tree: CategoryTree(), dayWork: work, dayUntracked: { _ in untracked },
                                     trackedSince: Fx.mon(0, plusDays: -14), experiment: experiment)
            let s = WeekReview.make(x)
            return [s.finding.kind.rawValue, s.finding.title, s.finding.detail, s.finding.evidence, s.suggestion ?? "-",
                    "\(s.workMinutes)/\(s.previousWorkMinutes.map(String.init) ?? "-")", s.changes.joined(separator: " | "),
                    s.followUp ?? "-", s.gaps ?? "-"].joined(separator: "\n")
        }
        let flat: (Date) -> Int = { _ in 60 }
        let late = tasks(0, estimate: 60, early: false), prev = tasks(-1, estimate: 120, early: true)
        let quick = tasks(0, estimate: 400, early: true)
        let mondayHeavy: (Date) -> Int = { Fx.cal.isDate($0, inSameDayAs: Fx.mon(0)) ? 400 : 50 }
        let grew: (Date) -> Int = { $0 < Fx.mon(0) ? 30 : 60 }
        var school: [Entry] = [], moods: [MoodEntry] = []
        for d in 0..<7 {
            if d < 3 {
                school.append(Entry(title: "School", start: Fx.mon(12, plusDays: d), end: Fx.mon(15, 30, plusDays: d),
                                    category: CategoryTree.school, source: .you, createdAt: Fx.mon(16, plusDays: d)))
            }
            moods.append(MoodEntry(at: Fx.mon(19, plusDays: d), mood: d < 3 ? 2 : 4))
        }
        let started = Fx.mon(9)
        let outputs = [
            run(late.0 + prev.0, late.1 + prev.1, work: flat, untracked: 60,
                experiment: ReviewExperiment(kind: .lastMinute, text: "Start early.", startedAt: started, baseline: 0.9)),
            run(quick.0, quick.1, work: flat, experiment: ReviewExperiment(kind: .estimates, text: "Guess less.", startedAt: started, baseline: 1.5)),
            run([], [], work: mondayHeavy, experiment: ReviewExperiment(kind: .heavyDay, text: "Spread out.", startedAt: started, baseline: 500)),
            run(school, [], moods: moods, work: flat,
                experiment: ReviewExperiment(kind: .moodPacked, text: "Buffer.", startedAt: started, baseline: 3)),
            run([], [], work: grew),
            run([], [], work: { $0 < Fx.mon(0) ? 60 : 30 }),
        ]
        XCTAssertEqual(outputs.joined(separator: "\n===\n"), """
        lastMinute
        Most task work came the day before it was due
        100% of the time on tasks due this week was in their last 24 hours.
        3 tasks
        Put the first session of your next big task three days before it's due.
        420/420
        Work: 7h (+0m vs the week before) | Tasks finished 1 h before they were due (29 h the week before) | Last-day work: 100% (0% the week before)
        You tried: Start early. Last-day work went from 90% to 100%.
        7h of waking time was untracked, so these numbers miss some of the week.
        ===
        estimates
        Tasks took less time than estimated
        Finished tasks took 30% of their first estimate, on the median.
        3 finished tasks
        Try smaller estimates this week; you've been finishing early.
        420/420
        Work: 7h (+0m vs the week before) | Tasks finished 29 h before they were due, on the median
        You tried: Guess less. Tasks took 30% of the estimate (was 150%).
        -
        ===
        heavyDay
        Monday carried the week
        6h 40m of 11h 40m of work was on Monday.
        7 days
        Start one task a day earlier so no single day holds more than a third of the week.
        700/350
        Work: 11h 40m (+5h 50m vs the week before)
        You tried: Spread out. Work: 11h 40m (was 8h 20m).
        -
        ===
        moodPacked
        Mood was lower after packed afternoons
        2.0 on afternoons with 3+ hours booked, 4.0 on the others.
        3 packed and 4 other days with a mood
        On days with room, keep a 15-minute buffer after school before the first task.
        420/420
        Work: 7h (+0m vs the week before)
        You tried: Buffer. Mood after packed afternoons: 2.0 (was 3.0).
        -
        ===
        workChange
        More work than the week before
        7h this week, 3h 30m the week before.
        7 and 7 days
        -
        420/210
        Work: 7h (+3h 30m vs the week before)
        -
        -
        ===
        workChange
        Less work than the week before
        3h 30m this week, 7h the week before.
        7 and 7 days
        Pick one evening to start the next deadline's first step.
        210/420
        Work: 3h 30m (−3h 30m vs the week before)
        -
        -
        """)
    }
}
