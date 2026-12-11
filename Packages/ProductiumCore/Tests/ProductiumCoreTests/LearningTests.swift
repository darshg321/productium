import XCTest
@testable import ProductiumCore

final class LearningTests: XCTestCase {
    let cal = Fx.cal

    func testRoutinesComeFromTheLog() {
        // Mon–Thu: told a 50-minute get-ready, a walk to school ending before 8:30, and the trip home.
        var es = Fx.timetable
        for d in 0..<4 {
            es.append(Entry(title: "Getting ready", start: Fx.mon(7, 10, plusDays: d), end: Fx.mon(8, 0, plusDays: d),
                            category: CategoryTree.gettingReady, source: .you, createdAt: Fx.mon(8, 0, plusDays: d)))
            es.append(Entry(title: "Walk to school", start: Fx.mon(8, 5, plusDays: d), end: Fx.mon(8, 27 + d, plusDays: d),
                            category: CategoryTree.travel, source: .sensor, createdAt: Fx.mon(9, plusDays: d)))
            es.append(Entry(title: "Bus home", start: Fx.mon(15, 5, plusDays: d), end: Fx.mon(15, 25, plusDays: d),
                            category: CategoryTree.travel, source: .you, createdAt: Fx.mon(16, plusDays: d)))
        }
        // A trip on Saturday doesn't count: there's no school.
        es.append(Entry(title: "Bus", start: Fx.mon(8, 0, plusDays: 5), end: Fx.mon(9, 0, plusDays: 5), category: CategoryTree.travel,
                        source: .you, createdAt: Fx.mon(10, plusDays: 5)))
        let r = Routine.fromLog(es, tree: CategoryTree(), now: Fx.mon(12, plusDays: 6), calendar: cal)
        func get(_ id: String) -> Routine { r.first { $0.id == id }! }
        XCTAssertEqual(get("to_school").samples, [22, 23, 24, 25])
        XCTAssertEqual(get("get_ready").minutes, 50)
        XCTAssertEqual(get("from_school").samples, [20, 20, 20, 20])
        var c = get("to_school")
        XCTAssertFalse(c.observe(150), "forgot to stop it until lunch")
        // Planned routines are a guess, not a sample.
        let planned = Entry(title: "To school", start: Fx.mon(8, 0, plusDays: 4), end: Fx.mon(8, 30, plusDays: 4),
                            category: CategoryTree.travel, source: .plan)
        XCTAssertEqual(Routine.fromLog(es + [planned], tree: CategoryTree(), now: Fx.mon(12, plusDays: 6), calendar: cal)
            .first { $0.id == "to_school" }!.samples.count, 4)
    }

