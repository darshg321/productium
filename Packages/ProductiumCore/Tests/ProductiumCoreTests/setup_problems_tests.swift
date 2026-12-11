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
    }

    func testNoServerKeyIsTheProblemNotTheFolder() {
        let x = SetupProblems.Input(now: Fx.mon(12))
        let card = SetupProblems.find(x).first { $0.id == "backups" }
        XCTAssertTrue(card?.message.contains("API key") ?? false)
        XCTAssertFalse(card?.message.contains("iCloud") ?? true)
    }
}
