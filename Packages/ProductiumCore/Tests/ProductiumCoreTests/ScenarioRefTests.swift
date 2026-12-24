import XCTest
@testable import ProductiumCore

/// The test scenarios' task ids once all began 000000, so every `Ref.task` was the same and starting or resuming a task
/// in a device or simulator run failed with "Couldn't find task t000000".
final class ScenarioRefTests: XCTestCase {
    func testScenarioTasksHaveDistinctRefs() {
        let refs = [Scenarios.essay, Scenarios.math, Scenarios.reading].map(Ref.task)
        XCTAssertEqual(Set(refs).count, refs.count)
    }

    func testResumeAfterPauseRestartsTheTask() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Toronto")!
        // Afternoon: just after midnight the scenario has nothing running yet.
        let now = cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!
        var state = Scenarios.make(.today, now: now, calendar: cal)
        guard let running = TimeLog.running(state.entries) else { return XCTFail("nothing running in the scenario") }

        var es = state.entries
        let paused = PausedSession.pause(entries: &es, plannedEnd: nil, now: now.addingTimeInterval(60), calendar: cal)
        state.entries = es
        guard let p = paused else { return XCTFail("pause gave nothing") }
        XCTAssertNil(TimeLog.running(state.entries))

        let r = p.resume(now: now.addingTimeInterval(120))
        var b = BoxState(entries: state.entries.filter { $0.source != .plan }, rules: state.rules, items: state.items,
                         categories: state.categories, dayRules: state.dayRules, sleepFloorMinutes: state.prefs.sleepFloorMinutes)
        b.planned = state.entries.filter { $0.source == .plan }
        let receipt = BoxApplier.apply([r.op], to: &b, now: now.addingTimeInterval(120), calendar: cal, approved: true)
        XCTAssertEqual(receipt.problems, [])
        XCTAssertEqual(TimeLog.running(b.entries)?.title, running.title)
        XCTAssertEqual(TimeLog.running(b.entries)?.taskId, running.taskId)
    }
}
