import XCTest
@testable import ProductiumCore

final class RecoveryTests: XCTestCase {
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
        x.folderFailing = true
        XCTAssertTrue(SetupProblems.find(x).contains { $0.id == "backups" }, "a folder every write fails in is no copy")
    }

    func testNoServerKeyIsTheProblemNotTheFolder() {
        let x = SetupProblems.Input(now: Fx.mon(12))
        let card = SetupProblems.find(x).first { $0.id == "backups" }
        XCTAssertTrue(card?.message.contains("API key") ?? false)
        XCTAssertFalse(card?.message.contains("iCloud") ?? true)
    }

    func testOldAutomationCardWaitsForCategorySignal() {
        let now = Fx.mon(12)
        var x = SetupProblems.Input(now: now)
        x.oldAutomationSeen = now.addingTimeInterval(-60)
        x.categoryAutomationSeen = now.addingTimeInterval(-23 * 3600)
        XCTAssertFalse(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide })
        x.categoryAutomationSeen = now.addingTimeInterval(-25 * 3600)
        XCTAssertTrue(SetupProblems.find(x).contains { $0.fix == .shortcutsGuide })
    }

    func testProblemsAfterAReinstallShowOnceADay() {
        var x = SetupProblems.Input(now: Fx.mon(9))
        x.hasFolder = true
        x.locationWanted = true
        x.location = "whenInUse"
        x.appLiteralSeen = Fx.mon(8)
        let all = SetupProblems.find(x)
        XCTAssertEqual(all.map(\.id), ["location", "apps"])
        let dismissed: Set<String> = [all[0].dismissKey(on: "2026-11-16")]
        XCTAssertEqual(SetupProblems.showing(all, dismissed: dismissed, today: "2026-11-16").map(\.id), ["apps"])
        XCTAssertEqual(SetupProblems.showing(all, dismissed: dismissed, today: "2026-11-17").count, 2)
        x.location = "always"
        XCTAssertFalse(SetupProblems.find(x).contains { $0.id == "location" })
    }

    func testAQuietLaptopShowsForAFewDays() {
        var x = SetupProblems.Input(now: Fx.mon(12))
        let shown = { (days: Double) -> Bool in
            x.laptopSeen = x.now.addingTimeInterval(-days * 86400)
            return SetupProblems.find(x).contains { $0.id == "laptop" }
        }
        XCTAssertEqual([0.1, 2.5, 3.1, 7.5, 9].map(shown), [false, false, true, true, false])
        x.laptopSeen = nil
        XCTAssertFalse(SetupProblems.find(x).contains { $0.id == "laptop" }, "no laptop paired")
    }
}
