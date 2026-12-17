import XCTest
@testable import ProductiumCore

final class PlannerTests: XCTestCase {
    let cal = Fx.cal

    func testProjectStepsFollowTheirCreationOrderEvenWhenOverdue() throws {
        let now = Fx.mon(7)
        for firstDue in [Fx.mon(22), Fx.mon(1)] {
            let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(22, plusDays: 5), estimateMinutes: 60)
            let steps = [firstDue, Fx.mon(22, plusDays: 3), Fx.mon(22, plusDays: 2)].enumerated().map { i, due in
                var step = WorkItem(title: "Step \(i)", kind: .assignment, due: due, estimateMinutes: 30)
                step.parentId = parent.id
                step.createdAt = now.addingTimeInterval(Double(i) - 3600)
                return step
            }
            let plan = Planner.plan(Fx.input(now: now, items: [parent] + steps.reversed()))
            XCTAssertTrue(plan.study(for: parent.id).isEmpty)
            var end = now
            for step in steps {
                let sessions = plan.study(for: step.id)
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(sessions.map(\.start).min()), end)
                end = try XCTUnwrap(sessions.map(\.end).max())
            }
        }
    }

    func testNoStudyDuringSchoolActivitiesOrSleep() {
        let essay = WorkItem(title: "History essay", kind: .essay, due: Fx.mon(23, 59, plusDays: 6), estimateMinutes: 240, importance: 4)
        let test = WorkItem(title: "Chem test", kind: .test, due: Fx.mon(9, 0, plusDays: 4), estimateMinutes: 150, importance: 4)
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [essay, test]))
        let fixed = plan.blocks.filter { [.commitment, .sleep, .routine, .meal].contains($0.kind) }
        for b in plan.blocks where b.isStudy && !b.borrowsSleep {
            for f in fixed {
                XCTAssertFalse(b.start < f.end && f.start < b.end, "\(b.title) \(b.start) overlaps \(f.title) \(f.start)")
            }
        }
        XCTAssertTrue(plan.shortfalls.isEmpty, "\(plan.shortfalls)")
    }

    func testAllWorkScheduledBeforeDueWithBuffer() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, 59, plusDays: 6), estimateMinutes: 200, importance: 4)
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [essay]))
        XCTAssertEqual(plan.minutes(for: essay.id), essay.estimateMinutes)
        let last = plan.study(for: essay.id).map(\.end).max()!
        XCTAssertLessThanOrEqual(last, cal.date(byAdding: .day, value: -2, to: essay.due)!)
    }

    func testTestPrepIsSpacedAcrossDaysNotCrammed() {
        let test = WorkItem(title: "Bio test", kind: .test, due: Fx.mon(9, 0, plusDays: 7), estimateMinutes: 180, importance: 4)
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [test]))
        let days = Set(plan.study(for: test.id).map { cal.startOfDay(for: $0.start) })
        XCTAssertGreaterThanOrEqual(days.count, 3, "spaced over ≥3 days")
        let dayBefore = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: test.due))!
        XCTAssertTrue(days.contains(dayBefore))
        XCTAssertTrue(plan.study(for: test.id).allSatisfy { $0.kind == .review && !$0.borrowsSleep })
    }

    func testLongTermWorkIsPacedNotBinged() {
        let app = WorkItem(title: "College essay", kind: .application, due: Fx.mon(23, 59, plusDays: 13), estimateMinutes: 480, importance: 5)
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [app]))
        let perDay = Dictionary(grouping: plan.study(for: app.id), by: { cal.startOfDay(for: $0.start) })
        XCTAssertGreaterThanOrEqual(perDay.count, 5)
        XCTAssertLessThanOrEqual(perDay.values.map { $0.reduce(0) { $0 + $1.minutes } }.max()!, 130)
    }

    func testFreeTimeFloorIsKeptOnNormalDays() {
        let hw = (0..<4).map { i in WorkItem(title: "HW \(i)", kind: .assignment, due: Fx.mon(23, 59, plusDays: 3), estimateMinutes: 60) }
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: hw))
        let monday = plan.blocks(on: Fx.mon(12), calendar: cal)
        let free = monday.filter { $0.kind == .free || $0.kind == .gap }.reduce(0) { $0 + $1.minutes }
        XCTAssertGreaterThanOrEqual(free, Beliefs().minutes("study.schoolDayFreeTime"))
    }

    func testSleepNeverBorrowedForTests() {
        let test = WorkItem(title: "Physics final", kind: .test, due: Fx.mon(9, 0, plusDays: 1), estimateMinutes: 600, importance: 5)
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [test]))
        XCTAssertEqual(plan.sleepTradeoffMinutes, 0)
        XCTAssertTrue(plan.study(for: test.id).allSatisfy { !$0.borrowsSleep })
        XCTAssertGreaterThan(plan.shortfalls[test.id] ?? 0, 0)
        XCTAssertEqual(FitDecisions.make(plan: plan, items: [test], now: Fx.mon(15, 30)).first?.id, test.id)
    }

    func testTriageMovesTimeFromLowToHighStakes() {
        let big = WorkItem(title: "Application", kind: .application, due: Fx.mon(23, 0, plusDays: 1), estimateMinutes: 400, importance: 5)
        let small = WorkItem(title: "Worksheet", kind: .assignment, due: Fx.mon(22, 0, plusDays: 1), estimateMinutes: 120, importance: 1)
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [big, small]))
        XCTAssertGreaterThan(plan.shortfalls[small.id] ?? 0, 0, "low-stakes item gets cut first")
        XCTAssertNil(plan.shortfalls[big.id])
        XCTAssertEqual(FitDecisions.make(plan: plan, items: [big, small], now: Fx.mon(15, 30)).map(\.title), ["Worksheet"])
    }

    func testLowAdherenceLowersDailyLoad() {
        var learned = LearnedModel()
        for _ in 0..<20 { learned.recordDay(score: 0) }
        XCTAssertLessThan(learned.loadFactor, 0.8)
        let items = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        let normal = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items))
        let adapted = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items, learned: learned))
        XCTAssertLessThan(adapted.days![1].cap, normal.days![1].cap)
        XCTAssertLessThanOrEqual(adapted.days!.map(\.share).max()!, adapted.days!.map(\.cap).max()!)
    }

    func testLowMoodAndShortSleepLightenToday() {
        let items = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 150) }
        let base = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items))
        let sad = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items,
                                        moods: [MoodEntry(at: Fx.mon(6, 55), mood: 2)],
                                        health: [HealthDay(day: cal.startOfDay(for: Fx.mon(7)), sleepMinutes: 360)]))
        XCTAssertLessThan(sad.days![0].cap, base.days![0].cap)
        XCTAssertLessThan(sad.days![0].share, base.days![0].share, "today asks for less; the rest of the week takes it")
        XCTAssertTrue(sad.warnings.contains { $0.message.contains("Short night") })
    }

    func testWakeTimeIsWorkedBackFromSchoolAndLearnedCommute() {
        var routines = Routine.defaults
        let i = routines.firstIndex { $0.id == "to_school" }!
        for m in [25, 27, 26, 25] { routines[i].observe(m) }
        let plan = Planner.plan(Fx.input(now: Fx.mon(5, 0), items: [], routines: routines))
        let mondayWake = plan.wakePlans.first { cal.isDate($0.day, inSameDayAs: Fx.mon(12)) }!
        XCTAssertEqual(cal.component(.hour, from: mondayWake.wake), 7)
        XCTAssertEqual(cal.component(.minute, from: mondayWake.wake), 15)
        XCTAssertEqual(mondayWake.leaveBy, Fx.mon(7, 58))
        XCTAssertTrue(plan.blocks.contains { $0.kind == .routine && $0.title == "To school" && $0.end == Fx.mon(8, 30) })
        let sunNightSleep = plan.blocks.first { $0.kind == .sleep && cal.isDate($0.start, inSameDayAs: Fx.mon(12)) }!
        XCTAssertGreaterThanOrEqual(sunNightSleep.minutes, Preferences().sleepNeedMinutes)
    }


    func testMergeKeepsPastBlocksToday() {
        let a = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 2))]))
        let b = Planner.plan(Fx.input(now: Fx.mon(16, 0), items: []))
        let merged = Planner.merge(previous: a, new: b, now: Fx.mon(16, 0), calendar: cal)
        XCTAssertTrue(merged.blocks.contains { $0.end <= Fx.mon(16, 0) && cal.isDate($0.start, inSameDayAs: Fx.mon(12)) })
        XCTAssertEqual(merged.blocks, merged.blocks.sorted { $0.start < $1.start })
    }

    func testASessionDoneLateLeavesNoGhost() {
        let hw = WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 2), estimateMinutes: 45)
        let block = PlannedBlock(kind: .work, start: Fx.mon(16), end: Fx.mon(16, 45), title: "HW", itemId: hw.id)
        let before = Plan(generatedAt: Fx.mon(8), blocks: [block], warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        let after = Planner.plan(Fx.input(now: Fx.mon(17), items: [hw]))
        XCTAssertFalse(after.blocks.filter { $0.itemId == hw.id }.isEmpty)
        let moved = Planner.merge(previous: before, new: after, entries: [], now: Fx.mon(17), calendar: cal)
        XCTAssertFalse(moved.blocks.contains { $0.id == block.id }, "planned again later: the 16:00 slot moved, it wasn't missed")
        let worked = [Fx.told("HW", Fx.mon(16), Fx.mon(16, 30), CategoryTree.studying, task: hw.id)]
        let kept = Planner.merge(previous: before, new: after, entries: worked, now: Fx.mon(17), calendar: cal)
        XCTAssertTrue(kept.blocks.contains { $0.id == block.id })
    }

    func testWorkAlreadyDoneTodayCountsTowardTodaysCap() {
        let items = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        let fresh = Planner.plan(Fx.input(now: Fx.mon(18), items: items, entries: Fx.schoolEntries))
        let done = [Fx.told("HW 0", Fx.mon(15, 30), Fx.mon(16, 15), CategoryTree.studying, task: items[0].id)]
        let after = Planner.plan(Fx.input(now: Fx.mon(18), items: items, entries: Fx.schoolEntries + done))
        XCTAssertGreaterThan(Fx.monday(fresh), 0)
        XCTAssertLessThan(Fx.monday(after), Fx.monday(fresh), "what's done leaves less to ask for tonight")
        XCTAssertEqual(after.days![0].left, max(0, after.days![0].share - 45))
    }

    func testPlanIsFast() {
        var items: [WorkItem] = []
        for i in 0..<40 {
            let kind: TaskKind = TaskKind.allCases[i % TaskKind.allCases.count]
            let due: Date = Fx.mon(23, 0, plusDays: 1 + i % 20)
            let est: Int = 30 + (i * 17) % 200
            items.append(WorkItem(title: "Item \(i)", kind: kind, due: due, estimateMinutes: est, importance: 1 + i % 5))
        }
        let start = ContinuousClock.now
        let plan = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items, horizon: 21))
        XCTAssertLessThan(start.duration(to: .now), .seconds(3), "40 tasks over 3 weeks in a debug build")
        XCTAssertFalse(plan.blocks.filter(\.isStudy).isEmpty)
    }


    func testSessionMinutesSetsEveryBlock() {
        var item = WorkItem(title: "Prepare for Hamlet in-class write", kind: .essay, due: Fx.mon(12, plusDays: 4), estimateMinutes: 270)
        item.sessionMinutes = 90
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [item]))
        let blocks = plan.blocks.filter { $0.itemId == item.id && $0.isStudy }
        XCTAssertGreaterThanOrEqual(blocks.count, 3, "the learned estimate factor may add one")
        XCTAssertTrue(blocks.allSatisfy { $0.minutes == 90 }, "\(blocks.map(\.minutes))")
        var s = BoxState(items: [WorkItem(id: item.id, title: item.title, kind: .essay, due: item.due, estimateMinutes: 90)])
        _ = BoxApplier.apply([BoxOp(.task, .change, ref: Ref.task(item.id), BoxFields(minutes: 300, sessionMinutes: 90))], to: &s,
                             now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.items[0].sessionMinutes, 90)
        XCTAssertEqual(s.items[0].estimateMinutes, 300)
    }
}

