import XCTest
@testable import ProductiumCore

extension TimeLog.Input {
    /// Entries alone: no day rules.
    static func plain(_ entries: [Entry]) -> Self { .init(entries: entries, book: DayRuleBook()) }
}

// The time log, and what a day asked for vs what got done.
final class TimeLogTests: XCTestCase {
    let cal = Fx.cal

    func testPhoneUseInsideAClassIsAStripeThatStillCountsAgainstTheLimit() {
        let entries = [
            Entry(title: "Math", start: Fx.mon(13), end: Fx.mon(14), category: CategoryTree.school, source: .calendar),
            Entry(title: "Instagram", start: Fx.mon(13, 40), end: Fx.mon(14, 20), category: CategoryTree.scrolling, source: .sensor),
            Entry(title: "Messages", start: Fx.mon(15), end: Fx.mon(15, 6), category: CategoryTree.messaging, source: .sensor),
        ]
        let day = Days.dayInterval(Fx.mon(12), cal), now = Fx.mon(18)
        let slices = TimeLog.past(.plain(entries), in: day, now: now, calendar: cal)
        XCTAssertEqual(slices.first { $0.entry?.title == "Math" }?.minutes, 60, "the class keeps its time")
        XCTAssertEqual(slices.first { $0.entry?.title == "Instagram" }?.minutes, 20, "in the gap after it, scrolling is the activity")
        XCTAssertFalse(slices.contains { $0.entry?.title == "Messages" }, "six minutes of messages isn't logged")
        let over = TimeLog.overlays(.plain(entries), in: day, now: now, calendar: cal)
        XCTAssertEqual(over.map(\.minutes), [20])
        XCTAssertEqual(over.first?.over.title, "Math")
        let limit = Goal(title: "Scrolling", measure: .category(CategoryTree.scrolling), period: .day, target: 30, direction: .atMost,
                         createdAt: Fx.mon(8))
        XCTAssertEqual(Goals.progress(limit, entries: entries, tree: CategoryTree(), items: [], now: now, book: DayRuleBook(), calendar: cal).value, 40)
        XCTAssertTrue(TimeLog.confirmationQueue(slices, now: now, tree: CategoryTree(), schoolDay: true).isEmpty, "nothing to confirm")
    }

    func testAGapStaysAGapAndNotSureMakesItUnlabelled() {
        var entries = [Fx.told("Homework", CategoryTree.studying, 16, 0, minutes: 60), Fx.told("Dinner", CategoryTree.meals, 17, 4, minutes: 26),
                       Fx.told("Gaming", CategoryTree.free, 18, 30, minutes: 30)]
        let range = DateInterval(start: Fx.mon(16), end: Fx.mon(19)), now = Fx.mon(19)
        var slices = TimeLog.past(.plain(entries), in: range, now: now, calendar: cal)
        XCTAssertNil(slices.first { $0.start == Fx.mon(17) }?.entry, "4 minutes between two things: no filler entry")
        XCTAssertEqual(TimeLog.tally(slices), TimeLog.Tally(tracked: 116, unlabelled: 0, open: 60), "the short gap is in none of the three")
        TimeLog.leaveUnlabelled(DateInterval(start: Fx.mon(17, 30), end: Fx.mon(18, 30)), now: now, entries: &entries, calendar: cal)
        slices = TimeLog.past(.plain(entries), in: range, now: now, calendar: cal)
        XCTAssertEqual(TimeLog.tally(slices), TimeLog.Tally(tracked: 116, unlabelled: 60, open: 0))
        XCTAssertTrue(TimeLog.untracked(slices, atLeast: 20).isEmpty, "never asked about again")
        XCTAssertTrue(TimeLog.assumed(slices).isEmpty)
        XCTAssertNil(CategoryTree().dayGroup(CategoryTree.unlabelled), "not free time")
    }

