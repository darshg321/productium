import XCTest
@testable import ProductiumCore

final class V18RecoveryTests: XCTestCase {
    func testARecentServerCopyNeedsNoFolder() {
        let now = Fx.mon(12)
        var x = SetupProblems.Input(now: now)
        x.serverConnected = true
        x.serverBackupAt = now.addingTimeInterval(-3600)
        XCTAssertFalse(SetupProblems.find(x).contains { $0.id == "backups" })
        x.serverBackupAt = now.addingTimeInterval(-4 * 86400)
        XCTAssertEqual(SetupProblems.find(x).first { $0.id == "backups" }?.fix, .backupSettings)
        x.hasFolder = true
        XCTAssertFalse(SetupProblems.find(x).contains { $0.id == "backups" }, "an export folder still recovers")
    }

    func testNoServerKeyIsTheProblemNotTheFolder() {
        let x = SetupProblems.Input(now: Fx.mon(12))
        let card = SetupProblems.find(x).first { $0.id == "backups" }
        XCTAssertTrue(card?.message.contains("API key") ?? false)
        XCTAssertFalse(card?.message.contains("iCloud") ?? true)
    }
}

final class V18FitDecisionTests: XCTestCase {
    let now = Fx.mon(15, 30)

    private func essay() -> (WorkItem, [WorkItem]) {
        let root = WorkItem(title: "Uni essay", kind: .essay, due: Fx.mon(9, 0, plusDays: 2), estimateMinutes: 30, importance: 4)
        let steps = ["Brainstorm", "Draft", "Revise"].enumerated().map { i, t in
            var s = WorkItem(title: "Uni essay: \(t)", kind: .essay, due: Fx.mon(9, 0, plusDays: 1 + i / 2), estimateMinutes: 240, importance: 4)
            s.parentId = root.id
            return s
        }
        return (root, steps)
    }

    func testStepsOfOneProjectAreOneDecision() {
        let (root, steps) = essay()
        let items = [root] + steps
        let plan = Planner.plan(Fx.input(now: now, items: items))
        let ds = FitDecisions.make(plan: plan, items: items, now: now)
        XCTAssertEqual(ds.count, 1, "\(plan.shortfalls)")
        XCTAssertEqual(ds[0].id, root.id)
        XCTAssertGreaterThan(ds[0].items.count, 1)
        XCTAssertTrue(ds[0].message(now: now, calendar: Fx.cal).contains("“Uni essay”"))
        XCTAssertFalse(plan.warnings.contains { $0.message.contains("doesn't fit") }, "no Heads Up per step")
    }

    func testAcknowledgedComesBackOnlyWhenWorse() {
        let id = UUID()
        func d(_ m: Int) -> FitDecision { FitDecision(id: id, title: "X", deadline: now, minutes: m, items: [id], critical: false) }
        let dismissed: Set<String> = [d(100).acknowledgeKey]
        XCTAssertTrue(FitDecisions.showing([d(120)], dismissed: dismissed, today: "2026-11-16").isEmpty, "same band")
        XCTAssertTrue(FitDecisions.showing([d(40)], dismissed: dismissed, today: "2026-11-16").isEmpty, "better")
        XCTAssertEqual(FitDecisions.showing([d(200)], dismissed: dismissed, today: "2026-11-16").count, 1, "materially worse")
        let snoozed: Set<String> = [d(40).snoozeKey(on: "2026-11-16")]
        XCTAssertTrue(FitDecisions.showing([d(40)], dismissed: snoozed, today: "2026-11-16").isEmpty)
        XCTAssertEqual(FitDecisions.showing([d(40)], dismissed: snoozed, today: "2026-11-17").count, 1)
    }

    func testOptionsSayWhichOnesMakeItFit() {
        let (root, steps) = essay()
        let input = Fx.input(now: now, items: [root] + steps)
        let plan = Planner.plan(input)
        let d = FitDecisions.make(plan: plan, items: input.items, now: now)[0]
        let outcomes = FitDecisions.outcomes(for: d, input: input, shortfalls: plan.shortfalls)
        XCTAssertEqual(outcomes.map(\.option), [.shorten, .moveDue, .meals, .sleep])
        XCTAssertLessThan(outcomes[0].remaining, d.minutes / 4, "cutting scope by the shortfall nearly fits")
        XCTAssertLessThanOrEqual(outcomes[3].remaining, d.minutes)
    }