final class AtSchoolTests: XCTestCase {
    let cal = Fx.cal

    func psych() -> WorkItem {
        WorkItem(title: "Ask psych teacher for recommendation", kind: .chore, due: Fx.mon(15), estimateMinutes: 10)
    }

    func testWarningMinutesAreInTheStudentsTerms() {
        let t = WorkItem(title: "Quick thing", kind: .chore, due: Fx.mon(15), estimateMinutes: 10)
        XCTAssertEqual(Planner.shownMinutes(15, for: t), 10)
    }

    func testWorkDueTodayUsesFreeTimeBeyondTheUsualDailyAmount() {
        let big = WorkItem(title: "Catch up", kind: .assignment, due: Fx.mon(23, 59, plusDays: 5), estimateMinutes: 400)
        let plan = Planner.plan(Fx.input(now: Fx.mon(8, 0, plusDays: 5), items: [big]))
        let today = plan.days![0]
        XCTAssertTrue(today.isStretched, "a fifth past the usual day, no further")
        XCTAssertEqual(today.share + (plan.shortfalls[big.id] ?? 0), 400)
        XCTAssertFalse(plan.warnings.contains { $0.message.contains("heavy") }, "one decision, not a Heads Up")
        XCTAssertEqual(FitDecisions.make(plan: plan, items: [big], now: Fx.mon(8, 0, plusDays: 5)).count, 1)
    }