    func testYourOwnRoutineEntryReplacesThePlannersOne() {
        let ready = Entry(title: "Get ready", start: Fx.mon(7), end: Fx.mon(7, 30), category: CategoryTree.gettingReady,
                          repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        let r = Routine.fromLog(Fx.timetable + [ready], tree: CategoryTree(), now: Fx.mon(12), calendar: cal)
        XCTAssertFalse(r.first { $0.id == "get_ready" }!.enabled)
        let plan = Planner.plan(Fx.input(now: Fx.mon(5), items: [], entries: Fx.timetable + [ready], routines: r))
        XCTAssertFalse(plan.blocks.contains { $0.kind == .routine && $0.title == "Get ready" })
        XCTAssertTrue(plan.blocks.contains { $0.kind == .routine && $0.title == "To school" })
    }

    func testOwnDinnerEntryReplacesTheLearnedDinner() {
        let dinner = Entry(title: "Dinner", start: Fx.mon(19, 30), end: Fx.mon(20), category: CategoryTree.meals,
                           repeats: .weekly(Set(1...7)), source: .you)
        let plan = Planner.plan(Fx.input(now: Fx.mon(5), items: [], entries: Fx.timetable + [dinner]))
        XCTAssertFalse(plan.blocks.contains { $0.kind == .meal && cal.isDate($0.start, inSameDayAs: Fx.mon(12)) },
                       "your 7:30 dinner is the dinner; no second one at 6:30")
    }

    func testLunchIsPlannedEveryDayUnlessYoursIsThere() {
        let meals = { (plan: Plan, d: Int) in
            plan.blocks.filter { $0.kind == .meal && self.cal.isDate($0.start, inSameDayAs: Fx.mon(12, plusDays: d)) }.map(\.title)
        }
        let plan = Planner.plan(Fx.input(now: Fx.mon(5), items: [], entries: Fx.timetable))
        XCTAssertEqual(meals(plan, 5), ["Lunch", "Dinner"], "a free Saturday has both")
        XCTAssertEqual(meals(plan, 0), ["Dinner"], "class at noon: no second lunch on top of school")
        let lunch = Entry(title: "Eating", start: Fx.mon(12, 40, plusDays: 5), end: Fx.mon(13, 5, plusDays: 5), category: CategoryTree.meals,
                          source: .you)
        let own = Planner.plan(Fx.input(now: Fx.mon(5), items: [], entries: Fx.timetable + [lunch]))
        XCTAssertEqual(meals(own, 5), ["Dinner"], "the lunch you put in is the lunch")
        var prefs = Preferences()
        prefs.assumeRoutines = false
        XCTAssertTrue(meals(Planner.plan(Fx.input(now: Fx.mon(5), items: [], entries: Fx.timetable, prefs: prefs)), 5).isEmpty)
    }

    func testLunchTimeIsLearnedFromMealsYouLog() {
        let now = Fx.mon(20)
        let eating = (1...6).map { i in
            Entry(title: "Eating", start: Fx.mon(12, 30, plusDays: -i), end: Fx.mon(12, 50, plusDays: -i), category: CategoryTree.meals,
                  source: .you, createdAt: Fx.mon(12, 50, plusDays: -i))
        }
        let b = CapacityLearner.learn(Beliefs(), days: [], entries: eating, tree: CategoryTree(), now: now, calendar: cal)
        XCTAssertGreaterThan(b.minutes("routines.lunchTime"), 12 * 60, "moves from the 12:00 prior toward 12:30")
        XCTAssertLessThan(b.minutes("routines.lunchMinutes"), 30, "toward 20 min")
        XCTAssertEqual(b.minutes("routines.dinnerTime"), 18 * 60 + 30, "lunch isn't dinner")
    }

    func testTimelineInfersRoutinesWithoutCheckins() {
        var routines = Routine.defaults
        routines[1].samples = [25, 25, 25]
        let d = DayInputs(day: Fx.mon(12), entries: Fx.timetable, routines: routines,
                          health: HealthDay(day: Fx.mon(0), sleepMinutes: 500, bedtime: Fx.mon(22, 30, plusDays: -1), wake: Fx.mon(6, 50)),
                          screen: ScreenDay(day: Fx.mon(0), distractingMinutes: 90), prefs: Preferences())
        let segs = TimelineBuilder.segments(d, calendar: cal)
        XCTAssertTrue(segs.contains { $0.label == "To school" && $0.minutes == 25 && $0.inferred })
        let totals = TimelineBuilder.totals(segs, screen: d.screen)
        XCTAssertEqual(totals[.school], 390)
        XCTAssertEqual(totals[.screen], 90)
        XCTAssertEqual(totals.values.reduce(0, +), 1440)
    }

    func testChronotypeFromSleepMidpoint() {
        XCTAssertEqual(LearnedModel.chronotype(fromFreeDaySleepMidpointsHours: [6, 5.8, 6.2]), .late)
        XCTAssertEqual(LearnedModel.chronotype(fromFreeDaySleepMidpointsHours: [3, 3.2, 3.1]), .early)
        XCTAssertNil(LearnedModel.chronotype(fromFreeDaySleepMidpointsHours: [5]))
    }

    func testScreenTaper() {
        var t = ScreenTaper()
        var days = (1...7).map { ScreenDay(day: Fx.mon(0, plusDays: -$0), distractingMinutes: 180) }
        XCTAssertNotNil(t.update(days: days, now: Fx.mon(9), calendar: cal))
        XCTAssertEqual(t.targetMinutes, 180)
        days += (0..<7).map { ScreenDay(day: Fx.mon(0, plusDays: $0), distractingMinutes: 150) }
        t.update(days: days, now: Fx.mon(9, plusDays: 7), calendar: cal)
        XCTAssertEqual(t.targetMinutes, 153)
        days += (7..<14).map { ScreenDay(day: Fx.mon(0, plusDays: $0), distractingMinutes: 300) }
        t.update(days: days, now: Fx.mon(9, plusDays: 14), calendar: cal)
        XCTAssertGreaterThanOrEqual(t.targetMinutes!, 153)
    }

    func testExportsAndBackupRoundTrip() throws {
        let csv = Exporter.csv(["a", "b"], [["x,y", "say \"hi\""]])
        XCTAssertEqual(csv, "a,b\n\"x,y\",\"say \"\"hi\"\"\"\n")
        let plan = Planner.plan(Fx.input(now: Fx.mon(7), items: [WorkItem(title: "HW, part 1", kind: .assignment, due: Fx.mon(23, plusDays: 2))]))
        let ics = Exporter.ics(plan)
        XCTAssertTrue(ics.contains("BEGIN:VEVENT") && ics.contains("HW\\, part 1"))
        let totals = DayTotals(day: Fx.mon(0), minutes: [.study: 30], plannedStudy: 40, doneStudy: 30, mood: 4, sleep: 500, screen: 60, screenTarget: 90, steps: 8000)
        let json = String(data: try Exporter.json(totals), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"study\" : 30"), json)
    }

