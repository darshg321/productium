import XCTest
@testable import ProductiumCore

/// v1.3 Part E: one severity per kind of prompt; the planners read it.
final class PromptSettingsTests: XCTestCase {
    let cal = Fx.cal

    func testDefaultsAndWhatEachKindAllows() {
        let p = PromptSettings()
        XCTAssertEqual(p[.wake], .alarm)
        XCTAssertEqual(p[.leave], .liveActivity)
        XCTAssertEqual(p[.untracked], .quiet, "v2.1: drafted, never asked")
        XCTAssertEqual(p[.celebrations], .quiet)
        XCTAssertEqual(p[.deadline], .notification, "v2.0: only sent when a deadline needs a decision")
        XCTAssertEqual([p[.paceBrief], p[.sessionStart], p[.closeDay]], [.notification, .notification, .notification], "the three defaults")
        XCTAssertEqual(p[.weeklyReview], .quiet)
        XCTAssertEqual(p[.bedtime], .liveActivity)
        let live = PromptSettings([.leave: .liveActivity])
        let leave = PlannedNudge(id: "l", kind: .leaveSoon, at: Fx.mon(8), title: "Leave", body: "")
        XCTAssertEqual(live.filter([leave]).count, 1, "no activity is up, so it's pushed")
        XCTAssertTrue(live.filter([leave], liveUntil: Fx.mon(9)).isEmpty, "the activity shows it")
        var q = p
        q[.deadline] = .alarm
        XCTAssertEqual(q[.deadline], .alarm, "any kind can be an alarm")
        q[.deadline] = .notification
        q[.wake] = .alarm
        XCTAssertTrue(q.severity.isEmpty, "defaults aren't stored")
    }

    func testAlarmsNeedAllowingAndTheActivityFallsBack() {
        let p = PromptSettings([.bedtime: .alarm])
        XCTAssertEqual(p.effective(.bedtime, alarmsAllowed: false), .notification)
        XCTAssertTrue(p.rings(.bedtime, alarmsAllowed: true))
        XCTAssertFalse(p.rings(.bedtime, alarmsAllowed: false))
        XCTAssertFalse(p.notifies(.untracked))
        XCTAssertFalse(p.notifies(.questions), "v2.1: never a push by default")
    }

    func testPlannersReadIt() {
        let essay = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(23, plusDays: 1), estimateMinutes: 120)
        let plan = Planner.plan(Fx.input(now: Fx.mon(12), items: [essay]))
        func input(_ p: PromptSettings, alarms: Bool = true) -> NudgeInput {
            Fx.nudgeInput(now: Fx.mon(12), calendar: cal, plan: plan, items: [essay], settings: NudgeSettings(), prompts: p, alarmsAllowed: alarms)
        }
        let defaults = NudgePlanner.plan(input(PromptSettings()))
        XCTAssertTrue(defaults.contains { $0.kind == .start } && defaults.contains { $0.kind == .closeDay }, "\(defaults.map(\.title))")
        XCTAssertFalse(defaults.contains { $0.kind == .weeklyReview })
        XCTAssertTrue(defaults.contains { $0.kind == .bedtime }, "v2.1: no Live Activity is up to carry it")
        let quiet = NudgePlanner.plan(input(PromptSettings([.closeDay: .off, .sessionStart: .quiet])))
        XCTAssertFalse(quiet.contains { $0.kind == .closeDay || $0.kind == .start })
        XCTAssertTrue(NudgePlanner.alarms(input(PromptSettings())).isEmpty, "bedtime is a notification by default")
        let ring = PromptSettings([.bedtime: .alarm])
        XCTAssertTrue(NudgePlanner.alarms(input(ring)).contains { $0.kind == .bedtime })
        XCTAssertTrue(NudgePlanner.alarms(input(ring, alarms: false)).isEmpty, "not without alarms allowed")
        let bed = PromptSettings([.sessionStart: .alarm])
        let rung = bed.alarms(from: NudgePlanner.plan(input(bed)), alarmsAllowed: true)
        XCTAssertTrue(rung.contains { $0.kind == .prompt && $0.title.contains("Essay") }, "a kind set to Alarm rings")
        XCTAssertTrue(bed.alarms(from: NudgePlanner.plan(input(bed)), alarmsAllowed: false).isEmpty)
        XCTAssertEqual(PromptKind.shown.prefix(3), [.paceBrief, .sessionStart, .closeDay], "the three defaults lead Settings")
    }

    func testTheBoxCanChangeOne() {
        var s = DumpState(items: [], moods: [], screen: [], prefs: Preferences())
        guard case .changed = Knobs.set("prompt.deadline", "off", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.prompts[.deadline], .off)
        guard case .changed = Knobs.set("prompt.bedtime", "Alarm", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.prompts[.bedtime], .alarm)
        guard case .changed = Knobs.set("deadlineNudges", "on", by: .student, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.prompts[.deadline], .notification, "the old toggles still work")
    }

    func testWakeAndSleepAreSettings() {
        var s = DumpState(items: [], moods: [], screen: [], prefs: Preferences())
        guard case .changed = Knobs.set("wake", "7:30 on school days", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.schoolDayWake, TimeOfDay(7, 30))
        XCTAssertFalse(s.prefs.autoWake)
        XCTAssertEqual(s.prefs.freeDayWake, TimeOfDay(8, 30))
        guard case .changed = Knobs.set("wake", "9am weekends", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.freeDayWake, TimeOfDay(9, 0))
        XCTAssertEqual(s.prefs.schoolDayWake, TimeOfDay(7, 30))
        guard case .changed = Knobs.set("sleep", "9.5h", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
        XCTAssertEqual(s.prefs.sleepNeedMinutes, 570)
        guard case .refused = Knobs.set("wake", "soon", by: .box, in: &s, now: Fx.mon(9), calendar: Fx.cal) else { return XCTFail() }
    }
}