    func testAfterMidnightTonightsSleepIsStillPlanned() {
        let sat = Fx.mon(23, 0, plusDays: 5)
        let before = Planner.plan(Fx.input(now: sat, items: []))
        let night = before.blocks.first { $0.kind == .sleep }!
        let after = Planner.plan(Fx.input(now: night.start.addingTimeInterval(55 * 60), items: []))
        let kept = after.blocks.first { $0.kind == .sleep }!
        XCTAssertEqual(kept.id, night.id)
        XCTAssertEqual(kept.start, night.start)
        XCTAssertEqual(kept.end, night.end)

        let now = night.start.addingTimeInterval(55 * 60)
        var es: [Entry] = []
        PlanEntries.replace(in: &es, with: PlanEntries.from(after, items: [], now: now, calendar: cal), now: now)
        XCTAssertTrue(es.contains { $0.id == night.id })
        let logged = Entry(title: "Sleep", start: night.start, end: night.end, category: CategoryTree.sleep, source: .you)
        es = [logged]
        PlanEntries.replace(in: &es, with: PlanEntries.from(after, items: [], now: now, calendar: cal), now: now)
        XCTAssertFalse(es.contains { $0.id == night.id })
    }
}


final class ProjectChainTests: XCTestCase {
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

final class WeekMarginTests: XCTestCase {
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
        let roomy = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 170) }
        XCTAssertLessThan(Planner.plan(Fx.input(now: Fx.mon(7), items: roomy, moods: rough)).days![0].share,
                          Planner.plan(Fx.input(now: Fx.mon(7), items: roomy)).days![0].share)
        let tight = [WorkItem(title: "HW", kind: .assignment, due: Fx.mon(22, 0), estimateMinutes: 150)]
        let base = Planner.plan(Fx.input(now: Fx.mon(7), items: tight))
        let hard = Planner.plan(Fx.input(now: Fx.mon(7), items: tight, moods: rough))
        XCTAssertEqual(hard.days![0].share, base.days![0].share)
        XCTAssertEqual(hard.days![0].cap, base.days![0].cap)
        XCTAssertTrue(hard.warnings.contains { $0.message.contains("no room") })
    }
}