    func testAIMapping() {
        let tz = TimeZone(identifier: "America/Vancouver")!
        let i = AIMapper.item(ParsedItem(title: "Math test", kind: "test", subject: "Math", due: "2026-11-20T08:00:00",
                                         estimateMinutes: 120, importance: 4, difficulty: 3, topics: ["ch 4"]), timeZone: tz)!
        XCTAssertEqual(i.due, Fx.mon(8, 0, plusDays: 4))
    }

}

final class StabilityTests: XCTestCase {
    func testBlockIdsStableAcrossReplans() {
        let hw = WorkItem(title: "HW", kind: .assignment, due: Fx.mon(23, 0, plusDays: 2), estimateMinutes: 60)
        let a = Planner.plan(Fx.input(now: Fx.mon(7), items: [hw]))
        let b = Planner.plan(Fx.input(now: Fx.mon(7), items: [hw]))
        XCTAssertEqual(a.study(for: hw.id).map(\.id), b.study(for: hw.id).map(\.id))
    }

    func testPreferencesDecodeWithMissingKeys() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"sleepNeedMinutes": 500}"#.utf8))
        XCTAssertEqual(p.sleepNeedMinutes, 500)
        XCTAssertEqual(p.windDownMinutes, Preferences().windDownMinutes)
    }
}

final class BeliefPinTests: XCTestCase {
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

    func testResetClearsThePinAndTheUndo() {
        var b = Beliefs()
        let id = "study.schoolDayCapacity"
        CapacityLearner.set(&b, id, observed: 60, n: 15, bounds: 30...600, evidence: "x", now: Fx.mon(9))
        b.undoLearning(id, now: Fx.mon(10))
        b.reset(id)
        XCTAssertNil(b[id]?.pinned)
        XCTAssertNil(b[id]?.before)
        CapacityLearner.set(&b, id, observed: 60, n: 15, bounds: 30...600, evidence: "x", now: Fx.mon(11))
        XCTAssertLessThan(b.value(id), 180, "learning works again after a reset")
    }
}

final class BeliefTests: XCTestCase {
    let cal = Fx.cal