    func testConfirmationQueueSkipsShortSpansAndScrollingClippedByClass() {
        let now = Fx.mon(19)
        let entries = [
            Entry(title: "Class", start: Fx.mon(13, 30), end: Fx.mon(14, 45), category: CategoryTree.school, source: .calendar),
            Entry(title: "Scrolling", start: Fx.mon(14, 15), end: Fx.mon(15, 5), category: CategoryTree.scrolling, source: .sensor),
            Entry(title: "Quick message", start: Fx.mon(16), end: Fx.mon(16, 10), category: CategoryTree.messaging, source: .sensor),
            Entry(title: "Rest", start: Fx.mon(17), end: Fx.mon(17, 15), category: CategoryTree.free, source: .sensor),
        ]
        let slices = TimeLog.past(.plain(entries), in: Days.dayInterval(now, cal), now: now, calendar: cal)
        XCTAssertEqual(TimeLog.confirmationQueue(slices, now: now, tree: CategoryTree(), schoolDay: true).map(\.title), ["Rest"])
    }

    func testThePlannedWalkHomeKeepsItsTimeFromPhoneUse() {
        let now = Fx.mon(19)
        let walk = Entry(title: "Home from school", start: Fx.mon(15), end: Fx.mon(15, 20), category: CategoryTree.travel, source: .plan)
        let phone = Entry(title: "Scrolling", start: Fx.mon(15, 5), end: Fx.mon(15, 30), category: CategoryTree.scrolling, source: .sensor)
        let slices = TimeLog.past(.plain([walk, phone]), in: DateInterval(start: Fx.mon(15), end: Fx.mon(15, 30)), now: now, calendar: cal)
        XCTAssertEqual(slices.map { $0.entry?.title }, ["Home from school", "Scrolling"])
        XCTAssertEqual(slices.first?.minutes, 20)
        let planned = Days.on(Fx.mon(12), [walk], now: now, calendar: cal)[0]
        XCTAssertTrue(TimeLog.isFixed(planned, tree: CategoryTree(), schoolDay: true), "the planned commute isn't asked about")
        XCTAssertFalse(TimeLog.isFixed(planned, tree: CategoryTree(), schoolDay: false))
    }

    func testStartClosesTheRunningEntry() {
        var log: [Entry] = []
        TimeLog.start(Fx.told("Shower", Fx.mon(21), nil), at: Fx.mon(21), entries: &log, calendar: cal)
        let r = TimeLog.start(Fx.told("Reading", Fx.mon(21, 20), nil), at: Fx.mon(21, 20), entries: &log, calendar: cal)
        XCTAssertEqual(log.filter(\.isRunning).map(\.title), ["Reading"])
        XCTAssertEqual(log.first { $0.title == "Shower" }?.end, Fx.mon(21, 20))
        XCTAssertTrue(r.lines.contains { $0.hasPrefix("Stopped Shower") })
        TimeLog.stop(at: Fx.mon(22), entries: &log, calendar: cal)
        XCTAssertNil(TimeLog.running(log))
    }

    func testYourEntriesTrimAndSplitOlderOnes() {
        var log = [Fx.told("Homework", Fx.mon(15), Fx.mon(18))]
        let r = TimeLog.insert(Fx.told("Volleyball", Fx.mon(16), Fx.mon(17)), entries: &log, calendar: cal)
        let hw = log.filter { $0.title == "Homework" }.sorted { $0.start < $1.start }
        XCTAssertEqual(hw.map(\.start), [Fx.mon(15), Fx.mon(17)])
        XCTAssertEqual(hw.map(\.end), [Fx.mon(16), Fx.mon(18)])
        XCTAssertTrue(r.lines.first?.hasPrefix("Trimmed Homework to 15:00–16:00 and 17:00–18:00") ?? false, r.lines.description)
    }

    func testFocusMinutesCountRatedWork() {
        var hw = Fx.told("Essay", Fx.mon(16), Fx.mon(16, 45), CategoryTree.studying)
        hw.focus = 2
        XCTAssertEqual(TimeLog.focusMinutes([hw], in: Days.dayInterval(Fx.mon(12), cal)), [2: 45])
    }