    func testShorterMealsOnlyBeforeTheDeadline() {
        var hw = WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 1), estimateMinutes: 30)
        hw.mealMinutes = 15
        let plan = Planner.plan(Fx.input(now: Fx.mon(7), items: [hw]))
        let dinners = plan.blocks.filter { $0.kind == .meal && $0.title == "Dinner" }.sorted { $0.start < $1.start }
        XCTAssertEqual(dinners.first?.minutes, 15)
        XCTAssertGreaterThan(dinners.last?.minutes ?? 0, 15, "after it's due, meals are back to usual")
    }
}

final class V18ProjectChainTests: XCTestCase {
    func testStepsAfterAShortStepAreStillPlannedOrReported() {
        let now = Fx.mon(15, 30)
        let root = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(9, 0, plusDays: 4), estimateMinutes: 30)
        var a = WorkItem(title: "Essay: Draft", kind: .essay, due: Fx.mon(9, 0, plusDays: 1), estimateMinutes: 600, createdAt: Fx.mon(8))
        var b = WorkItem(title: "Essay: Revise", kind: .essay, due: Fx.mon(9, 0, plusDays: 4), estimateMinutes: 60, createdAt: Fx.mon(9))
        a.parentId = root.id
        b.parentId = root.id
        let plan = Planner.plan(Fx.input(now: now, items: [root, a, b]))
        XCTAssertGreaterThan(plan.shortfalls[a.id] ?? 0, 0)
        XCTAssertFalse(plan.study(for: b.id).isEmpty, "the next step isn't dropped")
    }
}

final class V18PlanChangeTests: XCTestCase {
    func testOnlyMaterialMovesCount() {
        let id = UUID()
        func block(_ h: Int, _ m: Int) -> PlannedBlock {
            PlannedBlock(kind: .work, start: Fx.mon(h, m), end: Fx.mon(h + 1, m), title: "HW", itemId: id)
        }
        func plan(_ bs: [PlannedBlock]) -> Plan {
            Plan(generatedAt: Fx.mon(9), blocks: bs, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        }
        XCTAssertEqual(PlanChange.moved(from: plan([block(16, 0)]), to: plan([block(16, 10)]), now: Fx.mon(9)), 0)
        XCTAssertEqual(PlanChange.moved(from: plan([block(16, 0)]), to: plan([block(18, 0)]), now: Fx.mon(9)), 2)
        XCTAssertEqual(PlanChange.moved(from: plan([]), to: plan([block(18, 0)]), now: Fx.mon(9)), 1)
    }
}

final class V18NotificationTests: XCTestCase {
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

    func testOneBriefBeforeWakeWithOnlyWhatTodayNeeds() {
        let (p, hw) = plan(study: true)
        let n = NudgePlanner.plan(NudgeInput(now: Fx.mon(21), calendar: cal, plan: p, items: [hw], settings: NudgeSettings(),
                                             prompts: PromptSettings()))
        XCTAssertEqual(n.map(\.kind), [.morning], "nothing else by default: \(n.map(\.title))")
        XCTAssertEqual(n[0].at, Fx.mon(6, 50, plusDays: 1))
        XCTAssertTrue(n[0].body.contains("Math set · 1h"), n[0].body)
        let (empty, _) = plan(study: false)
        XCTAssertTrue(NudgePlanner.plan(NudgeInput(now: Fx.mon(21), calendar: cal, plan: empty, items: [hw], settings: NudgeSettings(),
                                                   prompts: PromptSettings())).isEmpty, "skipped when nothing is needed")
    }

    func testSundayReviewOnlyOnceTheWeekIsDone() {
        let sunday = Fx.mon(8, plusDays: 6)
        let (p, hw) = plan(study: false)
        var input = NudgeInput(now: sunday, calendar: cal, plan: p, items: [hw], settings: NudgeSettings(), prompts: PromptSettings())
        input.weekWorkMinutes = 750
        let review = NudgePlanner.plan(input).first { $0.kind == .weeklyReview }
        XCTAssertEqual(review?.at, Fx.mon(10, plusDays: 6))
        XCTAssertEqual(review?.body, "You spent 13 hours being productive this week.")
        XCTAssertEqual(review?.deeplink, "productium://review")
        input.now = Fx.mon(8, plusDays: 5)
        XCTAssertNil(NudgePlanner.plan(input).first { $0.kind == .weeklyReview }, "Saturday isn't over")
    }
}

final class V18ActivityIdentityTests: XCTestCase {
    func testWordingsOfOneActivityShareAnIdentityButSimilarSpellingsDont() {
        XCTAssertEqual(ActivityIdentity.key("Get ready"), ActivityIdentity.key("Getting ready"))
        XCTAssertEqual(ActivityIdentity.key("getting  READY!"), ActivityIdentity.key("Get ready"))
        XCTAssertNotEqual(ActivityIdentity.key("Reading"), ActivityIdentity.key("Riding"))
        XCTAssertNotEqual(ActivityIdentity.key("Coding"), ActivityIdentity.key("Cooking"), "spelling alone never merges")
    }

