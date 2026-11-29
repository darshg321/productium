import XCTest
@testable import ProductiumCore

/// v1.1 D3: one Sonnet pass writes the Weekly Note and quietly applies small changes.
final class InsightPassTests: XCTestCase {
    func testRepairsSplitWeeklyNote() {
        let note = WeeklyReview(headline: "<headline>A steady week</headline>",
                                wins: ["<parameter name=\"0\">You followed through on 99%… rose to 6h 55m",
                                       "up from 6h 7m last week.", "</parameter>"],
                                suggestions: ["parameter name=\"0\" Keep the same bedtime."])
        XCTAssertEqual(note.cleaned.headline, "A steady week")
        XCTAssertEqual(note.cleaned.wins, ["You followed through on 99%… rose to 6h 55m up from 6h 7m last week."])
        XCTAssertEqual(note.cleaned.suggestions, ["Keep the same bedtime."])
    }

    let cal = Fx.cal
    let essay = WorkItem(title: "Waterloo AIF revision", kind: .application, due: Fx.mon(23, plusDays: 10))

    func testTriggers() {
        let d = [Deferral(itemId: essay.id, title: essay.title, count: 3, lastAt: Fx.mon(9), reasons: [])]
        func t(_ last: Date? = nil, _ defs: [Deferral] = [], days: [DayRecord] = [], weekly: Bool = false, asked: Bool = false,
               budget: Bool = true) -> InsightTrigger? {
            InsightPass.trigger(now: Fx.mon(18), lastRun: last, deferrals: defs, days: days, weeklyDue: weekly, asked: asked,
                                budgetAllows: budget, calendar: cal)
        }
        XCTAssertEqual(t(nil, d), .deferrals)
        XCTAssertNil(t(Fx.mon(8), d), "the extra triggers run at most once a day")
        XCTAssertEqual(t(Fx.mon(8), d, weekly: true), .weekly, "the weekly note isn't held back by an earlier run that day")
        XCTAssertNil(t(nil, d, budget: false), "skips over budget")
        XCTAssertEqual(t(asked: true), .asked)
        XCTAssertNil(t(), "nothing to look at")
        let low = (1...3).map { DayRecord(day: Fx.mon(0, plusDays: -$0), isSchoolDay: true, planned: 120, done: 30) }
        XCTAssertEqual(t(days: low), .lowFollowThrough)
        var items = [essay]
        for i in 0..<3 { Avoidance.record(.skipped, itemId: essay.id, in: &items, at: Fx.mon(19, plusDays: -i), reason: "tired", blockId: UUID()) }
        XCTAssertEqual(InsightPass.deferrals(items: items, since: Fx.mon(0, plusDays: -14)).first?.count, 3)
        XCTAssertEqual(InsightPass.deferrals(items: items, since: Fx.mon(0, plusDays: -14)).first?.reasons, ["tired", "tired", "tired"])
    }