/// v2.0 §5.4: the plan as a budget and a queue.
final class LevelingTests: XCTestCase {
    let cal = Fx.cal

    func day(_ p: Plan, _ plus: Int = 0) -> DayBudget { p.budget(on: Fx.mon(12, plusDays: plus), calendar: cal)! }
    func minutes(_ p: Plan, _ id: UUID, day plus: Int) -> Int {
        day(p, plus).queue.filter { $0.itemId == id }.reduce(0) { $0 + $1.minutes }
    }
    func worked(_ item: WorkItem, _ h: Int, _ m: Int = 0, minutes: Int) -> Entry {
        Entry(title: item.title, start: Fx.mon(h, m), end: Fx.mon(h, m).addingTimeInterval(Double(minutes) * 60),
              category: CategoryTree.studying, taskId: item.id, source: .you, createdAt: Fx.mon(h, m))
    }

    func testRemainingMinutesAreLeveledOverTheDaysBeforeTheBuffer() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 6), estimateMinutes: 300)
        let plan = Planner.plan(Fx.input(now: Fx.mon(7), items: [essay]))
        let perDay = (0...6).map { minutes(plan, essay.id, day: $0) }
        XCTAssertEqual(perDay.reduce(0, +), 300)
        XCTAssertEqual(Array(perDay.suffix(2)), [0, 0], "two days of buffer before a long task is due")
        XCTAssertGreaterThanOrEqual(perDay.prefix(5).min()!, 50, "every usable day takes a session")
        XCTAssertLessThanOrEqual(perDay.max()!, 100, "spread, not piled onto the first evenings")
        XCTAssertEqual(day(plan).share, perDay[0])
        XCTAssertTrue(plan.shortfalls.isEmpty)
        XCTAssertEqual(plan.study(for: essay.id).reduce(0) { $0 + $1.minutes }, 300, "the forecast pours the same minutes into free time")
    }

    func testTodaysBudgetIsItsShareLessWhatIsDoneWhateverTheOrder() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 240)
        let b = WorkItem(title: "B", kind: .assignment, due: Fx.mon(23, plusDays: 3), estimateMinutes: 120)
        let morning = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [a, b]))
        let share = day(morning).share
        XCTAssertGreaterThan(share, 0)
        XCTAssertEqual(day(morning).left, share)

        var later = Fx.input(now: Fx.mon(17), items: [a, b])
        later.entries.append(worked(b, 16, minutes: 30))
        let after = Planner.plan(later)
        XCTAssertEqual(day(after).share, share, "the share doesn't move as you work")
        XCTAssertEqual(day(after).done, 30)
        XCTAssertEqual(day(after).left, share - 30)
        XCTAssertEqual(day(after).queue.reduce(0) { $0 + $1.minutes }, share - 30)

        var done = Fx.input(now: Fx.mon(20), items: [a, b])
        done.entries.append(worked(a, 16, minutes: share + 20))
        let met = Planner.plan(done)
        XCTAssertTrue(day(met).isMet, "work on anything required counts, in any order")
        XCTAssertTrue(day(met).queue.isEmpty, "and a replan asks for no more today (§2.1 #2)")
        XCTAssertTrue(met.isAhead(on: Fx.mon(20), calendar: cal))
        XCTAssertLessThan((1...4).reduce(0) { $0 + minutes(met, a.id, day: $1) }, (1...4).reduce(0) { $0 + minutes(morning, a.id, day: $1) },
                          "the extra comes off that task's later days")
    }

    func testABadDayIsSpreadOverTheDaysLeftNotPiledOntoTomorrow() {
        let a = WorkItem(title: "A", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        let monday = Planner.plan(Fx.input(now: Fx.mon(7), items: [a]))
        let tuesday = Planner.plan(Fx.input(now: Fx.mon(7, plusDays: 1), items: [a]))
        let missed = day(monday).share
        XCTAssertGreaterThan(missed, 0)
        let before = (1...5).map { minutes(monday, a.id, day: $0) }, after = (1...5).map { minutes(tuesday, a.id, day: $0) }
        XCTAssertEqual(after.reduce(0, +), 360)
        XCTAssertLessThan(after[0] - before[0], missed, "tomorrow doesn't take all of it")
        XCTAssertTrue(tuesday.shortfalls.isEmpty)
        XCTAssertFalse((tuesday.days ?? []).contains { $0.isStretched })
    }

    func testWorkThatCannotFitRaisesEachDayByAFifthThenAsksForOneDecision() {
        let big = WorkItem(title: "Big", kind: .essay, due: Fx.mon(23, plusDays: 1), estimateMinutes: 900, importance: 5)
        let input = Fx.input(now: Fx.mon(15, 30), items: [big])
        let plan = Planner.plan(input)
        let tomorrow = day(plan, 1)
        XCTAssertTrue(tomorrow.isStretched)
        XCTAssertLessThanOrEqual(tomorrow.share, Int(Double(tomorrow.cap) * 1.2))
        let decisions = FitDecisions.make(plan: plan, items: input.items, now: input.now)
        XCTAssertEqual(decisions.count, 1)
        XCTAssertEqual(decisions[0].minutes + (0...1).reduce(0) { $0 + minutes(plan, big.id, day: $1) }, 900, "with the numbers")
        XCTAssertEqual(FitDecisions.options(for: decisions[0], items: input.items), [.shorten, .moveDue, .drop])
        let outcomes = FitDecisions.outcomes(for: decisions[0], input: input, shortfalls: plan.shortfalls)
        XCTAssertEqual(outcomes.first { $0.option == .drop }?.remaining, 0)
        XCTAssertFalse(plan.isAhead(on: input.now, calendar: cal))
    }

    func testOpenWorkStaysOutsideTheBudgetAndOpenEndedTasksTakeADailyShare() {
        var asic = WorkItem(title: "asic", kind: .project, due: WorkItem.noDue)
        asic.undated = true
        asic.openEnded = true
        var capstone = WorkItem(title: "Capstone", kind: .project, due: Fx.mon(23, plusDays: 9))
        capstone.openEnded = true
        capstone.dailyMinutes = 45
        let plan = Planner.plan(Fx.input(now: Fx.mon(7), items: [asic, capstone]))
        XCTAssertEqual(plan.open?.map(\.title), ["asic"])
        XCTAssertTrue((plan.days ?? []).allSatisfy { d in !d.queue.contains { $0.itemId == asic.id } }, "never leveled into a day")
        XCTAssertEqual((0...9).map { minutes(plan, capstone.id, day: $0) }, Array(repeating: 45, count: 10), "about 45 minutes a day")
        XCTAssertTrue(plan.shortfalls.isEmpty)

        var worked = Fx.input(now: Fx.mon(18), items: [asic, capstone])
        worked.entries.append(self.worked(capstone, 16, minutes: 30))
        worked.entries.append(self.worked(asic, 17, minutes: 40))
        let after = Planner.plan(worked)
        XCTAssertEqual(day(after).share, 45)
        XCTAssertEqual(day(after).done, 30, "open work counts as hours, not toward the budget")
        XCTAssertEqual(minutes(after, capstone.id, day: 0), 15)
    }

    func testAMetBudgetMakesOneOfferChosenByHowRequiredWorkStands() {
        let big = WorkItem(title: "Presentation", kind: .project, due: Fx.mon(23, plusDays: 3), estimateMinutes: 600)
        var asic = WorkItem(title: "asic", kind: .project, due: WorkItem.noDue)
        asic.undated = true
        asic.openEnded = true
        var tight = Fx.input(now: Fx.mon(19), items: [big, asic])
        let before = DayStandings.make(plan: Planner.plan(tight), input: tight)
        XCTAssertFalse(before.isMet)
        XCTAssertNil(before.offer, "no offer until the budget is met")
        XCTAssertNotNil(before.doneBy)
        XCTAssertEqual(before.line, "Still on pace")
        var open = tight
        open.entries.append(worked(asic, 18, 30, minutes: 30))
        let running = Entry(title: "asic", start: Fx.mon(18, 50), end: nil, category: CategoryTree.projects, taskId: asic.id, source: .you)
        XCTAssertEqual(DayStandings.make(plan: Planner.plan(open), input: open, running: running).waiting?.hasPrefix("Waiting today: "), true,
                       "open work is always allowed; Today says what is waiting")

        tight.entries.append(worked(big, 15, 30, minutes: before.share))
        let plan = Planner.plan(tight)
        let met = DayStandings.make(plan: plan, input: tight)
        XCTAssertTrue(met.isMet)
        XCTAssertEqual(met.offer?.kind, .getAhead, "the days ahead are near their caps")
        XCTAssertEqual(met.offer?.line.hasPrefix("Get ahead: Presentation ("), true)
        XCTAssertEqual(met.offer?.buys?.contains(" drops to "), true, met.offer?.buys ?? "nil")
        XCTAssertEqual(plan.days?[0].share, before.share, "the offer never raises what today asks")
        XCTAssertGreaterThan(DayStandings.make(plan: plan, input: tight, energy: 5).offer?.minutes ?? 0, met.offer?.minutes ?? 0)

        let small = WorkItem(title: "Worksheet", kind: .assignment, due: Fx.mon(23, plusDays: 5), estimateMinutes: 60)
        var easy = Fx.input(now: Fx.mon(19), items: [small, asic])
        easy.entries.append(worked(small, 16, minutes: 60))
        let comfortable = DayStandings.make(plan: Planner.plan(easy), input: easy)
        XCTAssertEqual(comfortable.offer?.kind, .openWork)
        XCTAssertEqual(comfortable.offer?.line, "asic?")
        XCTAssertEqual(comfortable.line, "Today's queue is done")
    }

    func testWhatSlippedIsNamedExactly() {
        let a = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 5), estimateMinutes: 360)
        let input = Fx.input(now: Fx.mon(7, plusDays: 1), items: [a])
        let standing = DayStandings.make(plan: Planner.plan(input), input: input, slipped: [a.id: 60])
        XCTAssertTrue(standing.onPace)
        XCTAssertEqual(standing.line.hasPrefix("Still on pace: yesterday's 1 hr of Essay is spread over "), true, standing.line)
        let big = WorkItem(title: "Big", kind: .essay, due: Fx.mon(23, plusDays: 1), estimateMinutes: 900, importance: 5)
        let crunch = Fx.input(now: Fx.mon(15, 30), items: [big])
        let short = DayStandings.make(plan: Planner.plan(crunch), input: crunch)
        XCTAssertFalse(short.onPace)
        XCTAssertTrue(short.line.hasPrefix("Big is ") && short.line.hasSuffix(" short, due tomorrow"), short.line)
        XCTAssertEqual(TaskBoard.nextAsk(for: a, steps: [], plan: Planner.plan(input))?.day, Fx.cal.startOfDay(for: input.now),
                       "a task's next work is a day and minutes, not a clock time")
    }

    func testTheQueueTakesGoalsInTurnAndWhatIsDueFirst() {
        var tree = CategoryTree()
        let math = tree.add("Math", under: CategoryTree.studying)!, bio = tree.add("Biology", under: CategoryTree.studying)!
        func task(_ title: String, _ c: CategoryID, due: Int, _ minutes: Int = 45) -> WorkItem {
            var t = WorkItem(title: title, kind: .assignment, due: Fx.mon(23, plusDays: due), estimateMinutes: minutes)
            t.category = c
            return t
        }
        let items = [task("Math 1", math.id, due: 4), task("Math 2", math.id, due: 5), task("Bio 1", bio.id, due: 6),
                     task("Bio 2", bio.id, due: 7), task("Due today", math.id, due: 0, 30)]
        var input = Fx.input(now: Fx.mon(7), items: items, entries: [], categories: tree)
        input.goals = [Goal(title: "Math", measure: .category(math.id), period: .week, target: 300, createdAt: Fx.mon(0)),
                       Goal(title: "Biology", measure: .category(bio.id), period: .week, target: 300, createdAt: Fx.mon(0))]
        input.preferences.schoolDays = []
        var all = Planner.Context(input: input)
        all.buildDays()
        let demands = all.buildDemands()
        let order = all.ordered(demands.map { ($0, $0.minutes) }, on: 0).map(\.demand.title)
        XCTAssertEqual(order, ["Due today", "Math 1", "Bio 1", "Math 2", "Bio 2"])
    }

    func testFreeTimeTheDayTookMovesWorkOnButTimeYouChoseDoesNot() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 3), estimateMinutes: 600)
        let share = day(Planner.plan(Fx.input(now: Fx.mon(20), items: [essay]))).share
        func at8pm(_ category: CategoryID) -> PlannerInput {
            var input = Fx.input(now: Fx.mon(20), items: [essay])
            input.entries.append(Fx.told("Out", Fx.mon(15, 30), Fx.mon(20), category))
            return input
        }
        let scrolled = day(Planner.plan(at8pm(CategoryTree.scrolling)))
        XCTAssertEqual(scrolled.share, share, "an evening of scrolling doesn't shrink what today asks")
        XCTAssertEqual(scrolled.moved, 0)
        let input = at8pm(CategoryTree.travel), plan = Planner.plan(input)
        XCTAssertLessThan(day(plan).share, share, "an unplanned trip took the evening")
        XCTAssertEqual(day(plan).moved, share - day(plan).share)
        XCTAssertTrue(DayStandings.make(plan: plan, input: input).line.hasPrefix("Less free time today than planned"))
    }
}