    func testFocusStatsByPartOfDay() {
        var morning = Fx.told("Math", Fx.mon(9), Fx.mon(10), CategoryTree.studying)
        var evening = Fx.told("Essay", Fx.mon(19), Fx.mon(20, 30), CategoryTree.studying)
        morning.focus = 2
        evening.focus = 1
        let f = TimeLog.focusStats([morning, evening], in: Days.dayInterval(Fx.mon(12), cal), calendar: cal)
        XCTAssertEqual(f.total, 150)
        XCTAssertEqual(f.focused, 60)
        XCTAssertEqual(f.best, "morning")
        XCTAssertEqual(f.line(days: 14), "Focus ratings (14 days): 2h 30m rated, 40% focused; morning 100% of 1h, evening 0% of 1h 30m")
        XCTAssertNil(TimeLog.focusStats([], in: Days.dayInterval(Fx.mon(12), cal), calendar: cal).line(days: 14))
    }

    func testTrackedWalkReplacesThePlannedOne() {
        let planned = Entry(title: "Walk home", start: Fx.mon(15), end: Fx.mon(15, 20), category: CategoryTree.travel, source: .plan)
        let ready = Entry(title: "Get ready", start: Fx.mon(7), end: Fx.mon(7, 40), category: CategoryTree.gettingReady, source: .plan)
        let walked = Fx.told("Walking", Fx.mon(15, 36), Fx.mon(16, 17), "travel.walking")
        let day = Days.on(Fx.mon(12), [planned, ready, walked], now: Fx.mon(23), calendar: cal)
        XCTAssertEqual(day.map(\.title), ["Get ready", "Walking"])
        let far = Fx.told("Walking", Fx.mon(18), Fx.mon(18, 30), CategoryTree.travel)
        XCTAssertEqual(Days.on(Fx.mon(12), [planned, far], now: Fx.mon(23), calendar: cal).count, 2, "a walk hours later is another walk")
        let blip = Fx.told("Walking", Fx.mon(15, 5), Fx.mon(15, 6), CategoryTree.travel)
        XCTAssertEqual(Days.on(Fx.mon(12), [planned, blip], now: Fx.mon(23), calendar: cal).count, 2, "a mistaken tap doesn't count")
        let lunch = Fx.told("Homework", Fx.mon(15), Fx.mon(15, 30), CategoryTree.studying)
        XCTAssertEqual(Days.on(Fx.mon(12), [planned, lunch], now: Fx.mon(23), calendar: cal).count, 2)
    }

    func testPastResolvesByRankWithUntrackedGaps() {
        let math = Entry(title: "Math", start: Fx.mon(9), end: Fx.mon(10, 15), category: CategoryTree.school,
                         repeats: .weekly([2, 4, 6]), source: .you, createdAt: Fx.mon(7))
        let doctor = Fx.told("Doctor", Fx.mon(9, 30), Fx.mon(11), CategoryTree.unlabelled)
        let walk = Entry(title: "Walk", start: Fx.mon(10, 45), end: Fx.mon(11, 30), category: CategoryTree.travel, source: .sensor)
        let session = Entry(title: "Essay", start: Fx.mon(12), end: Fx.mon(13), category: CategoryTree.studying,
                            taskId: UUID(), source: .plan)
        let s = TimeLog.past(.plain([math, doctor, walk, session]), in: DateInterval(start: Fx.mon(9), end: Fx.mon(14)), now: Fx.mon(23),
                             calendar: cal)
        XCTAssertEqual(s.map(\.category), [CategoryTree.school, CategoryTree.unlabelled, CategoryTree.travel, CategoryTree.untracked])
        XCTAssertEqual(s.map(\.minutes), [30, 90, 30, 150], "the planned essay that wasn't tracked is Untracked")
        XCTAssertEqual(s.map(\.assumed), [true, false, true, false])
        XCTAssertEqual(TimeLog.untracked(s, atLeast: 30).count, 1)
        XCTAssertEqual(TimeLog.assumed(s).map(\.title), ["Math", "Walk"])
        XCTAssertEqual(TimeLog.totals(s).values.reduce(0, +), 300, "every minute counted once")
        XCTAssertTrue(TimeLog.past(.plain([math]), in: DateInterval(start: Fx.mon(9), end: Fx.mon(14)), now: Fx.mon(8), calendar: cal).isEmpty,
                      "nothing in the future")
    }

    // MARK: Accountability

