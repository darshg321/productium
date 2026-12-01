import XCTest
@testable import ProductiumCore

final class V176Tests: XCTestCase {
    func testOldAutomationsThatKeepRunningAreShownNextToNewOnes() {
        let now = Fx.mon(12)
        var x = SetupProblems.Input(now: now)
        x.oldAutomationSeen = now.addingTimeInterval(-60)
        x.categoryAutomationSeen = now.addingTimeInterval(-600)
        x.oldAutomationRuns = SetupProblems.oldRunsToFlag - 1
        XCTAssertFalse(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide }, "a stray old run")
        x.oldAutomationRuns = 97
        x.oldAutomationNames = ["Opened an App", "Closed a Distracting App"]
        let card = SetupProblems.find(x).first { $0.fix == .shortcutsGuide }
        XCTAssertNotNil(card)
        XCTAssertTrue(card?.message.contains("Closed a Distracting App, Opened an App") ?? false)
    }
}