    func testThreeWeeksMoveCapsTowardObservedBehaviour() {
        let now = Fx.mon(9)
        var days: [DayRecord] = []
        for i in 1...21 {
            let d = Fx.mon(0, plusDays: -i)
            let wd = cal.component(.weekday, from: d)
            let school = (2...6).contains(wd)
            days.append(DayRecord(day: d, isSchoolDay: school, planned: school ? 150 : 240,
                                  done: school ? 90 + (i % 4) * 10 : 200 + (i % 3) * 20, eveningFree: school ? 120 : 240))
        }
        let sessions = (1...8).map { i in
            Entry(title: "Essay", start: Fx.mon(19, plusDays: -i), end: Fx.mon(19, 30, plusDays: -i), category: CategoryTree.studying,
                  taskId: UUID(), source: .you, createdAt: Fx.mon(19, 30, plusDays: -i))
        }
        let dinner = (1...6).map { i in
            Entry(title: "Dinner", start: Fx.mon(19, 0, plusDays: -i), end: Fx.mon(19, 25, plusDays: -i), category: CategoryTree.meals,
                  topics: ["dinner"], source: .you, createdAt: Fx.mon(19, 25, plusDays: -i))
        }
        let b = CapacityLearner.learn(Beliefs(), days: days, entries: sessions + dinner, tree: CategoryTree(), now: now, calendar: cal)
        let school = b["study.schoolDayCapacity"]!
        XCTAssertEqual(school.samples, 15)
        XCTAssertLessThan(school.value, 180, "moved down from the prior")
        XCTAssertGreaterThan(school.value, 110, "toward the 75th percentile (~120), shrunk a little to the prior")
        XCTAssertEqual(school.confidence, .learned)
        XCTAssertLessThan(b.value("study.freeDayCapacity"), 300)
        XCTAssertGreaterThan(b.value("study.schoolDayFreeTime"), 60, "they keep more free time than the prior")
        XCTAssertEqual(b.value("study.focusMinutes"), (40 * 5 + 30 * 8) / 13.0, accuracy: 0.1)
        XCTAssertEqual(b.minutes("routines.dinnerTime"), 18 * 60 + 46, "from the 18:30 prior toward 19:00")
        let lazy = (1...21).map { DayRecord(day: Fx.mon(0, plusDays: -$0), isSchoolDay: true, planned: 100, done: 1) }
        XCTAssertGreaterThanOrEqual(CapacityLearner.learn(Beliefs(), days: lazy, now: now, calendar: cal).value("study.schoolDayCapacity"), 30)
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 900)
        func monday(_ beliefs: Beliefs) -> Int {
            Planner.plan(PlannerInput(now: Fx.mon(6), calendar: cal, items: [essay], beliefs: beliefs, entries: Fx.schoolEntries))
                .blocks(on: Fx.mon(12), calendar: cal).filter(\.isStudy).reduce(0) { $0 + $1.minutes }
        }
        var low = Beliefs(); _ = low.state("study.schoolDayCapacity", 60, now: now)
        XCTAssertLessThan(monday(low), monday(Beliefs()), "\(monday(low)) vs \(monday(Beliefs()))")
    }

    func testStatedThenLearnedThenConfirmed() {
        var b = Beliefs()
        XCTAssertEqual(b["study.schoolDayCapacity"]?.confidence, .assumed)
        XCTAssertTrue(b.state("study.schoolDayCapacity", 120, now: Fx.mon(9)))
        XCTAssertEqual(b.value("study.schoolDayCapacity"), 120, "what they said wins until 3 samples")
        var x = b["study.schoolDayCapacity"]!
        x.samples = 5; x.value = 125
        b["study.schoolDayCapacity"] = x
        XCTAssertEqual(b["study.schoolDayCapacity"]?.confidence, .confirmed)
        x.value = 60; b["study.schoolDayCapacity"] = x
        XCTAssertEqual(b["study.schoolDayCapacity"]?.disagreement, "You said 2 h, it's been 1 h lately")
        b.reset("study.schoolDayCapacity")
        XCTAssertEqual(b["study.schoolDayCapacity"]?.confidence, .assumed)
        XCTAssertEqual(Beliefs.routines(Routine.defaults).first?.group, "routines")
    }
}