    func testRecordedReplyWritesTheNoteAndAppliesQuietly() throws {
        let ref = Ref.task(essay.id)
        let reply = """
        {"headline":"A steady week with one sticking point",
         "wins":["You finished 4 of 5 planned blocks before Thursday."],
         "suggestions":["Try a 15-minute start on the Waterloo revision right after school.","Phone out of the room for study.","A third one."],
         "changes":[
          {"type":"starter_step","task":"\(ref)","title":"Open the doc and fix one paragraph","minutes":15,"due":"2026-11-17T15:30",
           "reason":"Skipped 3 evening blocks this week","evidence":["Mon skipped","Wed skipped","Thu skipped"]},
          {"type":"intention","trigger":"time","weekdays":[3],"time":"15:30","text":"When you get home Tuesday, open the Waterloo doc",
           "task":"\(ref)","reason":"An if-then plan makes starting automatic"},
          {"type":"knob","knob":"planner.maxBlockMinutes","value":30,"reason":"Abandoned 40-minute blocks"},
          {"type":"knob","knob":"sleepNeedMinutes","value":450,"reason":"More time"}],
         "about_me":[{"section":"Patterns","text":"puts off university essays: deferred 3× this week"},
                     {"section":"Stated","text":"likes essays"}]}
        """
        let res = AIResponse(model: "claude-sonnet-5-5", text: reply, usage: nil)
        let out = try XCTUnwrap(res.decoded(InsightPass.Output.self, schema: InsightPass.schema))
        XCTAssertEqual(out.review.headline, "A steady week with one sticking point")
        XCTAssertEqual(out.review.suggestions.count, 2, "the note keeps at most 2 suggestions")
        let run = InsightRun(at: Fx.mon(9), note: out.headline, model: "sonnet")
        let drafts = InsightPass.drafts(out, runId: run.id, items: [essay], now: Fx.mon(9), model: "sonnet", calendar: cal)
        var s = DumpState(items: [essay],
                          moods: [], screen: [], prefs: Preferences())
        var log = ChangeLog()
        let problems = log.apply(run, drafts, to: &s, now: Fx.mon(9))
        XCTAssertEqual(log.applied.count, 4, "3 changes + the Patterns line, applied at once; \(problems)")
        XCTAssertEqual(problems.count, 2, "sleep need and the Stated line are refused: \(problems)")
        XCTAssertEqual(s.items.count, 1, "the starter step is the task's firstStep, not a new task")
        XCTAssertNotNil(s.items[0].firstStep)
        XCTAssertEqual(s.policy.maxBlockMinutes, 45, "bounded: 55 → 30 asked, -10 applied")
        XCTAssertEqual(s.prefs.sleepNeedMinutes, 540, "sleep need is never Productium's to change")
        XCTAssertEqual(s.policy.intentions.first?.itemId, essay.id)
        XCTAssertEqual(s.aboutMe[.patterns].first?.text, "puts off university essays: deferred 3× this week")

        let text = InsightPass.request(InsightInput(now: Fx.mon(9), calendar: cal, trigger: .deferrals, aboutMe: s.aboutMe,
                                                    deferrals: [Deferral(itemId: essay.id, title: essay.title, count: 3, lastAt: nil, reasons: ["tired"])],
                                                    policy: s.policy, feedback: log.feedback + ["Reverted: x"],
                                                    changes: log.changeSummary(now: Fx.mon(9)), conversations: ["Waterloo drafts"],
                                                    items: [essay]))
        for needle in ["Put off: \(ref)", "tired", "planner.maxBlockMinutes 45", "Undone before", "About the student",
                       "Changes Productium made lately", "Task ids: \(ref)"] {
            XCTAssertTrue(text.contains(needle), needle)
        }
        XCTAssertFalse(text.contains("sleepNeedMinutes"), "forbidden knobs aren't offered")
        XCTAssertFalse(InsightPass.system().contains("approve"), "no approval step left in the prompt")
        XCTAssertTrue(AIFeature.review.isBackground, "stands down over budget")
    }
}

final class AvoidanceTests: XCTestCase {
    func item() -> WorkItem { WorkItem(title: "Waterloo revision", kind: .practice, due: Fx.mon(18, plusDays: 3)) }

    func testEveryWayOfPuttingOffCountsOnceAndShows() {
        var items = [item()]
        let id = items[0].id
        let b1 = UUID(), b2 = UUID()
        Avoidance.record(.snoozed, itemId: id, in: &items, at: Fx.mon(16), blockId: b1)
        Avoidance.record(.snoozed, itemId: id, in: &items, at: Fx.mon(16, 10), blockId: b1)
        Avoidance.record(.skipped, itemId: id, in: &items, at: Fx.mon(17), reason: "  too tired ", blockId: b1)
        Avoidance.record(.skipped, itemId: id, in: &items, at: Fx.mon(17, 1), blockId: b1)
        Avoidance.recordMissed([PlannedBlock(id: b2, kind: .work, start: Fx.mon(19), end: Fx.mon(20), title: "x", itemId: id)], in: &items, at: Fx.mon(21))
        Avoidance.recordMissed([PlannedBlock(id: b2, kind: .work, start: Fx.mon(19), end: Fx.mon(20), title: "x", itemId: id)], in: &items, at: Fx.mon(22))
        XCTAssertEqual(items[0].deferralCount, 4, "two snoozes, one skip, one missed; repeats of the same block don't recount")
        XCTAssertEqual(items[0].putOffLabel, "Put off 4×")
        XCTAssertEqual(items[0].deferralReasons, ["too tired"])
        XCTAssertEqual(items[0].lastDeferredAt, Fx.mon(21))
    }