    func testDuplicateButtonsMergeIntoTheOneYouShaped() {
        var grid = QuickStarts()
        grid.seedTemplates(at: Fx.mon(8))
        let mine = QuickStart(title: "Get ready", category: CategoryTree.gettingReady, createdAt: Fx.mon(9))
        grid.buttons.append(mine)
        let entries = (0..<3).map { i in
            Entry(title: "Get ready", start: Fx.mon(7, plusDays: -i), end: Fx.mon(7, 30, plusDays: -i), category: CategoryTree.gettingReady, source: .you)
        }
        let merged = ActivityIdentity.mergeDuplicates(&grid, entries: entries)
        XCTAssertEqual(merged, ["Get ready → Getting ready"])
        let live = grid.live.filter { ActivityIdentity.key($0.title) == ActivityIdentity.key("Get ready") }
        XCTAssertEqual(live.map(\.title), ["Getting ready"])
        XCTAssertEqual(grid.button(for: "Get ready")?.title, "Getting ready")
        XCTAssertEqual(TaskMatch.button(for: "get ready", in: grid.live)?.title, "Getting ready")
        XCTAssertEqual(grid.lastUse(entries)[live[0].id], Fx.mon(7), "history under either wording counts")
    }

    func testStartingANewWordingDoesntMakeASecondButton() {
        var grid = QuickStarts()
        grid.seedTemplates(at: Fx.mon(8))
        let count = grid.buttons.count
        let e = Entry(title: "Get ready", start: Fx.mon(7), end: nil, category: CategoryTree.gettingReady, source: .you)
        XCTAssertEqual(grid.noteStart(e, at: Fx.mon(7))?.title, "Getting ready")
        XCTAssertEqual(grid.buttons.count, count)
    }

    func testMigrationMergesThem() throws {
        var s = AppState()
        s.quickStarts.seedTemplates(at: Fx.mon(8))
        s.quickStarts.buttons.append(QuickStart(title: "Get ready", category: CategoryTree.gettingReady, createdAt: Fx.mon(9)))
        s.schema = 14
        Migrations.upgrade(&s, from: 14, now: Fx.mon(12))
        XCTAssertEqual(s.quickStarts.live.filter { $0.category == CategoryTree.gettingReady }.count, 1)
    }
}

final class V18CommuteTests: XCTestCase {
    let cal = Fx.cal

    func testWalksBoundTheTripBothWays() {
        let walk = { (h: Int, m: Int, mins: Int) in
            MotionSpan(start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(mins) * 60), kind: .walking, confidence: 2)
        }
        let motion = [walk(8, 0, 20), walk(12, 0, 6), walk(15, 10, 22), walk(15, 40, 3)]
        let w = SchoolCommute.walks(motion, day: Days.dayInterval(Fx.mon(12), cal), now: Fx.mon(17), schoolEnd: Fx.mon(15),
                                    leaving: { SchoolLeaveWindow().contains($0, calendar: self.cal) })
        XCTAssertEqual(w.toSchool?.start, Fx.mon(8))
        XCTAssertEqual(w.home?.start, Fx.mon(15, 10))
        var es: [Entry] = []
        SchoolCommute.record(from: w.home!.start, to: w.home!.end, towardSchool: false, entries: &es)
        XCTAssertEqual(es.first?.note, "From school")
    }

