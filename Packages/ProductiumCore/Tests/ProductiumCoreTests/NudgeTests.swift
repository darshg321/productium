import XCTest
@testable import ProductiumCore

final class NudgeTests: XCTestCase {
    let cal = Fx.cal

    func samplePlan(essay: UUID) -> Plan {
        let w1 = PlannedBlock(id: Planner.stableUUID("w1"), kind: .work, start: Fx.mon(16), end: Fx.mon(16, 40), title: "Essay · 1/2", itemId: essay)
        let br = PlannedBlock(id: Planner.stableUUID("br"), kind: .breakTime, start: Fx.mon(16, 40), end: Fx.mon(16, 50), title: "Break")
        let w2 = PlannedBlock(id: Planner.stableUUID("w2"), kind: .work, start: Fx.mon(16, 50), end: Fx.mon(17, 30), title: "Essay · 2/2", itemId: essay)
        let wind = PlannedBlock(id: Planner.stableUUID("wind"), kind: .windDown, start: Fx.mon(21, 30), end: Fx.mon(22), title: "Wind down")
        let sleep = PlannedBlock(id: Planner.stableUUID("sleep"), kind: .sleep, start: Fx.mon(22), end: Fx.mon(7, plusDays: 1), title: "Sleep", hint: "9h of sleep")
        let wake = WakePlan(day: Fx.mon(0, plusDays: 1), wake: Fx.mon(7, plusDays: 1), leaveBy: Fx.mon(8, plusDays: 1),
                            firstCommitment: Fx.mon(8, 30, plusDays: 1), reason: "School at 8:30")
        return Plan(generatedAt: Fx.mon(12), blocks: [w1, br, w2, wind, sleep], warnings: [], shortfalls: [:],
                    sleepTradeoffMinutes: 0, loadFactor: 1, wakePlans: [wake])
    }

    func essay(due: Date = Fx.mon(9, plusDays: 1)) -> WorkItem {
        WorkItem(title: "Essay", kind: .essay, due: due, estimateMinutes: 120)
    }

    /// A real plan on Monday for an essay due Thursday night, and its input with 2.0's default prompts.
    func setup(now: Date, done: Int = 0) -> (Plan, NudgeInput, WorkItem) {
        let e = essay(due: Fx.mon(23, plusDays: 3))
        var input = Fx.input(now: now, items: [e], routines: Routine.defaults)
        if done > 0 { input.entries.append(Fx.told("Essay", Fx.mon(15, 30), Fx.mon(15, 30).addingTimeInterval(Double(done) * 60), CategoryTree.projects, task: e.id)) }
        let plan = Planner.plan(input)
        var n = Fx.nudgeInput(now: now, calendar: cal, plan: plan, items: [e], settings: NudgeSettings(), prompts: PromptSettings())
        n.entries = input.entries
        return (plan, n, e)
    }

    func testThreeNotificationsByDefaultPlusLeavingAndBedtime() {
        let (plan, input, e) = setup(now: Fx.mon(12))
        let n = NudgePlanner.plan(input)
        XCTAssertEqual(n.map(\.kind), [.start, .closeDay, .bedtime, .morning, .leaveNow],
                       "Free Now, Close the Day, Morning, and (v2.1: no Live Activity is up) bedtime and leaving: \(n.map(\.title))")
        let today = plan.days![0], tomorrow = plan.days![1]
        let free = n[0]
        XCTAssertEqual(free.title, "Free now: Essay")
        XCTAssertEqual(free.itemId, e.id)
        XCTAssertEqual(free.at, plan.study(for: e.id).first?.start, "when the next free window opens")
        XCTAssertTrue(free.body.hasSuffix("of today's \(minutesLabel(today.left, .long))."), free.body)
        XCTAssertEqual(free.kind.category, .start, "it carries a Start button")
        let close = n[1]
        XCTAssertEqual(close.title, "Close the day")
        XCTAssertEqual(close.at, plan.blocks.first { $0.kind == .windDown }?.start, "at wind-down")
        XCTAssertEqual(close.deeplink, "productium://close")
        let morning = n[3]
        XCTAssertEqual(morning.at, plan.wakePlans.first?.wake, "at wake")
        XCTAssertTrue(morning.silent)
        XCTAssertEqual(morning.title, "Today: \(minutesLabel(tomorrow.left, .long))")
        XCTAssertTrue(morning.body.hasPrefix("First: Essay ("), morning.body)
        XCTAssertTrue(morning.body.hasSuffix("How are you feeling?"), "v2.1 §9: the day's first tap is mood")
        XCTAssertEqual(morning.kind.category, .morning)
    }

