import XCTest
@testable import ProductiumCore

/// v1.3 review pass: "I'm showering", transition time, every app's sessions in the log, how much of tomorrow is
/// planned, the week's recap, and OCR rows.
final class ReviewDataTests: XCTestCase {
    let cal = Fx.cal


    func testEveryAppIsLoggedScrollingAppsGetTheirOwnCategoryMessagingIsMessaging() {
        var log = ScrollLog()
        log.seen("Instagram", at: Fx.mon(19), scrolling: true)
        log.opened("Instagram", at: Fx.mon(19, 0).addingTimeInterval(5), paused: true, calendar: cal)
        log.seen("Discord", at: Fx.mon(19, 20), scrolling: false)
        log.seen("Calculator", at: Fx.mon(19, 50), scrolling: false)
        log.closed(at: Fx.mon(19, 55))
        XCTAssertEqual(log.sessions.map(\.app), ["Instagram", "Discord", "Calculator"], "the pause automation's repeat is the same opening")
        XCTAssertEqual(log.today(Fx.mon(19), calendar: cal)?.opens, 1)

        var tree = CategoryTree()
        var entries: [Entry] = []
        let list = ["Instagram": true]
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(20), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: list, rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.count, 2, "Calculator counts in Screen Time but isn't a log entry")
        let insta = entries.first { $0.title == "Instagram" }!
        XCTAssertEqual(tree.node(insta.category)?.name, "Instagram")
        XCTAssertTrue(tree.isUnder(insta.category, CategoryTree.scrolling))
        XCTAssertEqual(entries.first { $0.title == "Discord" }?.category, CategoryTree.messaging)

        // What you tracked wins over the phone's guess.
        let work = Entry(title: "Homework", start: Fx.mon(19, 15), end: Fx.mon(19, 50), category: CategoryTree.studying, source: .you)
        let slices = TimeLog.past(.plain(entries + [work]), in: DateInterval(start: Fx.mon(19), end: Fx.mon(20)), now: Fx.mon(20), calendar: cal)
        XCTAssertEqual(slices.first { $0.start <= Fx.mon(19, 30) && $0.end > Fx.mon(19, 30) }?.entry?.title, "Homework",
                       "Discord during homework: the homework counts")
        XCTAssertTrue(slices.first { $0.start == Fx.mon(19) }?.assumed ?? false, "app time is assumed until you say yes")

        let day = log.screenDays(before: Fx.mon(8, plusDays: 1), calendar: cal).first
        XCTAssertEqual(day?.distractingMinutes, 20)
        XCTAssertEqual(day?.totalMinutes, 55)

        // Untick Instagram: its unconfirmed entry goes.
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(20), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: ["Instagram": false], rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.map(\.title), ["Discord"])
    }

    /// iOS 26, Week, as Vision rows (transcribed from real screenshots, 2026-11-22).
    let ios26Week = """
    10:00
    D’s iPhone Devices
    Week Day
    Screen Time Show This Week
    Last Week’s Average
    6h 33min 18% from last week
    10h
    avg
    0
    S M T W T F S
    Social Utilities Productivity & Finance
    23h 25min 6h 33min 4h 55min
    Total Screen Time 45h 55min
    Updated today at 10:00 AM
    Most Used Show Categories
    Instagram
    13h 22min
    Discord
    9h 11min
    Firefox
    5h 46min
    Slack
    2h 46min
    Google Maps
    49min
    """
    let ios26Pickups = """
    10:00
    D’s iPhone Devices
    Last Week
    Show More
    Pickups
    Last Week’s Average
    108 5% from last week
    150
    avg
    0
    S M T W T F S
    Most Pickups Total Pickups
    Friday: 143 755
    First Used After Pickup
    Discord
    158
    Instagram
    141
    Show More
    Notifications
    """

    func testBackToBackSessionsOfOneAppAreOneEntryAndPauseSessionsAreScrolling() {
        var log = ScrollLog()
        for k in 0..<3 {
            log.opened("Scrolling app", at: Fx.mon(21, k * 4), paused: false, calendar: cal)
            log.closed(at: Fx.mon(21, k * 4 + 3))
        }
        var tree = CategoryTree()
        var entries: [Entry] = []
        EntryBuilder.apps(log.sessions, entries: &entries, now: Fx.mon(22), since: Fx.mon(0)) {
            AppKinds.category(for: $0.app, list: [:], rules: CategoryRules(), tree: &tree, pausedApp: $0.scrolling == nil)
        }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.end, Fx.mon(21, 11))
        XCTAssertTrue(tree.isUnder(entries[0].category, CategoryTree.scrolling))
    }
}