    func testTheUsualTripPicksTheWalkHome() {
        let walk = { (h: Int, m: Int, mins: Int) in
            MotionSpan(start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(mins) * 60), kind: .walking, confidence: 2)
        }
        let motion = [walk(15, 5, 40), walk(15, 50, 18)]
        let walks = { (usual: ClosedRange<Int>?) in
            SchoolCommute.walks(motion, day: Days.dayInterval(Fx.mon(12), self.cal), now: Fx.mon(17), schoolEnd: Fx.mon(15),
                                leaving: { SchoolLeaveWindow().contains($0, calendar: self.cal) }, usual: (nil, usual))
        }
        XCTAssertEqual(walks(15...20).home?.start, Fx.mon(15, 50), "a 40-minute wander isn't the usual walk home")
        XCTAssertEqual(walks(nil).home?.start, Fx.mon(15, 5), "without a usual range, the longest")
    }

    func testATripHomeWithItsDirectionIsLearnedOutsideTheWindow() {
        var es = Fx.timetable
        for d in [1, 3] {
            es.append(Entry(title: "Commute", start: Fx.mon(15, 45, plusDays: d), end: Fx.mon(16, 3, plusDays: d),
                            category: CategoryTree.travel, note: "From school", source: .sensor, createdAt: Fx.mon(16, 3, plusDays: d)))
        }
        let r = Routine.fromLog(es, tree: CategoryTree(), now: Fx.mon(12, plusDays: 6), calendar: cal)
        XCTAssertEqual(r.first { $0.id == "from_school" }?.samples, [18, 18])
        XCTAssertEqual(r.first { $0.id == "to_school" }?.samples, [])
    }

    func testAWalkOwnsItsTimeWhenAnAppIsOpen() {
        let walk = Entry(title: "Commute", start: Fx.mon(15, 10), end: Fx.mon(15, 30), category: CategoryTree.travel, source: .sensor,
                         createdAt: Fx.mon(15, 30))
        let scroll = Entry(title: "Instagram", start: Fx.mon(15, 15), end: Fx.mon(15, 25), category: CategoryTree.scrolling, source: .sensor,
                           createdAt: Fx.mon(15, 40))
        let log = TimeLog.past([walk, scroll], in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
        XCTAssertFalse(log.contains { $0.entry?.entry.id == scroll.id })
        XCTAssertEqual(log.filter { $0.entry?.entry.id == walk.id }.reduce(0) { $0 + $1.minutes }, 20)
        let alone = TimeLog.past([scroll], in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
        XCTAssertTrue(alone.contains { $0.entry?.entry.id == scroll.id }, "phone use alone is still logged, no walk invented")
    }
}

final class V18AutomaticLogTests: XCTestCase {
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
        let log = TimeLog.past(s.entries, in: DateInterval(start: Fx.mon(15), end: Fx.mon(16)), now: Fx.mon(16), calendar: cal)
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

final class V18TaskProgressTests: XCTestCase {
    private func session(_ task: UUID, _ h: Int, _ mins: Int, end: Bool = true) -> Entry {
        Entry(title: "Hamlet", start: Fx.mon(h), end: end ? Fx.mon(h).addingTimeInterval(Double(mins) * 60) : nil,
              category: CategoryTree.studying, taskId: task, source: .you, createdAt: Fx.mon(h).addingTimeInterval(Double(mins) * 60))
    }

    func testLoggedWorkComesOffWhatsPlanned() {
        let item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        let es = [session(item.id, 16, 84)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: es, now: Fx.mon(19)), 276)
        let plan = Planner.plan(Fx.input(now: Fx.mon(19), items: [item], entries: es))
        XCTAssertEqual(plan.study(for: item.id).reduce(0) { $0 + $1.minutes }, 276)
        let over = [session(item.id, 9, 400)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: over, now: Fx.mon(19)), TaskProgress.overrunMinutes, "open means not finished")
    }

    func testAskedOnceAfterStoppingNeverWhileWorking() {
        var item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        XCTAssertNil(TaskProgress.toAsk(entries: [session(item.id, 16, 0, end: false)], items: [item], now: Fx.mon(16, 40)), "still working")
        let es = [session(item.id, 16, 60)]
        XCTAssertEqual(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(17, 5))?.taskId, item.id)
        XCTAssertNil(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(21)), "too long ago")
        TaskProgress.answer(&item, choice: nil, left: nil, entries: es, now: Fx.mon(17, 6))
        XCTAssertNil(TaskProgress.toAsk(entries: es, items: [item], now: Fx.mon(17, 10)), "skipped is answered")
        XCTAssertEqual(item.estimateMinutes, 360, "skipping changes nothing")
    }

    func testALongerAnswerIsUsedAndTheOriginalKept() {
        var item = WorkItem(title: "Hamlet", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 120)
        let es = [session(item.id, 16, 90)]
        TaskProgress.answer(&item, choice: .half, entries: es, now: Fx.mon(17, 35))
        XCTAssertEqual(item.progress?.minutes, 90, "half done after 90 min: 90 more, not the 30 the estimate says")
        XCTAssertEqual(item.estimateMinutes, 180)
        XCTAssertEqual(item.originalEstimate, 120)
        let later = es + [session(item.id, 19, 30)]
        XCTAssertEqual(TaskProgress.remaining(item, entries: later, now: Fx.mon(20)), 60, "work after the answer comes off it")
        TaskProgress.answer(&item, left: 200, entries: later, now: Fx.mon(20))
        XCTAssertEqual(item.estimateMinutes, 320, "a typed time left is used as it is")
        XCTAssertEqual(item.originalEstimate, 120)
    }
}