    func testTheMorningAsksMoodOnADayWithNothingAsked() throws {
        let plan = Planner.plan(Fx.input(now: Fx.mon(12), items: [], routines: Routine.defaults))
        let input = Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: plan, items: [], settings: NudgeSettings(), prompts: PromptSettings())
        let morning = try XCTUnwrap(NudgePlanner.plan(input).first { $0.kind == .morning })
        XCTAssertEqual(morning.title, "Good morning")
        XCTAssertEqual(morning.body, "How are you feeling?")
        XCTAssertNil(morning.itemId)
    }

    func testFreeNowFiresOnceAndOnlyWithBudgetLeftAndNothingRunning() {
        var (plan, input, e) = setup(now: Fx.mon(17, 40))
        XCTAssertEqual(NudgePlanner.plan(input).first { $0.kind == .start }?.at, Fx.mon(17, 41), "free already: a minute from now")
        input.running = Entry(title: "Dinner", start: Fx.mon(17, 35), end: nil, category: CategoryTree.meals, source: .you)
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .start }, "something is running")
        input.running = nil
        input.freeNowAt = Fx.mon(16, 5)
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .start }, "it already fired today")
        input.freeNowAt = Fx.mon(16, 5, plusDays: -1)
        let again = NudgePlanner.plan(input).filter { $0.kind == .start }
        XCTAssertEqual(again.count, 1, "yesterday's doesn't count")
        var log = PromptLog()
        log.noteSent(again, now: Fx.mon(17, 40))
        XCTAssertEqual(log.freeNowAt, Fx.mon(17, 41))
        log.noteSent([], now: Fx.mon(17, 40).addingTimeInterval(30))
        XCTAssertNil(log.freeNowAt, "withdrawn before it fired: it hasn't been used up")
        log.noteSent(again, now: Fx.mon(17, 40))
        log.noteSent([], now: Fx.mon(18))
        XCTAssertEqual(log.freeNowAt, Fx.mon(17, 41), "fired: that was today's")
        let share = plan.days![0].share
        (plan, input, e) = setup(now: Fx.mon(17, 40), done: share)
        XCTAssertTrue(plan.days![0].isMet)
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .start }, "no budget left: nothing to start")
        XCTAssertTrue(NudgePlanner.plan(input).first { $0.kind == .closeDay }?.body.hasPrefix("Today's budget is met.") ?? false)
        _ = e
    }

    func testADeadlineIsOnlyAnnouncedWhenItNeedsADecision() {
        let (_, input, _) = setup(now: Fx.mon(12))
        XCTAssertFalse(NudgePlanner.plan(input).contains { $0.kind == .deadline }, "on pace: no deadline notification")
        let big = WorkItem(title: "Big", kind: .essay, due: Fx.mon(23, plusDays: 1), estimateMinutes: 900, importance: 5)
        let plan = Planner.plan(Fx.input(now: Fx.mon(12), items: [big], routines: Routine.defaults))
        var short = Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: plan, items: [big], settings: NudgeSettings(), prompts: PromptSettings())
        let d = NudgePlanner.plan(short).first { $0.kind == .deadline }
        XCTAssertEqual(d?.title, "Big needs a decision")
        XCTAssertEqual(d?.at, Fx.mon(18))
        XCTAssertTrue(d?.body.hasSuffix("Trim it, get more time, or drop it.") ?? false)
        let decision = FitDecisions.make(plan: plan, items: [big], now: Fx.mon(12))[0]
        short.dismissed = [decision.acknowledgeKey]
        XCTAssertFalse(NudgePlanner.plan(short).contains { $0.kind == .deadline }, "acknowledged: not again")
    }

    func testBedtimeAndLeavingArePushedUnlessALiveActivityIsUp() {
        var (_, input, _) = setup(now: Fx.mon(12))
        input.liveUntil = Fx.mon(12, plusDays: 1)
        XCTAssertFalse(NudgePlanner.plan(input).contains { [.bedtime, .leaveNow].contains($0.kind) }, "the Live Activity carries them")
        input.liveUntil = Fx.mon(20)
        XCTAssertEqual(Set(NudgePlanner.plan(input).filter { [.bedtime, .leaveNow].contains($0.kind) }.map(\.kind)), [.bedtime, .leaveNow],
                       "iOS ends the activity at 8 pm: after that a push is the fallback")
        input.liveUntil = nil
        XCTAssertTrue(NudgePlanner.plan(input).contains { $0.kind == .bedtime }, "v2.1: no activity is up, the normal state")
        input.prompts[.bedtime] = .notification
        XCTAssertTrue(NudgePlanner.plan(input).contains { $0.kind == .bedtime })
        input.prompts[.sessionStart] = .off
        input.prompts[.closeDay] = .off
        input.prompts[.paceBrief] = .off
        input.prompts[.leave] = .quiet
        XCTAssertEqual(NudgePlanner.plan(input).map(\.kind), [.bedtime])
    }

    func testAlarmsAreOptIn() {
        let e = essay()
        let plan = samplePlan(essay: e.id)
        XCTAssertTrue(NudgePlanner.alarms(Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: plan, items: [e], settings: NudgeSettings())).isEmpty)
        var p = Fx.v12Prompts
        for k in [PromptKind.bedtime, .leave, .missedStart] { p[k] = .alarm }
        let a = NudgePlanner.alarms(Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: plan, items: [e], settings: NudgeSettings(), prompts: p))
        XCTAssertEqual(a.map(\.kind), [.bedtime, .leave], "a forecast session never rings")
    }

    func testMoment() {
        let plan = samplePlan(essay: UUID())
        XCTAssertEqual(plan.moment(at: Fx.mon(16, 10)), .focus)
        XCTAssertEqual(plan.moment(at: Fx.mon(16, 45)), .breakTime)
        XCTAssertEqual(plan.moment(at: Fx.mon(19)), .free)
        XCTAssertEqual(plan.moment(at: Fx.mon(21, 45)), .windDown)
        XCTAssertEqual(plan.moment(at: Fx.mon(23)), .sleep)
    }

    func testPreferencesWithoutNudgesStillDecode() throws {
        let old = #"{"sleepNeedMinutes": 500}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.sleepNeedMinutes, 500)
        XCTAssertEqual(p.nudges, NudgeSettings())
        let partial = try JSONDecoder().decode(NudgeSettings.self, from: Data(#"{"level": "persistent"}"#.utf8))
        XCTAssertEqual(partial.level, .persistent)
    }

    func testTheDailyCapCountsWhatWasAlreadyDelivered() {
        let later = (0..<8).map { PlannedNudge(id: "plan.start.\($0)", kind: .start, at: Fx.mon(15 + $0), title: "t", body: "b") }
        var log = PromptLog()
        log.noteSent(Array(later.prefix(3)), now: Fx.mon(14))
        log.noteSent(Array(later.dropFirst(3)), now: Fx.mon(17, 30))
        let delivered = log.delivered(on: Fx.mon(12), now: Fx.mon(17, 30), calendar: Fx.cal)
        XCTAssertEqual(delivered, 3, "what fired before the reschedule is still counted")
        let (kept, dropped) = NudgePlanner.capped(Array(later.dropFirst(3)), cap: 6, delivered: (Fx.mon(17, 30), delivered), calendar: Fx.cal)
        XCTAssertEqual(kept.count, 3)
        XCTAssertEqual(dropped.count, 2)
    }

    func testScrollLogCountsSessionsPerApp() {
        var log = ScrollLog()
        log.opened("Instagram", at: Fx.mon(19), paused: true, calendar: cal)
        log.opened("Instagram", at: Fx.mon(19, 2), paused: false, calendar: cal)
        XCTAssertEqual(log.closed("Instagram", at: Fx.mon(19, 14)), 14)
        XCTAssertEqual(log.closed(at: Fx.mon(19, 20)), 0, "close without an open counts nothing")
        let d = log.today(Fx.mon(23), calendar: cal)
        XCTAssertEqual(d?.opens, 2)
        XCTAssertEqual(d?.pauses, 1)
        XCTAssertTrue(log.screenDays(before: Fx.mon(23), calendar: cal).isEmpty, "today isn't finished")
        XCTAssertEqual(log.screenDays(before: Fx.mon(8, plusDays: 1), calendar: cal).first?.distractingMinutes, 14)
    }

    func testUnclosedSessionWithIgnoredCheckInIsEstimated() {
        var log = ScrollLog()
        log.opened("Instagram", at: Fx.mon(20), paused: false, calendar: cal)
        log.checkInSent(at: Fx.mon(20, 10))
        log.resolve(now: Fx.mon(22))
        let s = log.sessions[0]
        XCTAssertEqual(s.endSource, .checkInIgnored)
        XCTAssertLessThanOrEqual(s.minutes ?? 99, ScrollLog.priorMinutes)
        XCTAssertTrue(s.isEstimated)
        log.opened("TikTok", at: Fx.mon(22, 30), paused: false, calendar: cal)
        log.resolve(now: Fx.mon(23, 59))
        XCTAssertEqual(log.sessions[1].endSource, .estimated)
        XCTAssertEqual(log.sessions[1].minutes, ScrollLog.priorMinutes)
    }

    func testEstimateLearnsTheTypicalSessionAndIsCapped() {
        var log = ScrollLog()
        for (k, m) in [12, 14, 16].enumerated() {
            log.opened("Instagram", at: Fx.mon(10 + k), paused: false, calendar: cal)
            log.closed("Instagram", at: Fx.mon(10 + k, m))
        }
        XCTAssertEqual(log.typicalMinutes("instagram"), 14)
        for k in 0..<3 {
            log.opened("Discord", at: Fx.mon(14 + k), paused: false, calendar: cal)
            log.closed(at: Fx.mon(14 + k, 55))
        }
        XCTAssertEqual(log.typicalMinutes("Discord"), ScrollLog.estimateCap)
        log.opened("Instagram", at: Fx.mon(19), paused: false, calendar: cal)
        log.checkInSent(at: Fx.mon(19, 10))
        log.checkInAnswered(stillScrolling: true, at: Fx.mon(19, 11))
        log.checkInSent(at: Fx.mon(19, 20))
        log.checkInAnswered(stillScrolling: false, at: Fx.mon(19, 21))
        XCTAssertEqual(log.sessions.last?.minutes, 14)
        XCTAssertEqual(log.sessions.last?.endSource, .checkIn)
    }

    func testOpeningMessagesEndsAnInstagramSession() {
        var log = ScrollLog()
        log.opened("Instagram", at: Fx.mon(19), paused: false, calendar: cal)
        XCTAssertEqual(log.ended(by: .otherApp, at: Fx.mon(19, 6)), 6)
        XCTAssertNil(log.open)
        XCTAssertTrue(log.measuresClosing)
    }

    func testSwitchingScrollingAppsSplitsTheSession() {
        var log = ScrollLog()
        log.opened("Instagram", at: Fx.mon(19), paused: false, calendar: cal)
        log.opened("Discord", at: Fx.mon(19, 20), paused: false, calendar: cal)
        log.closed("Discord", at: Fx.mon(19, 35))
        XCTAssertEqual(log.rawMinutes(on: Fx.mon(0), calendar: cal), ["Instagram": 20, "Discord": 15])
        XCTAssertEqual(log.sessions[0].endSource, .otherApp)
    }

    func testScreenshotCalibrationIsApplied() {
        var log = ScrollLog()
        log.opened("Instagram", at: Fx.mon(19), paused: false, calendar: cal)
        log.closed(at: Fx.mon(19, 56))
        log.opened("Instagram", at: Fx.mon(19, plusDays: 1), paused: false, calendar: cal)
        log.closed(at: Fx.mon(19, 28, plusDays: 1))
        let shot = ScreenDay(day: Fx.mon(0), distractingMinutes: 40, apps: [AppUsage(name: "Instagram", minutes: 40, distracting: true)],
                             source: "screenshot")
        log.calibrate(with: [shot], calendar: cal)
        XCTAssertEqual(log.overCount["Instagram"], 1.4)
        XCTAssertEqual(log.calibrationNotes, ["Shortcuts over-counts Instagram ~1.4×"])
        XCTAssertEqual(log.minutes(on: Fx.mon(0, plusDays: 1), calendar: cal)["Instagram"], 20, "28 / 1.4")
    }

    func testScreenshotsWinOverShortcutCounts() {
        let shot = ScreenDay(day: Fx.mon(0), distractingMinutes: 120, source: "screenshot")
        let measured = [ScreenDay(day: Fx.mon(0), distractingMinutes: 40, source: "shortcuts"),
                        ScreenDay(day: Fx.mon(0, plusDays: 1), distractingMinutes: 30, source: "shortcuts")]
        let merged = [shot].merging(measured: measured, calendar: cal)
        XCTAssertEqual(merged.map(\.distractingMinutes), [120, 30])
        let again = merged.merging(measured: [ScreenDay(day: Fx.mon(0, plusDays: 1), distractingMinutes: 35, source: "shortcuts")], calendar: cal)
        XCTAssertEqual(again.map(\.distractingMinutes), [120, 35])
    }

    func testTheCapKeepsTheDefaultsAndTheLiveActivityTakesStarts() {
        let cal = Fx.cal
        func n(_ id: String, _ k: NudgeKind, _ h: Int) -> PlannedNudge { PlannedNudge(id: id, kind: k, at: Fx.mon(h), title: id, body: "") }
        let xs = [n("close", .closeDay, 22), n("bed", .bedtime, 23), n("sleep", .sleepConfirm, 10), n("morning", .morning, 7),
                  n("go", .leaveNow, 9), n("s1", .start, 16), n("s2", .start, 18)]
        let (kept, _) = NudgePlanner.capped(xs, cap: 4, calendar: cal)
        XCTAssertEqual(Set(kept.map(\.id)), ["close", "morning", "s1", "s2"], "the three defaults are kept first")
        let (la, _) = NudgePlanner.capped(xs, cap: 5, liveActivity: true, calendar: cal)
        XCTAssertFalse(la.contains { $0.kind == .start })
        let (ending, _) = NudgePlanner.capped(xs, cap: 5, liveActivity: true, liveUntil: Fx.mon(17), calendar: cal)
        XCTAssertEqual(ending.filter { $0.kind == .start }.map(\.id), ["s2"], "after the Live Activity ends, starts are sent")
    }
}

final class TaskBoardTests: XCTestCase {
    let cal = Fx.cal
    let now = Fx.mon(12)

    func items() -> [WorkItem] {
        let project = WorkItem(title: "Science fair", kind: .project, subject: "science", due: Fx.mon(17, plusDays: 20), estimateMinutes: 300)
        return [
            WorkItem(title: "Late worksheet", kind: .assignment, subject: "Math", due: Fx.mon(9)),
            WorkItem(title: "Bio quiz", kind: .quiz, subject: "Bio", due: Fx.mon(14), topics: ["mitosis"]),
            WorkItem(title: "Read ch. 4", kind: .reading, subject: "English", due: Fx.mon(9, plusDays: 1)),
            WorkItem(title: "Essay draft", kind: .essay, subject: "English", due: Fx.mon(9, plusDays: 4)),
            project,
            WorkItem(title: "Science fair: build the model", kind: .project, due: Fx.mon(17, plusDays: 10),
                     estimateMinutes: 120, parentId: project.id),
            WorkItem(title: "Science fair: hypothesis", kind: .project, due: Fx.mon(17, plusDays: 3),
                     estimateMinutes: 60, isDone: true, doneAt: Fx.mon(10), parentId: project.id),
            WorkItem(title: "Old quiz", kind: .quiz, due: Fx.mon(9, plusDays: -2), isDone: true, doneAt: Fx.mon(9, plusDays: -2)),
        ]
    }

    func testDueBuckets() {
        let s = TaskBoard.sections(items: items(), grouping: .due, showDone: true, now: now, calendar: cal)
        XCTAssertEqual(s.map(\.title), ["Past Due", "Today", "Tomorrow", "Next 7 Days", "Later", "Done"])
        XCTAssertEqual(s[0].tone, .alert)
        XCTAssertEqual(s.last?.items.map(\.title), ["Old quiz"], "steps stay under their project")
        XCTAssertFalse(s.flatMap(\.items).contains { $0.parentId != nil })
        let hidden = TaskBoard.sections(items: items(), grouping: .due, showDone: false, now: now, calendar: cal)
        XCTAssertFalse(hidden.contains { $0.id == "done" })
    }

    func testSubjectAndKindGrouping() {
        let s = TaskBoard.sections(items: items(), grouping: .subject, showDone: false, now: now, calendar: cal)
        XCTAssertEqual(s.map(\.title), ["Math", "Bio", "English", "Science"])
        XCTAssertEqual(s.first { $0.title == "English" }?.items.map(\.title), ["Read ch. 4", "Essay draft"])
        let k = TaskBoard.sections(items: items(), grouping: .kind, showDone: false, now: now, calendar: cal)
        XCTAssertEqual(k.map(\.title), ["Assignments", "Quizzes", "Projects", "Essays", "Reading"])
    }

    func testSearchFindsProjectsByTheirSteps() {
        let s = TaskBoard.sections(items: items(), grouping: .due, query: "model", showDone: false, now: now, calendar: cal)
        XCTAssertEqual(s.flatMap(\.items).map(\.title), ["Science fair"])
        let t = TaskBoard.sections(items: items(), grouping: .due, query: "bio mitosis", showDone: false, now: now, calendar: cal)
        XCTAssertEqual(t.flatMap(\.items).map(\.title), ["Bio quiz"])
    }

    func testWorkLeftCountsOpenStepsAndTheFactor() {
        let all = items()
        let project = all[4]
        let steps = all.filter { $0.parentId == project.id }
        let logged = [Entry(title: "Build", start: Fx.mon(8), end: Fx.mon(8, 30), category: CategoryTree.studying, taskId: all[5].id,
                            source: .you, createdAt: Fx.mon(8, 30))]
        XCTAssertEqual(TaskBoard.minutesLeft(project, steps: steps, factor: 1, entries: logged, now: now), 90)
        XCTAssertEqual(TaskBoard.minutesLeft(all[3], steps: [], factor: 1.5, entries: [], now: now), 540)
        let sum = TaskBoard.summary(items: all, plan: .empty, factor: { _ in 1 }, now: now, calendar: cal, entries: logged)
        XCTAssertEqual(sum.open, 5)
        XCTAssertEqual(sum.pastDue, 1)
        XCTAssertEqual(sum.dueThisWeek, 3)
        XCTAssertEqual(sum.minutesPlanned, 0)
    }

    func testNextSessionIncludesSteps() {
        let all = items()
        let project = all[4], step = all[5]
        let b = PlannedBlock(kind: .work, start: Fx.mon(16), end: Fx.mon(16, 40), title: "Build", itemId: step.id)
        let plan = Plan(generatedAt: now, blocks: [b], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        XCTAssertEqual(TaskBoard.nextSession(for: project, steps: [step], plan: plan, now: now)?.id, b.id)
        let sum = TaskBoard.summary(items: all, plan: plan, factor: { _ in 1 }, now: now, calendar: cal, entries: [])
        XCTAssertEqual(sum.minutesPlanned, 40)
    }

}

extension NudgeTests {
    // MARK: v1.2 A8 / H4

    func testReplyCopyHasTextField() {
        let e = essay()
        var s = NudgeSettings(); s.level = .persistent
        let x = Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: samplePlan(essay: e.id), items: [e], settings: s)
        let prompts = TrackPrompts.plan(TrackPromptInput(now: Fx.mon(18), calendar: cal, entries: [], plan: samplePlan(essay: e.id),
                                                         buttons: ["Shower", "Gaming"]))
        let sleepEntry = Entry(title: "Sleep", start: Fx.mon(23, plusDays: -1), end: Fx.mon(7), category: CategoryTree.sleep, source: .sensor)
        let sleepQ = TrackPrompts.sleepQuestion(entries: [sleepEntry], now: Fx.mon(8), log: PromptLog(), calendar: cal)
        let all = NudgePlanner.plan(x) + prompts + [sleepQ].compactMap { $0 }
        XCTAssertFalse(prompts.isEmpty)
        XCTAssertNotNil(sleepQ)
        for n in all where NotificationCategory.invitesReply(n.title + " " + n.body) {
            XCTAssertEqual(n.kind.category?.takesText, true, "\(n.kind): “\(n.body)” invites a reply without a text field")
        }
        for k in NudgeKind.allCases where k.category?.takesText == true {
            XCTAssertTrue([.checkIn, .untracked, .sleepConfirm, .question].contains(k))
        }
    }
}


final class TrackPromptTests: XCTestCase {
    let cal = Fx.cal

    func plan() -> Plan {
        let wind = PlannedBlock(kind: .windDown, start: Fx.mon(21, 30), end: Fx.mon(22), title: "Wind down")
        let sleep = PlannedBlock(kind: .sleep, start: Fx.mon(22), end: Fx.mon(7, plusDays: 1), title: "Sleep")
        let study = PlannedBlock(kind: .work, start: Fx.mon(19), end: Fx.mon(19, 45), title: "Essay")
        let wake = WakePlan(day: Fx.mon(0), wake: Fx.mon(7), leaveBy: nil, firstCommitment: nil, reason: "")
        return Plan(generatedAt: Fx.mon(7), blocks: [study, wind, sleep], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0,
                    loadFactor: 1, wakePlans: [wake])
    }

    func x(_ now: Date, _ entries: [Entry], log: PromptLog = PromptLog()) -> TrackPromptInput {
        TrackPromptInput(now: now, calendar: cal, entries: Fx.timetable.filter { $0.title == "School" } + entries, plan: plan(), log: log,
                         buttons: ["Shower", "Gaming", "Homework", "Walk"])
    }

    func testFirstAt12MinutesThenEvery30() {
        // School ends 15:00; nothing tracked after. At 15:10 the first prompt is set for 15:12, then 15:42.
        let p = TrackPrompts.plan(x(Fx.mon(15, 10), []))
        let live = p.filter { $0.id.hasPrefix("track.live") }
        XCTAssertEqual(live.map(\.at), [Fx.mon(15, 12), Fx.mon(15, 42)])
        XCTAssertEqual(live[0].title, "What are you up to?")
        XCTAssertEqual(live[0].actions, ["Shower", "Gaming", "Homework"])
        XCTAssertTrue(live[0].body.contains("since 15:00"))
    }

    func testCountsFromWhatEndsLaterAndSkipsQuietTimes() {
        // At 13:00 school covers until 15:00: the prompts are already lined up after it.
        XCTAssertEqual(TrackPrompts.plan(x(Fx.mon(13), [])).filter { $0.id.hasPrefix("track.live") }.map(\.at),
                       [Fx.mon(15, 12), Fx.mon(15, 42)])
        // Gaming 18:00–18:40, then the planned essay at 19:00 and wind-down: nothing to ask at 19:05 (study) or 21:40.
        let p = TrackPrompts.plan(x(Fx.mon(18, 50), [Fx.told("Gaming", Fx.mon(18), Fx.mon(18, 40))]))
        XCTAssertTrue(p.filter { $0.id.hasPrefix("track.live") }.allSatisfy { !(Fx.mon(19)..<Fx.mon(19, 45)).contains($0.at) })
        let late = TrackPrompts.plan(x(Fx.mon(21, 20), [Fx.told("TV", Fx.mon(20), Fx.mon(21, 30))]))
        XCTAssertTrue(late.filter { $0.id.hasPrefix("track.live") }.isEmpty, "wind-down and sleep are quiet")
    }

    func testRunningEntryMeansNoPromptAndStartingCancels() {
        let p = TrackPrompts.plan(x(Fx.mon(16), [Fx.told("Gaming", Fx.mon(15, 30), nil)]))
        XCTAssertTrue(p.filter { $0.id.hasPrefix("track.live") }.isEmpty)
    }

    func testTwoIgnoredStopsItForTheDay() {
        var log = PromptLog()
        log.asked = [.init(at: Fx.mon(15, 25), stretchStart: Fx.mon(15), past: false), .init(at: Fx.mon(15, 55), stretchStart: Fx.mon(15), past: false)]
        XCTAssertTrue(TrackPrompts.plan(x(Fx.mon(16, 10), [], log: log)).filter { $0.id.hasPrefix("track.live") }.isEmpty)
        log.answered = [Fx.mon(16)]
        XCTAssertFalse(TrackPrompts.plan(x(Fx.mon(16, 10), [], log: log)).filter { $0.id.hasPrefix("track.live") }.isEmpty,
                       "an answer resets it")
        XCTAssertEqual(log.ignoredInARow(now: Fx.mon(16, 10, plusDays: 1), calendar: cal), 0, "a new day starts fresh")
    }

    func testPastStretchIsAskedOnceInThePastTense() {
        let es = [Fx.told("Homework", Fx.mon(16, 30), Fx.mon(17, 30))]
        let p = TrackPrompts.plan(x(Fx.mon(17, 40), es))
        let past = p.first { $0.id == "track.past" }
        XCTAssertEqual(past?.title, "Nothing logged 15:00–16:30")
        XCTAssertEqual(past?.window, DateInterval(start: Fx.mon(15), end: Fx.mon(16, 30)))
        var log = PromptLog()
        log.asked = [.init(at: Fx.mon(17, 41), stretchStart: Fx.mon(15), past: true)]
        XCTAssertNil(TrackPrompts.plan(x(Fx.mon(17, 50), es, log: log)).first { $0.id == "track.past" })
    }

    func testSleepQuestionOnlyWhenNothingMeasuredIt() {
        let est = Entry(title: "Sleep", start: Fx.mon(23, 20, plusDays: -1), end: Fx.mon(7, 5), category: CategoryTree.sleep, source: .sensor)
        let q = TrackPrompts.sleepQuestion(entries: [est], now: Fx.mon(8), log: PromptLog(), calendar: cal)
        XCTAssertEqual(q?.title, "Slept about 23:20–7:05?")
        XCTAssertEqual(q?.at, Fx.mon(10))
        let health = Entry(title: "Sleep", start: Fx.mon(23, plusDays: -1), end: Fx.mon(7), category: CategoryTree.sleep, source: .health)
        XCTAssertNil(TrackPrompts.sleepQuestion(entries: [est, health], now: Fx.mon(8), log: PromptLog(), calendar: cal))
        var log = PromptLog(); log.sleepAnswered = ["2026-11-16"]
        XCTAssertNil(TrackPrompts.sleepQuestion(entries: [est], now: Fx.mon(8), log: log, calendar: cal))
        XCTAssertNil(TrackPrompts.sleepQuestion(entries: [est], now: Fx.mon(11), log: PromptLog(), calendar: cal), "past 10:00")
    }
}

final class TaskNotificationTests: XCTestCase {
    let cal = Fx.cal

    private func plan(study: Bool) -> (Plan, WorkItem) {
        let hw = WorkItem(title: "Math set", kind: .assignment, due: Fx.mon(23, plusDays: 2), estimateMinutes: 60)
        var blocks = [PlannedBlock(kind: .sleep, start: Fx.mon(22), end: Fx.mon(7, plusDays: 1), title: "Sleep")]
        if study {
            blocks.append(PlannedBlock(kind: .work, start: Fx.mon(16, plusDays: 1), end: Fx.mon(16, 40, plusDays: 1), title: "Math set", itemId: hw.id))
            blocks.append(PlannedBlock(kind: .work, start: Fx.mon(19, plusDays: 1), end: Fx.mon(19, 20, plusDays: 1), title: "Math set", itemId: hw.id))
        }
        let wake = WakePlan(day: Fx.mon(0, plusDays: 1), wake: Fx.mon(7, plusDays: 1), leaveBy: Fx.mon(8, plusDays: 1),
                            firstCommitment: Fx.mon(8, 30, plusDays: 1), reason: "School")
        return (Plan(generatedAt: Fx.mon(21), blocks: blocks, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1,
                     wakePlans: [wake]), hw)
    }

    func testTheMorningOnlyAsksMoodWhenNothingIsAsked() {
        let (empty, hw) = plan(study: false)
        let morning = NudgePlanner.plan(Fx.nudgeInput(now: Fx.mon(21), calendar: cal, plan: empty, items: [hw], settings: NudgeSettings(),
                                                      prompts: PromptSettings())).first { $0.kind == .morning }
        XCTAssertEqual(morning?.body, "How are you feeling?", "v2.1 §9: no brief, still the day's first tap")
    }

    func testSundayReviewOnlyOnceTheWeekIsDone() {
        let sunday = Fx.mon(8, plusDays: 6)
        let (p, hw) = plan(study: false)
        var input = Fx.nudgeInput(now: sunday, calendar: cal, plan: p, items: [hw], settings: NudgeSettings(), prompts: PromptSettings())
        input.weekWorkMinutes = 750
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .weeklyReview }, "not one of the three defaults")
        input.prompts[.weeklyReview] = .notification
        let review = NudgePlanner.plan(input).first { $0.kind == .weeklyReview }
        XCTAssertEqual(review?.at, Fx.mon(10, plusDays: 6))
        XCTAssertEqual(review?.body, "You spent 13 hours being productive this week.")
        XCTAssertEqual(review?.deeplink, "productium://review")
        input.now = Fx.mon(8, plusDays: 5)
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .weeklyReview }, "Saturday isn't over")
    }
}