    func testDifferentOrderStillMeetsTheDay() {
        let reading = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(20, plusDays: 3))
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 2))
        // Planned: reading 45 + essay 45. Did: essay 90, at different times than planned.
        let log = [Fx.told("Essay", Fx.mon(15), Fx.mon(16), CategoryTree.studying, task: essay.id),
                   Fx.told("Essay", Fx.mon(20), Fx.mon(20, 30), CategoryTree.studying, task: essay.id)]
        let a = Accountability.day(Fx.mon(0), asked: [reading.id: 45, essay.id: 45], entries: log, items: [reading, essay],
                                   now: Fx.mon(23, 30), calendar: cal)
        XCTAssertEqual(a.asked, 90)
        XCTAssertEqual(a.did, 90)
        XCTAssertTrue(a.met)
        XCTAssertTrue(a.behind.isEmpty, "not punished for the order")
    }

    func testShortDayNamesWhatWasBehindAndDeferralIsNotMissed() {
        var reading = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(20, plusDays: 3))
        var essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 2))
        var brag = WorkItem(title: "Brag sheet", kind: .application, due: Fx.mon(23, 59))
        brag.isDone = true
        brag.doneAt = Fx.mon(22)
        let log = [Fx.told("Brag", Fx.mon(21, 50), Fx.mon(22), CategoryTree.studying, task: brag.id),
                   Fx.told("Essay", Fx.mon(15), Fx.mon(15, 20), CategoryTree.studying, task: essay.id)]
        essay.notBefore = nil
        reading.notBefore = Fx.mon(0, plusDays: 1)   // "move reading to tomorrow"
        let a = Accountability.day(Fx.mon(0), asked: [reading.id: 45, essay.id: 60, brag.id: 45], entries: log,
                                   items: [reading, essay, brag], now: Fx.mon(23, 30), calendar: cal)
        XCTAssertEqual(a.deferred, 45)
        XCTAssertEqual(a.asked, 70, "essay 60 + brag sheet capped at the 10 it took")
        XCTAssertEqual(a.short, 40)
        XCTAssertEqual(a.behind, [essay.id])
    }

    func testRulesLimitsNewerWinsPerField() {
        let ev = DayRuleEvaluator(calendar: cal)
        let a = Rule(text: "Exam week: 45 min blocks, half the work", from: Fx.mon(0), until: Fx.mon(0, plusDays: 4),
                     limits: PlannerLimits(capacityFactor: 0.5, maxBlockMinutes: 45), createdAt: Fx.mon(8))
        let b = Rule(text: "Phone taken at 10 on school nights", days: .weekdays([1, 2, 3, 4, 5]),
                     limits: PlannerLimits(maxBlockMinutes: 30, noStudyAfter: TimeOfDay(21, 45)), createdAt: Fx.mon(9))
        let mon = Rules.limits([b, a], on: Fx.mon(0), ev)
        XCTAssertEqual(mon.capacityFactor, 0.5)
        XCTAssertEqual(mon.maxBlockMinutes, 30)
        XCTAssertTrue(Rules.limits([a, b], on: Fx.mon(0, plusDays: 5), ev).isEmpty)
    }

    func testDeadlinesMissedOnlyWhenTheDuePasses() {
        var brag = WorkItem(title: "Brag sheet", kind: .application, due: Fx.mon(23, 59))
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, 59))
        var claim = WorkItem(title: "Claim", kind: .assignment, due: Fx.mon(17))
        claim.isDone = true
        claim.doneAt = Fx.mon(16)
        brag.due = Fx.mon(23, 59, plusDays: 1)   // "can be due tomorrow": moved, not missed
        let a = Accountability.day(Fx.mon(0), asked: [:], entries: [], items: [brag, essay, claim], now: Fx.mon(0, plusDays: 1),
                                   calendar: cal)
        XCTAssertEqual(a.deadlinesMet, [claim.id])
        XCTAssertEqual(a.deadlinesMissed, [essay.id])
        let early = Accountability.day(Fx.mon(0), asked: [:], entries: [], items: [essay], now: Fx.mon(20), calendar: cal)
        XCTAssertTrue(early.deadlinesMissed.isEmpty, "not missed before the due time")
        var dropped = WorkItem(title: "Poster", kind: .project, due: Fx.mon(17))
        dropped.state = .dropped
        var undated = WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(17))
        undated.isDone = true
        let b = Accountability.day(Fx.mon(0), asked: [:], entries: [], items: [dropped, undated], now: Fx.mon(0, plusDays: 1), calendar: cal)
        XCTAssertEqual(b.deadlinesMissed, [], "a dropped task isn't a missed deadline")
        XCTAssertEqual(b.deadlinesMet, [undated.id], "done without a time is on time")
    }

    func testDayScore() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 2))
        var quiz = WorkItem(title: "Quiz", kind: .quiz, due: Fx.mon(12))
        quiz.isDone = true
        quiz.doneAt = Fx.mon(11)
        let sleep = Entry(title: "Sleep", start: Fx.mon(0), end: Fx.mon(7), category: CategoryTree.sleep, source: .health)
        let school = Entry(title: "School", start: Fx.mon(8), end: Fx.mon(15), category: CategoryTree.school, source: .you,
                           createdAt: Fx.mon(7))
        let study = Fx.told("Essay", Fx.mon(15), Fx.mon(16), CategoryTree.studying, task: essay.id)
        let scroll = Fx.told("TikTok", Fx.mon(16), Fx.mon(17), CategoryTree.scrolling)
        let night = Entry(title: "Sleep", start: Fx.mon(22), end: Fx.mon(7, plusDays: 1), category: CategoryTree.sleep, source: .health)
        let s = DayScore.make(Fx.mon(0), asked: [essay.id: 90], entries: [sleep, school, study, scroll, night], items: [essay, quiz],
                              tree: CategoryTree(), now: Fx.mon(0, plusDays: 1), calendar: cal)
        XCTAssertEqual(s.wakingMinutes, 15 * 60)
        XCTAssertEqual(s.untrackedMinutes, 6 * 60, "7–8 and 17–22")
        XCTAssertEqual(s.workMinutes, 60)
        XCTAssertEqual(s.deadlinesMet, 1)
        XCTAssertEqual(s.scrollingMinutes, 60)
        XCTAssertEqual(s.score, 60)
    }

    func testStopSliverThreshold() {
        let running = Entry(title: "Dinner", start: Fx.mon(18), end: nil, category: CategoryTree.meals, source: .you)
        var entries = [running]
        TimeLog.stop(at: Fx.mon(18, 2), entries: &entries, calendar: cal)
        XCTAssertTrue(entries.isEmpty)
        entries = [running]
        TimeLog.stop(at: Fx.mon(18, 3), entries: &entries, calendar: cal)
        XCTAssertEqual(entries.first?.minutes(), 3)
    }

    func testConfirmingSleepDoesNotEatNextLogAndReplanKeepsIt() {
        let now = Fx.mon(12)
        let trip = Entry(title: "Commute", start: Fx.mon(10, 53), end: Fx.mon(11), category: CategoryTree.travel, source: .you, createdAt: now)
        let sleep = Entry(title: "Sleep", start: Fx.mon(2), end: Fx.mon(11), category: CategoryTree.sleep, source: .you, createdAt: now)
        var entries = [trip]
        TimeLog.insert(sleep, now: now, entries: &entries, calendar: cal)
        XCTAssertEqual(entries.first { $0.id == sleep.id }?.end, trip.start)
        let logged = entries
        let future = Entry(title: "Future", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.unlabelled, source: .plan)
        entries.append(future)
        PlanEntries.replace(in: &entries, with: [], now: now)
        XCTAssertEqual(entries, logged)
        entries = [sleep]
        TimeLog.insert(trip, now: now, entries: &entries, calendar: cal)
        XCTAssertEqual(entries.filter { $0.category == CategoryTree.sleep }.map(\.end), [trip.start])
    }

    func testStartingSomethingDoesntLeaveAZeroMinuteDinner() {
        var es = [Entry(title: "Dinner", start: Fx.mon(19, 30), end: Fx.mon(20), category: CategoryTree.meals, source: .you, createdAt: Fx.mon(9))]
        let study = Entry(title: "Study", start: Fx.mon(19, 30).addingTimeInterval(35), end: nil, category: CategoryTree.studying,
                          source: .you, createdAt: Fx.mon(19, 31))
        TimeLog.insert(study, now: Fx.mon(19, 31), entries: &es, calendar: Fx.cal)
        XCTAssertEqual(es.map(\.title), ["Study"])
    }
}