    func testMovingTheDueDateLaterIsPuttingItOffWithYourWords() {
        var items = [item()]
        let before = items
        items[0].due = items[0].due.addingTimeInterval(2 * 86400)
        Avoidance.recordDueMoves(before: before, after: &items, at: Fx.mon(12), reason: "push it to the weekend, I'm swamped")
        XCTAssertEqual(items[0].deferrals.map(\.kind), [.dueMoved])
        XCTAssertEqual(items[0].deferralReasons, ["push it to the weekend, I'm swamped"])
        var earlier = items
        earlier[0].due = earlier[0].due.addingTimeInterval(-86400)
        Avoidance.recordDueMoves(before: items, after: &earlier, at: Fx.mon(13), reason: nil)
        XCTAssertEqual(earlier[0].deferralCount, 1, "an earlier date isn't a put-off")
    }

}

/// v1.1 A9: the insight pass can turn repeated one-day changes into one rule, or make a behaviour conditional.
final class InsightSituationTests: XCTestCase {
    let cal = Fx.cal


}

/// v1.2 P2 / I2 / I5 / H6 / J4.
final class InsightV12Tests: XCTestCase {
    func testPatternsGoalsAndTrackRecordGoIntoThePassAndComeBackChecked() {
        let cal = Fx.cal
        let pat = Pattern(id: "after|x", kind: .after, text: "You lose about 40m after practice on Tuesdays (scrolling, 4 of the last 4)",
                          evidence: ["Nov 3: 41m"], strength: 160)
        var g = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .day, target: 120, origin: .ai, createdAt: Fx.mon(0))
        let mine = Goal(title: "Scrolling", measure: .category(CategoryTree.scrolling), period: .day, target: 60, direction: .atMost, origin: .you,
                        createdAt: Fx.mon(0))
        var input = InsightInput(now: Fx.mon(9), calendar: cal, trigger: .weekly)
        input.patterns = [pat]
        input.trackRecord = ["reading: dropped 4 of 5"]
        input.goals = ["Studying 1h 30m of 2h"]
        input.aiGoals = [g]
        input.answers = ["No school today (Tue)"]
        let text = InsightPass.request(input)
        XCTAssertTrue(text.contains("Goals this week: Studying 1h 30m of 2h"))
        XCTAssertTrue(text.contains("- after|x: You lose about 40m"))
        XCTAssertTrue(text.contains("How tasks ended (track record): reading: dropped 4 of 5"))
        XCTAssertTrue(text.contains("they said: No school today (Tue)"))
        XCTAssertTrue(InsightPass.system().contains("goal_changes"))
        XCTAssertFalse(InsightPass.system().contains("   "), "no stray runs of spaces")
        let out = InsightPass.Output(headline: "h", wins: [], suggestions: [], changes: [], about_me: nil,
                                     patterns: [.init(id: "after|x", text: "Tuesdays after practice: about 40m of scrolling, 4 of 4"),
                                                .init(id: "made-up", text: "x"), .init(id: "after|x", text: "again"),
                                                .init(id: "weekday|5", text: "Thursdays have 3h less study")],
                                     goal_changes: [.init(goal: g.ref, target: 200), .init(goal: mine.ref, target: 30)])
        let thu = Pattern(id: "weekday|5", kind: .weekday, text: "Thursdays have 1h 10m less study than your other days",
                          evidence: ["Thursday: 20m"], strength: 50)
        let chosen = InsightPass.patterns(out, candidates: [pat, thu])
        XCTAssertEqual(chosen.map(\.text), ["Tuesdays after practice: about 40m of scrolling, 4 of 4", thu.text],
                       "an unknown id is dropped; a changed number keeps the code's text")
        var goals = [g, mine]
        XCTAssertEqual(InsightPass.goalChanges(out, goals: &goals), ["Studying goal: 2h → 2h 12m"])
        XCTAssertEqual(goals[1].target, 60, "the student's goal is never moved")
        g = goals[0]
        XCTAssertEqual(g.target, 132)
    }
}