extension Fx {
    /// A clock time in Vancouver (2026-03-08 springs forward at 2:00, 2026-11-01 falls back at 2:00).
    static func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: m))!
    }
}

/// Plans across a DST change keep the clock: school, routines, meals and wake times land where they do in a normal week.
final class DSTPlannerTests: XCTestCase {
    let cal = Fx.cal

    /// School Mon–Fri 8:30–15:00, an essay due Wednesday night, planned from Saturday noon for five days.
    func plan(saturday: Date) -> (Plan, WorkItem) {
        let monday = cal.date(byAdding: .day, value: -5, to: saturday)!
        let school = Entry(title: "School", start: cal.date(bySettingHour: 8, minute: 30, second: 0, of: monday)!,
                           end: cal.date(bySettingHour: 15, minute: 0, second: 0, of: monday)!, category: CategoryTree.school,
                           repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        let due = cal.date(bySettingHour: 23, minute: 59, second: 0, of: cal.date(byAdding: .day, value: 4, to: saturday)!)!
        let essay = WorkItem(title: "Essay", kind: .essay, due: due, estimateMinutes: 240)
        let input = PlannerInput(now: cal.date(bySettingHour: 12, minute: 0, second: 0, of: saturday)!, calendar: cal, items: [essay],
                                 preferences: Preferences(), learned: LearnedModel(), health: [], moods: [], routines: Routine.defaults,
                                 horizonDays: 5, entries: [school])
        return (Planner.plan(input), essay)
    }

    func clockLayout(_ p: Plan, from saturday: Date) -> [String] {
        func c(_ d: Date) -> String { TimeText.clock(d, cal) }
        func day(_ d: Date) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: saturday), to: cal.startOfDay(for: d)).day! }
        let fixed = p.blocks.filter { [.commitment, .routine, .meal].contains($0.kind) }
            .map { "\(day($0.start)) \($0.kind) \($0.title) \(c($0.start))–\(c($0.end))" }
        let wakes = p.blocks.filter { $0.kind == .sleep }.map { "\(day($0.end)) sleep ends \(c($0.end))" }
        let plans = p.wakePlans.map { "\(day($0.wake)) wake \(c($0.wake)) leave \($0.leaveBy.map(c) ?? "-")" }
        return (fixed + wakes + plans).sorted()
    }

    func check(normal: Date, dst: Date) {
        let (before, _) = plan(saturday: normal)
        let (across, essay) = plan(saturday: dst)
        XCTAssertEqual(clockLayout(across, from: dst), clockLayout(before, from: normal))
        XCTAssertTrue(clockLayout(across, from: dst).contains("2 commitment School 8:30–15:00"))
        XCTAssertEqual(across.minutes(for: essay.id), essay.estimateMinutes)
        let fixed = across.blocks.filter { [.commitment, .sleep, .routine, .meal].contains($0.kind) }
        for b in across.blocks where b.isStudy {
            XCTAssertFalse(fixed.contains { b.start < $0.end && $0.start < b.end }, "\(b.title) at \(b.start) overlaps")
        }
        // Sleep is planned as time asleep: the night the clocks change, bedtime moves on the clock instead.
        let need = max(SleepPolicy.hardFloorMinutes, Preferences().sleepNeedMinutes)
        XCTAssertTrue(across.blocks.filter { $0.kind == .sleep }.allSatisfy { $0.minutes == need })
    }

    func testSpringForwardWeek() { check(normal: Fx.at(2026, 2, 28), dst: Fx.at(2026, 3, 7)) }

    func testFallBackWeek() { check(normal: Fx.at(2026, 10, 24), dst: Fx.at(2026, 10, 31)) }
}