final class V18WeekMarginTests: XCTestCase {
    func testSpreadOutWorkStartsEarlierRatherThanNotFitting() {
        let item = WorkItem(title: "Report", kind: .project, due: Fx.mon(12, 0, plusDays: 6), estimateMinutes: 400)
        let away = (2...6).map { d in Entry(title: "Trip", start: Fx.mon(0, 0, plusDays: d), end: Fx.mon(23, 30, plusDays: d),
                                            category: CategoryTree.extracurricular, source: .you) }
        let plan = Planner.plan(Fx.input(now: Fx.mon(9), items: [item], entries: away))
        XCTAssertNil(plan.shortfalls[item.id])
        XCTAssertEqual(plan.minutes(for: item.id), 400)
    }

    func testAHardDayIsLighterOnlyWhenTheWeekHasRoom() {
        let rough = [MoodEntry(at: Fx.mon(6, 55), mood: 2)]
        func monday(_ p: Plan) -> Int { p.blocks(on: Fx.mon(12), calendar: Fx.cal).filter(\.isStudy).reduce(0) { $0 + $1.minutes } }
        let roomy = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        XCTAssertLessThan(monday(Planner.plan(Fx.input(now: Fx.mon(7), items: roomy, moods: rough))),
                          monday(Planner.plan(Fx.input(now: Fx.mon(7), items: roomy))))
        let tight = [WorkItem(title: "HW", kind: .assignment, due: Fx.mon(22, 0), estimateMinutes: 150)]
        let base = Planner.plan(Fx.input(now: Fx.mon(7), items: tight))
        let hard = Planner.plan(Fx.input(now: Fx.mon(7), items: tight, moods: rough))
        XCTAssertEqual(monday(hard), monday(base))
        XCTAssertEqual(hard.blocks.filter(\.usesFreeTime).count, base.blocks.filter(\.usesFreeTime).count)
        XCTAssertTrue(hard.warnings.contains { $0.message.contains("no room") })
    }

    func testWorkTheHighEstimateNeedsStartsTodayOnlyWhenTheWeekIsShort() {
        func monday(upper: Int) -> Int {
            var a = WorkItem(title: "Project", kind: .project, due: Fx.mon(23, plusDays: 6), estimateMinutes: 300)
            a.estimateBounds = EstimateBounds(lower: 200, likely: 300, upper: upper)
            return Planner.plan(Fx.input(now: Fx.mon(9), items: [a], entries: []))
                .blocks(on: Fx.mon(12), calendar: Fx.cal).filter(\.isStudy).reduce(0) { $0 + $1.minutes }
        }
        XCTAssertGreaterThan(monday(upper: 1500), monday(upper: 400))
    }
}

final class V18NeighborhoodTests: XCTestCase {
    func testDoingBFirstOnlyChangesBsSessions() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 240)
        let b = WorkItem(title: "B", kind: .assignment, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let before = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [a, b]))
        var input = Fx.input(now: Fx.mon(17), items: [a, b])
        input.entries.append(Entry(title: "B", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying,
                                   taskId: b.id, source: .you, createdAt: Fx.mon(17)))
        input.previous = before.blocks.filter { $0.isStudy && $0.start >= input.now }
        let after = Planner.plan(input)
        func starts(_ p: Plan, _ id: UUID) -> [Date] { p.study(for: id).filter { $0.start >= input.now }.map(\.start) }
        XCTAssertEqual(starts(after, a.id), starts(before, a.id))
        XCTAssertEqual(after.minutes(for: b.id), 60)
        XCTAssertTrue(Set(starts(after, b.id)).isSubset(of: starts(before, b.id)))
        XCTAssertFalse(starts(after, b.id).contains(starts(before, b.id).min()!), "the nearest B session is the one freed")
        XCTAssertLessThan(PlanChange.moved(from: before, to: after, now: input.now),
                          PlanChange.moved(from: before, to: Planner.plan({ var i = input; i.previous = []; return i }()), now: input.now))
    }

    func testANewUrgentTaskIsntCrowdedOutByTheOldPlan() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 600)
        let before = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [a]))
        let urgent = WorkItem(title: "Urgent", kind: .assignment, due: Fx.mon(22), estimateMinutes: 120, importance: 5)
        var input = Fx.input(now: Fx.mon(15, 30), items: [a, urgent])
        input.previous = before.blocks.filter(\.isStudy)
        let fresh = Planner.plan({ var i = input; i.previous = []; return i }())
        XCTAssertLessThanOrEqual(Planner.squeeze(Planner.plan(input)), Planner.squeeze(fresh))
    }
}