final class AutomaticLogTests: XCTestCase {
    let cal = Fx.cal

    private func walk() -> Entry {
        Entry(id: Entry.sensorId("school-commute|false|1"), title: "Commute", start: Fx.mon(15, 10), end: Fx.mon(15, 30),
              category: CategoryTree.travel, source: .sensor, createdAt: Fx.mon(15, 30))
    }

    func testADeletedAutomaticLogStaysDeleted() {
        var s = BoxState(entries: [walk()])
        let r = BoxApplier.apply([BoxOp(.entry, .remove, ref: EntryRef.entry(walk().id))], to: &s, now: Fx.mon(15, 35), calendar: cal,
                                 approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        SchoolCommute.record(from: Fx.mon(15, 10), to: Fx.mon(15, 30), towardSchool: false, entries: &s.entries)
        XCTAssertEqual(s.entries.count, 1, "the next read doesn't bring it back")
        let log = TimeLog.past(.plain(s.entries), in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
        XCTAssertFalse(log.contains { $0.entry != nil })
    }

    func testTheLiveActivityShowsItWithDelete() {
        let input = NowInput(now: Fx.mon(15, 35), calendar: cal, entries: [walk()], plan: Plan.empty, items: [], tree: CategoryTree())
        let card = NowActivity.make(input)?.card
        XCTAssertEqual(card?.kind, .auto)
        XCTAssertEqual(card?.buttons.first?.label, "Delete")
        XCTAssertEqual(card?.subtitle, "Logged automatically · 15:10–15:30")
        var answered = walk()
        answered.marks["2026-11-16"] = .confirmed
        let later = NowInput(now: Fx.mon(15, 35), calendar: cal, entries: [answered], plan: Plan.empty, items: [], tree: CategoryTree())
        XCTAssertNotEqual(NowActivity.make(later)?.card.kind, .auto, "answered: not asked again")
    }
}

final class LogRegressionTests: XCTestCase {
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

final class LogReadersAgreeTests: XCTestCase {
    func testLogGoalsScoreAndReviewReadADayTheSame() {
        var state = AppState()
        state.entries = [Fx.told("Snack", CategoryTree.meals, 15, 20, minutes: 10), Fx.told("Texting", CategoryTree.messaging, 15, 30, minutes: 8),
                         Fx.told("Math", CategoryTree.studying, 16, 0, minutes: 60)]
        let day = Days.dayInterval(Fx.mon(12), Fx.cal), now = Fx.mon(19)
        let log = TimeLog.past(state.logInput(in: day), in: day, now: now, calendar: Fx.cal)
        XCTAssertEqual(log, state.past(in: day, now: now, calendar: Fx.cal))
        let food = TimeLog.totals(log)[CategoryTree.meals]
        XCTAssertEqual(food, 10, "short things after getting home stay what they were")
        let untracked = log.filter(TimeLog.countsAsUntracked).reduce(0) { $0 + $1.minutes }
        let goal = Goal(title: "Food", measure: .category(CategoryTree.meals), period: .day, target: 10, createdAt: Fx.mon(8))
        let p = Goals.progress(goal, entries: state.entries, tree: state.categories, items: [], now: now, book: state.dayRules,
                               calendar: Fx.cal)
        XCTAssertEqual(p.value, food)
        XCTAssertEqual(DayScore.make(Fx.mon(12), state: state, now: now, calendar: Fx.cal).untrackedMinutes, untracked)
        let ring = RingModel.make(entries: state.entries, tree: state.categories, range: day, now: now, forecast: [:],
                                  book: state.dayRules, calendar: Fx.cal)
        XCTAssertEqual(ring.leaves[CategoryTree.meals], food, "Review's ring")
        let q = TimeQueryEngine.run(TimeQuery(id: "q", range: .init(last: "1d"), filter: .init(categories: [CategoryTree.meals])),
                                    entries: state.entries, tree: state.categories, now: now, book: state.dayRules,
                                    calendar: Fx.cal)
        XCTAssertEqual(q.minutes, Double(food ?? 0), "the box's answers")
    }
}
