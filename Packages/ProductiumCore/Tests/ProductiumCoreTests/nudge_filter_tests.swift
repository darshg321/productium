import XCTest
@testable import ProductiumCore

final class NudgeFilterTests: XCTestCase {
    private func prompts() -> PromptSettings {
        var p = Fx.v12Prompts
        p[.untracked] = .notification
        return p
    }

    func testAPausedSessionAndTheLiveActivityHoldTheirNudges() {
        let task = UUID()
        let block = PlannedBlock(kind: .work, start: Fx.mon(16), end: Fx.mon(17), title: "Essay", itemId: task)
        var plan = Plan.empty
        plan.blocks = [block]
        let nudges = [
            PlannedNudge(id: "start", kind: .start, at: Fx.mon(16), title: "Essay", body: "", blockId: block.id),
            PlannedNudge(id: "untracked", kind: .untracked, at: Fx.mon(15), title: "Up to?", body: ""),
            PlannedNudge(id: "leave", kind: .leaveSoon, at: Fx.mon(10), title: "Leave", body: ""),
            PlannedNudge(id: "deadline", kind: .deadline, at: Fx.mon(18), title: "Due", body: ""),
        ]
        let paused = PausedSession(taskId: task, title: "Essay", category: CategoryTree.studying, pausedAt: Fx.mon(15))
        let r = NudgeFilter.apply(nudges, prompts: prompts(), paused: paused, plan: plan, running: nil, tree: CategoryTree(),
                                  alarmsAllowed: true, liveActivity: true, liveUntil: Fx.mon(11), calendar: Fx.cal)
        XCTAssertEqual(r.kept.map(\.id), ["deadline"])
        XCTAssertTrue(r.dropped.isEmpty)
    }

    func testTheDailyCapSkipsNudgesThatRing() {
        let nudges = (0..<10).map { PlannedNudge(id: "d\($0)", kind: .deadline, at: Fx.mon(12, $0), title: "Due \($0)", body: "") }
        let capped = NudgeFilter.apply(nudges, prompts: prompts(), paused: nil, plan: .empty, running: nil, tree: CategoryTree(),
                                       alarmsAllowed: true, liveActivity: false, liveUntil: nil, calendar: Fx.cal)
        XCTAssertEqual(capped.kept.count, NudgePlanner.dailyCap)
        XCTAssertEqual(capped.dropped.count, 10 - NudgePlanner.dailyCap)
        XCTAssertTrue(capped.alarms.isEmpty)
        var ringing = prompts()
        ringing[.deadline] = .alarm
        let rung = NudgeFilter.apply(nudges, prompts: ringing, paused: nil, plan: .empty, running: nil, tree: CategoryTree(),
                                     alarmsAllowed: true, liveActivity: false, liveUntil: nil, calendar: Fx.cal)
        XCTAssertEqual(rung.kept.count, 10)
        XCTAssertEqual(rung.alarms.count, 10)
    }
}
