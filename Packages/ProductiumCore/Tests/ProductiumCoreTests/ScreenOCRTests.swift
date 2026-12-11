import XCTest
@testable import ProductiumCore

/// The box's Screen Time rows, M9 (the Reminders mirror) and M2 (toggles).
final class ScreenOCRTests: XCTestCase {
    func testTheBoxsScreenTimeOpSkipsStrayRows() {
        var s = AppState()
        var me = AboutMe.empty
        var screen = BoxScreen()
        screen.minutes = 202
        screen.pickups = 84
        screen.apps = [BoxScreen.App(name: "Instagram", minutes: 96), BoxScreen.App(name: ":2h", minutes: 120)]
        let r = BoxSideOps.apply([BoxOp(.screen_time, .add, BoxFields(screen: screen))], to: &s, aboutMe: &me,
                                 now: Fx.mon(21, 45), calendar: Fx.cal)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.screen.first?.totalMinutes, 202)
        XCTAssertEqual(s.screen.first?.pickups, 84)
        XCTAssertTrue(ScreenOCR.isAppName("X"))
        XCTAssertFalse(ScreenOCR.isAppName(":2h"))
    }

    func testRemindersMirrorDiff() {
        let cal = Fx.cal
        let a = WorkItem(title: "Gatsby essay", kind: .essay, due: Fx.mon(23, plusDays: 4))
        var b = WorkItem(title: "Bio quiz", kind: .quiz, due: Fx.mon(9, plusDays: 2))
        let c = WorkItem(title: "Chem lab", kind: .assignment, due: Fx.mon(9, plusDays: 3))
        let next = [a.id: Fx.mon(16, plusDays: 1)]
        let reminders = [ReminderItem(id: "r-a", title: "Gatsby essay · due Fri", completed: false, taskId: a.id),
                         ReminderItem(id: "r-b", title: "Bio quiz · due Wed", completed: true, taskId: b.id),
                         ReminderItem(id: "r-old", title: "Old thing", completed: false, taskId: UUID()),
                         ReminderItem(id: "r-mine", title: "Buy milk", completed: false, taskId: nil)]
        let d = ReminderMirror.diff(tasks: [a, b, c], reminders: reminders, next: next, calendar: cal)
        XCTAssertEqual(d.create.map(\.0), [c.id])
        XCTAssertEqual(d.create.first?.1, "Chem lab · due Thu")
        XCTAssertEqual(d.retitle.map(\.1), ["Gatsby essay · next Tue 16:00"])
        XCTAssertEqual(d.completeTasks, [b.id], "ticked off in Reminders = done here")
        XCTAssertEqual(d.delete, ["r-old", "r-mine"], "the list is Productium's own")
        b.isDone = true
        XCTAssertTrue(ReminderMirror.diff(tasks: [a, b, c], reminders: reminders, next: next, calendar: cal).delete.contains("r-b"))
    }

    func testToggle() {
        let shower = Entry(title: "Shower", start: Fx.mon(21), end: nil, category: "essentials.shower", source: .you)
        XCTAssertEqual(ActivityToggle.ops("shower", running: shower).map(\.verb), [.stop])
        XCTAssertEqual(ActivityToggle.ops("Homework", running: shower).map(\.verb), [.start])
        XCTAssertEqual(ActivityToggle.ops("Shower", running: nil).first?.fields.title, "Shower")
    }
}
