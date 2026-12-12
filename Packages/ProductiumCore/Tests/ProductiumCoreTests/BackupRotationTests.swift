import XCTest
@testable import ProductiumCore

/// v1.3 H1: backup files outside the app, the newest `BackupFiles.keep` kept.
final class BackupRotationTests: XCTestCase {
    let cal = Fx.cal

    func testNamesAndDays() {
        let name = BackupFiles.name(for: Fx.mon(23, 59), calendar: cal)
        XCTAssertEqual(BackupFiles.day(of: name), "2026-11-16")
        XCTAssertEqual(BackupFiles.day(of: "Productium-2026-11-16.json"), "2026-11-16")
        XCTAssertNil(BackupFiles.day(of: "Productium-notes.json"))
        XCTAssertNil(BackupFiles.day(of: "Productium-2026-11-16.json.tmp"))
    }

    func testDevAndReleaseBuildsKeepTheirFilesApart() {
        let release = BackupFiles.name(for: Fx.mon(9), calendar: cal), dev = BackupFiles.name(for: Fx.mon(9), calendar: cal, dev: true)
        XCTAssertEqual(BackupFiles.ours([release, dev]), [release])
        XCTAssertEqual(BackupFiles.ours([release, dev], dev: true), [dev])
        XCTAssertTrue(BackupFiles.toDelete([release, dev], keep: 0, dev: true) == [dev], "neither prunes the other's")
        let theirs = ExportBundle(exportedAt: Fx.mon(9), device: .init(timeZone: "America/Vancouver", appId: "x.productium.dev"), state: AppState())
        XCTAssertFalse(BackupFiles.isOurs(theirs, appId: "x.productium"))
        XCTAssertTrue(BackupFiles.isOurs(theirs, appId: "x.productium.dev"))
        XCTAssertTrue(BackupFiles.isOurs(ExportBundle(exportedAt: Fx.mon(9), device: .init(timeZone: "UTC"), state: AppState()), appId: "x"),
                      "an older backup doesn't say")
    }

    func testAFailedWriteIsRetriedHourlyNotEveryRefresh() {
        XCTAssertFalse(BackupFiles.isDue(last: Fx.mon(9, plusDays: -1), failedAt: Fx.mon(9), now: Fx.mon(9, 20)))
        XCTAssertTrue(BackupFiles.isDue(last: Fx.mon(9, plusDays: -1), failedAt: Fx.mon(9), now: Fx.mon(10, 1)))
        XCTAssertFalse(BackupFiles.isDue(last: nil, failedAt: Fx.mon(9), now: Fx.mon(9, 20)))
        XCTAssertFalse(BackupFiles.isDue(last: Fx.mon(9), failedAt: Fx.mon(8), now: Fx.mon(9, 20)), "an older failure doesn't matter")
    }

    func testKeepsExactlyTheNewestFourteen() {
        let snapshots = (0..<16).map { BackupFiles.name(for: Fx.mon($0 % 2 == 0 ? 9 : 21, plusDays: $0 / 2), calendar: cal) }
        var folder = ["notes.txt", "Productium-backup-old.json", "Productium-2026-11-16.json"] + snapshots
        folder.shuffle()
        let gone = BackupFiles.toDelete(folder)
        let left = folder.filter { !gone.contains($0) }
        XCTAssertEqual(BackupFiles.ours(left), Array(snapshots.suffix(BackupFiles.keep).reversed()))
        XCTAssertTrue(left.contains("notes.txt") && left.contains("Productium-backup-old.json"), "other files are never touched")
        XCTAssertTrue(BackupFiles.toDelete(Array(BackupFiles.ours(left))).isEmpty)
        XCTAssertTrue(BackupFiles.toDelete(["Productium-2026-11-16.json"]).isEmpty)
    }

    func testOnceADay() {
        XCTAssertTrue(BackupFiles.isDue(last: nil, now: Fx.mon(9)))
        XCTAssertFalse(BackupFiles.isDue(last: Fx.mon(9), now: Fx.mon(20)))
        XCTAssertTrue(BackupFiles.isDue(last: Fx.mon(9), now: Fx.mon(21)), "twice a day")
        XCTAssertTrue(BackupFiles.isDue(last: Fx.mon(9), now: Fx.mon(9, plusDays: 1)))
        XCTAssertTrue(BackupFiles.isDue(last: Fx.mon(9, plusDays: 3), now: Fx.mon(9)), "a clock that went back")
    }

    func testFailureShowsUntilTheNextGoodWrite() {
        var b = BackupState(folderName: "Backups", lastWrite: Fx.mon(9))
        XCTAssertFalse(b.failing)
        b.lastError = "The folder isn't reachable"
        b.lastErrorAt = Fx.mon(9, plusDays: 1)
        XCTAssertTrue(b.failing)
        b.lastWrite = Fx.mon(9, plusDays: 2)
        XCTAssertFalse(b.failing)
    }

    func testRestoreOffer() {
        var s = AppState()
        s.entries = (0..<3).map { Entry(title: "e\($0)", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.unlabelled, source: .you) }
        let b = ExportBundle(exportedAt: Fx.mon(9, plusDays: 4), device: .init(timeZone: "America/Vancouver"), state: s)
        XCTAssertEqual(BackupFiles.offer(b, now: Fx.mon(12, plusDays: 6), calendar: cal), "Restore from Friday's backup (3 entries)")
        XCTAssertEqual(BackupFiles.offer(b, now: Fx.mon(12, plusDays: 4), calendar: cal), "Restore from today's backup (3 entries)")
        XCTAssertEqual(BackupFiles.offer(b, now: Fx.mon(12, plusDays: 4), calendar: cal, kind: "server backup"),
                       "Restore from today's server backup (3 entries)")
    }
}
