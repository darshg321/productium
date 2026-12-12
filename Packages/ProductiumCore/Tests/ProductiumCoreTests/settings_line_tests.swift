import XCTest
@testable import ProductiumCore

final class SettingsLineTests: XCTestCase {
    func testWeekdaysInARowAreARangeAndHalfHoursShowADecimal() {
        let p = Preferences(sleepNeedMinutes: 510, sleepFloorMinutes: 420, schoolDays: [2, 3, 4, 5, 6], autoWake: false)
        let line = p.settingsLine(buttons: ["Read", "Gym"], calendar: Fx.cal)
        XCTAssertTrue(line.hasPrefix("school days Mon–Fri, sleep need 8.5h, sleep floor 7h, wake 6:45 on school days"), line)
        XCTAssertTrue(line.hasSuffix("start buttons: Read, Gym"), line)
    }

    func testScatteredOrNoSchoolDaysAreListed() {
        XCTAssertTrue(Preferences(schoolDays: [2, 4]).settingsLine(buttons: [], calendar: Fx.cal).hasPrefix("school days Mon, Wed,"))
        XCTAssertTrue(Preferences(schoolDays: []).settingsLine(buttons: [], calendar: Fx.cal).hasPrefix("school days none,"))
        XCTAssertTrue(Preferences().settingsLine(buttons: [], calendar: Fx.cal).contains("wake worked back from the first class, else 6:45"))
    }
}
