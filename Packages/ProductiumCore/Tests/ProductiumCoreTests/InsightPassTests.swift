import XCTest
@testable import ProductiumCore

/// v2.0 §5.8: the weekly pass returns findings to apply and writes About You.
final class InsightPassTests: XCTestCase {
    let cal = Fx.cal
    let essay = WorkItem(title: "Waterloo AIF revision", kind: .application, due: Fx.mon(23, plusDays: 10))

    func testTriggers() {
        let d = [Deferral(itemId: essay.id, title: essay.title, count: 3, lastAt: Fx.mon(9), reasons: [])]
        func t(_ last: Date? = nil, _ defs: [Deferral] = [], days: [DayRecord] = [], weekly: Bool = false, asked: Bool = false,
               budget: Bool = true) -> InsightTrigger? {
            InsightPass.trigger(now: Fx.mon(18), lastRun: last, deferrals: defs, days: days, weeklyDue: weekly, asked: asked,
                                lastNote: last, budgetAllows: budget, calendar: cal)
        }
        XCTAssertEqual(t(nil, d), .deferrals)
        XCTAssertNil(t(Fx.mon(8), d), "the extra triggers run at most once a day")
        XCTAssertEqual(t(Fx.mon(8), d, weekly: true), .weekly, "the weekly note isn't held back by an earlier run that day")
        func weekly(note: Date?, forced: Bool = false) -> InsightTrigger? {
            InsightPass.trigger(now: Fx.mon(18), lastRun: Fx.mon(8), deferrals: [], days: [], weeklyDue: true, asked: false,
                                forced: forced, lastNote: note, budgetAllows: true, calendar: cal)
        }
        XCTAssertNil(weekly(note: Fx.mon(8, plusDays: -8)), "this morning's try wrote no note: not again on every refresh")
        XCTAssertEqual(weekly(note: Fx.mon(8, plusDays: -8), forced: true), .weekly)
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

    func testARecordedReplyBecomesFindingsToApplyAndAboutYouLines() throws {
        let ref = Ref.task(essay.id)
        let goal = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .week, target: 600, createdAt: Fx.mon(0))
        let reply = """
        {"findings":[
          {"text":"You skipped the Waterloo revision on 3 evenings this week.","evidence":["Mon skipped","Wed skipped","Thu skipped"],
           "change":{"type":"starter_step","task":"\(ref)","title":"Open the doc and fix one paragraph","minutes":15}},
          {"text":"Sessions over 40 minutes were abandoned 4 of 5 times.","evidence":["Tue 45 min: stopped at 20","Wed 50 min: stopped at 25"],
           "change":{"type":"knob","knob":"planner.maxBlockMinutes","value":30}},
          {"text":"Sleep more.","evidence":["x"],"change":{"type":"knob","knob":"sleepNeedMinutes","value":450}},
          {"text":"Studying ran 12 h against a 10 h target.","evidence":["Mon 2h","Tue 3h"],"change":{"type":"goal","goal":"\(goal.ref)","target":660}},
          {"text":"A fourth.","evidence":["a"],"change":{"type":"goal","goal":"\(goal.ref)","target":700}}],
         "alarm":{"alarm_kind":"clock","time":"22:30","scope":"weekdays","label":"Start winding down","reason":"Bed slipped past 11 on 4 nights"},
         "about_me":[{"section":"Patterns","text":"puts off university essays: deferred 3× this week"},
                     {"section":"Stated","text":"likes essays"}]}
        """
        let res = AIResponse(model: "claude-opus-5-5", text: reply, usage: nil)
        let out = try XCTUnwrap(res.decoded(InsightPass.Output.self, schema: InsightPass.schema))
        var state = AppState()
        state.items = [essay]
        state.goals = [goal]
        state.findings = InsightPass.findings(out, items: state.items, goals: state.goals, now: Fx.mon(9))
        XCTAssertEqual(state.findings.count, 3, "at most three, and only ones with a change the app can make (never sleep need)")
        XCTAssertEqual(state.findings.map(\.text).first, "You skipped the Waterloo revision on 3 evenings this week.")
        XCTAssertEqual(ReviewFindings.applyTitle(state.findings[0], goals: state.goals, items: state.items),
                       "First step for Waterloo AIF revision: Open the doc and fix one paragraph (15 min)")
        XCTAssertNil(state.items[0].firstStep, "nothing changes until Apply")
        XCTAssertNil(ReviewFindings.apply(state.findings[0].id, in: &state, now: Fx.mon(10)))
        XCTAssertEqual(state.items[0].firstStep, "Open the doc and fix one paragraph")
        XCTAssertNotNil(state.findings[0].appliedAt)
        XCTAssertEqual(state.changes.applied.first?.id, state.findings[0].changeId, "listed in What Productium Thinks")
        var undo = state.dumpState
        XCTAssertTrue(state.changes.revert(try XCTUnwrap(state.findings[0].changeId), in: &undo, now: Fx.mon(11)), "and revertible")
        XCTAssertNil(undo.items[0].firstStep)
        XCTAssertNil(ReviewFindings.apply(state.findings[1].id, in: &state, now: Fx.mon(10)))
        XCTAssertEqual(state.policy.maxBlockMinutes, 45, "bounded: 55 → 30 asked, -10 applied")
        XCTAssertNil(ReviewFindings.apply(state.findings[2].id, in: &state, now: Fx.mon(10)))
        XCTAssertEqual(state.goals[0].target, 660)
        XCTAssertEqual(ReviewFindings.apply(state.findings[2].id, in: &state, now: Fx.mon(10)), "Already handled")

        let run = InsightRun(at: Fx.mon(9), note: "", model: "opus")
        var ds = state.dumpState
        _ = state.changes.apply(run, InsightPass.aboutMe(out, runId: run.id, now: Fx.mon(9), model: "opus"), to: &ds, now: Fx.mon(9))
        XCTAssertEqual(ds.aboutMe[.patterns].first?.text, "puts off university essays: deferred 3× this week", "the pass writes About You")
        XCTAssertTrue(ds.aboutMe[.stated].isEmpty, "never what the student stated")
        XCTAssertEqual(InsightPass.proposals(out, items: state.items, now: Fx.mon(9), calendar: cal).count, 1, "an alarm is only proposed")

        var input = InsightInput(now: Fx.mon(9), calendar: cal, trigger: .deferrals, aboutMe: ds.aboutMe,
                                 deferrals: [Deferral(itemId: essay.id, title: essay.title, count: 3, lastAt: nil, reasons: ["tired"])],
                                 policy: state.policy, feedback: state.changes.feedback + ["Reverted: x"],
                                 changes: state.changes.changeSummary(now: Fx.mon(9)), conversations: ["Waterloo drafts"], items: [essay])
        input.goalList = [goal]
        input.reflections = ["2026-11-15: soccer ran late"]
        input.trackRecord = ["reading: dropped 4 of 5"]
        input.goals = ["Studying 1h 30m of 2h"]
        input.answers = ["No school today (Tue)"]
        input.patterns = [Pattern(id: "after|x", kind: .after, text: "You lose about 40m after practice on Tuesdays", evidence: ["Nov 3: 41m"], strength: 160)]
        let text = InsightPass.request(input)
        for needle in ["Put off: \(ref)", "tired", "planner.maxBlockMinutes 45", "Undone before", "About the student", "Task ids: \(ref)",
                       "Goal ids: \(goal.ref) Studying", "What got in the way (their words at Close the Day): 2026-11-15: soccer ran late",
                       "Goals this week: Studying 1h 30m of 2h", "- You lose about 40m", "How tasks ended (track record): reading: dropped 4 of 5",
                       "they said: No school today (Tue)"] {
            XCTAssertTrue(text.contains(needle), needle)
        }
        XCTAssertFalse(text.contains("sleepNeedMinutes"), "forbidden knobs aren't offered")
        let system = InsightPass.system()
        XCTAssertTrue(system.contains("No finding without a change"))
        XCTAssertFalse(system.contains("Weekly Note") || system.contains("intention"), "no note, no if-then reminders")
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
        let asked = [DayKeys.key(Fx.mon(12), Fx.cal): [id: 60]]
        for hour in [8, 9] {
            Avoidance.recordMissed(asked: asked, entries: [], in: &items, tree: CategoryTree(), now: Fx.mon(hour, plusDays: 1), calendar: Fx.cal)
        }
        _ = b2
        XCTAssertEqual(items[0].deferralCount, 4, "two snoozes, one skip, one missed day; the same day doesn't recount")
        XCTAssertEqual(items[0].putOffLabel, "Put off 4×")
        XCTAssertEqual(items[0].deferralReasons, ["too tired"])
        XCTAssertEqual(items[0].lastDeferredAt, Fx.day(1))
    }

    func testADayThatGotSomeOfTheTaskIsNotAPutOff() {
        var items = [item()]
        let id = items[0].id
        let asked = [DayKeys.key(Fx.mon(12), Fx.cal): [id: 60]]
        let work = [Fx.told("Waterloo revision", Fx.mon(21), Fx.mon(21, 20), CategoryTree.studying, task: id)]
        Avoidance.recordMissed(asked: asked, entries: work, in: &items, tree: CategoryTree(), now: Fx.mon(8, plusDays: 1), calendar: Fx.cal)
        XCTAssertEqual(items[0].deferralCount, 0, "done late and short is still started")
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