final class DSTNudgeTests: XCTestCase {
    let cal = Fx.cal

    /// Intentions, the evening-before deadline and Sunday's review stay on the clock on the morning the clocks change.
    func testNudgesKeepTheirClockTimes() {
        for now in [Fx.at(2026, 3, 8, 1), Fx.at(2026, 11, 1, 0, 30)] {
            let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
            let item = WorkItem(title: "Essay", kind: .essay, due: cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)!, estimateMinutes: 60)
            var input = Fx.nudgeInput(now: now, calendar: cal, plan: .empty, items: [item], settings: NudgeSettings())
            input.weekWorkMinutes = 600
            let n = NudgePlanner.plan(input)
            func at(_ prefix: String) -> String? { n.first { $0.id.hasPrefix(prefix) }.map { TimeText.clock($0.at, cal) } }
            input.prompts[.weeklyReview] = .notification
            XCTAssertEqual(NudgePlanner.plan(input).first { $0.id.hasPrefix("plan.review.") }.map { TimeText.clock($0.at, cal) }, "10:00")
            XCTAssertNil(at("plan.review."), "off by default")
        }
    }

    func testTrackPromptsKeepClockHoursAcrossDST() {
        for (y, m, d) in [(2026, 3, 8), (2026, 11, 1)] {
            func t(_ h: Int, _ mi: Int = 0) -> Date { Fx.at(y, m, d, h, mi) }
            let late = TrackPromptInput(now: t(22, 25), calendar: cal, entries: [Fx.told("Gaming", t(21), t(22, 20))], plan: .empty)
            XCTAssertEqual(TrackPrompts.plan(late).filter { $0.id.hasPrefix("track.live") }.map { TimeText.clock($0.at, cal) }, ["22:32"],
                           "quiet from 23:00 on the clock")
            // Without a planned wake, the day starts at 7:00 on the clock.
            let morning = TrackPromptInput(now: t(8, 35), calendar: cal,
                                           entries: [Fx.told("Shower", t(6), t(7)), Fx.told("Breakfast", t(7, 40), t(8, 30))], plan: .empty)
            XCTAssertEqual(TrackPrompts.plan(morning).first { $0.id == "track.past" }?.title, "Nothing logged 7:00–7:40")
            let early = TrackPromptInput(now: t(7, 35), calendar: cal,
                                         entries: [Fx.told("Shower", t(5, 30), t(6, 5)), Fx.told("Breakfast", t(6, 40), t(7, 30))], plan: .empty)
            XCTAssertNil(TrackPrompts.plan(early).first { $0.id == "track.past" }, "6:05–6:40 is before 7:00")
            let est = Entry(title: "Sleep", start: cal.date(byAdding: .day, value: -1, to: t(23, 20))!, end: t(7, 5), category: CategoryTree.sleep, source: .sensor)
            let q = TrackPrompts.sleepQuestion(entries: [est], now: t(8), log: PromptLog(), calendar: cal)
            XCTAssertEqual(q?.at, t(10))
            XCTAssertEqual(q?.title, "Slept about 23:20–7:05?")
        }
    }
}
