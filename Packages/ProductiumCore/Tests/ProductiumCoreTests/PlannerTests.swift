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

    /// v1.8: sleep is cut only when you choose it for that task, and never under 5.5 hours.
    func testSleepBorrowedOnlyWhenChosenAndCapped() {
        var essay = WorkItem(title: "Scholarship essay", kind: .application, due: Fx.mon(8, 0, plusDays: 1), estimateMinutes: 300, importance: 5)
        XCTAssertEqual(Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [essay])).sleepTradeoffMinutes, 0, "never automatic")
        essay.sleepCutMinutes = 240
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [essay]))
        XCTAssertGreaterThan(plan.sleepTradeoffMinutes, 0)
        XCTAssertLessThanOrEqual(plan.sleepTradeoffMinutes, SleepPolicy.maxBorrowPerNight)
        let sleep = plan.blocks.first { $0.kind == .sleep && cal.isDate($0.start, inSameDayAs: Fx.mon(12)) }!
        XCTAssertGreaterThanOrEqual(sleep.minutes, SleepPolicy.hardFloorMinutes)
    }

    func testNoSleepBorrowingBeforeATest() {
        var essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(12, 0, plusDays: 1), estimateMinutes: 300, importance: 5)
        essay.sleepCutMinutes = 60
        let quiz = WorkItem(title: "Quiz", kind: .quiz, due: Fx.mon(9, 0, plusDays: 1), estimateMinutes: 20, importance: 2)
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [essay, quiz]))
        XCTAssertEqual(plan.sleepTradeoffMinutes, 0)
    }

    func testTriageMovesTimeFromLowToHighStakes() {
        let big = WorkItem(title: "Application", kind: .application, due: Fx.mon(23, 0, plusDays: 1), estimateMinutes: 400, importance: 5)
        let small = WorkItem(title: "Worksheet", kind: .assignment, due: Fx.mon(22, 0, plusDays: 1), estimateMinutes: 120, importance: 1)
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: [big, small]))
        XCTAssertGreaterThan(plan.shortfalls[small.id] ?? 0, 0, "low-stakes item gets cut first")
        XCTAssertTrue(plan.warnings.contains { $0.message.contains("Worksheet") })
    }

    func testLowAdherenceLowersDailyLoad() {
        var learned = LearnedModel()
        for i in 0..<20 {
            learned.record(session: SessionResult(itemId: nil, kind: .assignment, plannedStart: Fx.mon(17, 0, plusDays: -i),
                                                  plannedMinutes: 40, actualMinutes: 0, status: .skipped), calendar: cal)
        }
        XCTAssertLessThan(learned.loadFactor, 0.8)
        let items = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        let normal = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items))
        let adapted = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items, learned: learned))
        XCTAssertLessThan(Fx.monday(adapted), Fx.monday(normal))
    }

    func testLowMoodAndShortSleepLightenToday() {
        let items = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        let base = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items))
        let sad = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: items,
                                        moods: [MoodEntry(at: Fx.mon(6, 55), mood: 2)],
                                        health: [HealthDay(day: cal.startOfDay(for: Fx.mon(7)), sleepMinutes: 360)]))
        XCTAssertLessThan(Fx.monday(sad), Fx.monday(base))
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

    func testHardWorkPrefersPeakHours() {
        let hard = WorkItem(title: "Calc problem set", kind: .assignment, due: Fx.mon(23, 0, plusDays: 5), estimateMinutes: 45, difficulty: 3)
        var prefs = Preferences(); prefs.freeDayWake = TimeOfDay(8, 0)
        let plan = Planner.plan(Fx.input(now: Fx.mon(8, 0, plusDays: 5), items: [hard], prefs: prefs))
        let h = cal.component(.hour, from: plan.study(for: hard.id).first!.start)
        XCTAssertTrue((9...19).contains(h), "hour \(h)")
    }

    func testMergeKeepsPastBlocksToday() {
        let a = Planner.plan(Fx.input(now: Fx.mon(7, 0), items: [WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 2))]))
        let b = Planner.plan(Fx.input(now: Fx.mon(16, 0), items: []))
        let merged = Planner.merge(previous: a, new: b, now: Fx.mon(16, 0), calendar: cal)
        XCTAssertTrue(merged.blocks.contains { $0.end <= Fx.mon(16, 0) && cal.isDate($0.start, inSameDayAs: Fx.mon(12)) })
        XCTAssertEqual(merged.blocks, merged.blocks.sorted { $0.start < $1.start })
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

    func testReleasedCapacityPullsNextWorkForwardWithinDailyCap() {
        var moved = WorkItem(title: "Applications", kind: .application, due: Fx.mon(22, plusDays: 5), estimateMinutes: 120)
        moved.notBefore = Fx.mon(0, plusDays: 3)
        var next = WorkItem(title: "Timed write", kind: .essay, due: Fx.mon(22, plusDays: 5), estimateMinutes: 150)
        next.sessionMinutes = 30
        next.maxMinutesPerDay = 90
        let now = Fx.mon(12)
        var input = Fx.input(now: now, items: [moved, next], entries: [])
        let regular = Planner.plan(input)
        input.pullForwardMinutes = 90
        let replanned = Planner.plan(input)
        func today(_ plan: Plan) -> Int {
            plan.study(for: next.id).filter { cal.isDate($0.start, inSameDayAs: now) }.reduce(0) { $0 + $1.minutes }
        }
        XCTAssertGreaterThan(today(replanned), today(regular))
        XCTAssertLessThanOrEqual(today(replanned), 90)
        XCTAssertTrue(replanned.study(for: moved.id).allSatisfy { $0.start >= moved.notBefore! })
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
        XCTAssertNil(plan.shortfalls[big.id], "\(plan.shortfalls)")
        XCTAssertTrue(plan.warnings.contains { $0.message.contains("heavy") })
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

extension PlannerTests {
    func testALongFreeDayScoresItsEveningToo() {
        // Saturday with nothing on it: when the evening is the best time, the session lands there.
        var learned = LearnedModel()
        for h in 0..<24 { learned.hourSuccess[h] = h >= 19 && h <= 21 ? 40 : 0.1; learned.hourFail[h] = h >= 19 && h <= 21 ? 0.1 : 40 }
        let sat = Fx.mon(8, plusDays: 5)
        let item = WorkItem(title: "Reading", kind: .reading, due: Fx.mon(23, plusDays: 5), estimateMinutes: 45)
        let plan = Planner.plan(Fx.input(now: sat, items: [item], entries: [], learned: learned, horizon: 1))
        let hours = plan.study(for: item.id).map { Fx.cal.component(.hour, from: $0.start) }
        XCTAssertFalse(hours.isEmpty)
        XCTAssertTrue(hours.allSatisfy { $0 >= 17 }, "\(hours)")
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
        let roomy = (0..<6).map { WorkItem(title: "HW \($0)", kind: .assignment, due: Fx.mon(23, 0, plusDays: 6), estimateMinutes: 90) }
        XCTAssertLessThan(Fx.monday(Planner.plan(Fx.input(now: Fx.mon(7), items: roomy, moods: rough))),
                          Fx.monday(Planner.plan(Fx.input(now: Fx.mon(7), items: roomy))))
        let tight = [WorkItem(title: "HW", kind: .assignment, due: Fx.mon(22, 0), estimateMinutes: 150)]
        let base = Planner.plan(Fx.input(now: Fx.mon(7), items: tight))
        let hard = Planner.plan(Fx.input(now: Fx.mon(7), items: tight, moods: rough))
        XCTAssertEqual(Fx.monday(hard), Fx.monday(base))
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

final class NeighborhoodTests: XCTestCase {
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
