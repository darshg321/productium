import XCTest
@testable import ProductiumCore

final class LeaderboardTests: XCTestCase {
    let cal = Fx.cal

    func testInviteRoundTripsAndRejectsJunk() {
        let g = BoardGroup(id: Leaderboard.randomId(), name: "Study crew", server: "https://lb.example.workers.dev",
                           memberId: Leaderboard.randomId(), memberKey: Leaderboard.randomId(), joinedAt: Fx.mon(0))
        XCTAssertTrue(Leaderboard.isValidId(g.id), g.id)
        let url = Leaderboard.invite(g)!.absoluteString
        let back = Leaderboard.readInvite(url)
        XCTAssertEqual(back?.group, g.id)
        XCTAssertEqual(back?.name, "Study crew")
        XCTAssertEqual(back?.server, g.server)
        XCTAssertNil(Leaderboard.readInvite("productium://join?s=http://evil&g=\(g.id)"), "https only")
        XCTAssertNil(Leaderboard.readInvite("productium://join?s=https://x.dev&g=a/b"))
        XCTAssertNil(Leaderboard.readInvite("https://example.com"))
        let old = "productium://join?s=https://productium-leaderboard.darshg321.workers.dev&g=\(g.id)&n=Crew"
        XCTAssertEqual(Leaderboard.readInvite(old)?.server, ProductiumServer.url, "old Worker invites join on the Pi")
        XCTAssertEqual(ProductiumServer.current("https://productium-leaderboard.darshg321.workers.dev/"), ProductiumServer.url)
        XCTAssertEqual(ProductiumServer.current("https://productium.duckdns.org"), ProductiumServer.url)
        XCTAssertEqual(ProductiumServer.current("https://other.example"), "https://other.example")
    }

    func testDevBuildsUsePreview() {
        XCTAssertEqual(ProductiumServer.server(forBundle: "com.darshg321.productium.dev"), ProductiumServer.previewHost)
        XCTAssertEqual(ProductiumServer.server(forBundle: "com.darshg321.productium.dev.573BBB2JRN.widgets"), ProductiumServer.previewHost)
        XCTAssertEqual(ProductiumServer.server(forBundle: "com.darshg321.productium.573BBB2JRN"), ProductiumServer.productionHost)
        XCTAssertEqual(ProductiumServer.server(forBundle: nil), ProductiumServer.productionHost)
    }

    func testYourRowIsOnlyYourName() throws {
        let post = BoardPost(name: String(repeating: "n", count: 60))
        XCTAssertEqual(post.name.count, 40)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? [String: Any]
        XCTAssertEqual(json.map { Set($0.keys) }, ["name"], "the score board is gone")
        let old = #"{"members":[{"id":"m1","name":"Ana","activity":{"dayStart":1,"dayEnd":2,"schedule":[],"rings":{}},"picks":[]}]}"#
        let board = try JSONDecoder().decode(GroupActivityBoard.self, from: Data(old.utf8))
        XCTAssertNil(board.members[0].activity, "a day stored in an earlier shape reads as nothing shared")
    }

    func testANudgeCarriesAMessageAndAMutedPersonIsQuiet() {
        XCTAssertEqual(GroupNudges.clean("  you   said 7pm  "), "you said 7pm")
        XCTAssertNil(GroupNudges.clean("   "))
        XCTAssertEqual(GroupNudges.clean(String(repeating: "x", count: 500))?.count, GroupNudges.maxLength)
        var state = LeaderboardState()
        let nudges = [GroupNudge(from: "fish", fromName: "Fish", text: "essay time", at: 100),
                      GroupNudge(from: "ana", fromName: "Ana", text: "gym?", at: 200)]
        XCTAssertEqual(GroupNudges.toShow(nudges, group: "g", state: state).map(\.text), ["essay time", "gym?"])
        state.muted = ["ana"]
        XCTAssertEqual(GroupNudges.toShow(nudges, group: "g", state: state).map(\.fromName), ["Fish"], "a mute per person")
        GroupNudges.markSeen(nudges, group: "g", state: &state)
        state.muted = []
        XCTAssertTrue(GroupNudges.toShow(nudges, group: "g", state: state).isEmpty, "each is shown once; unmuting doesn't replay")
        XCTAssertEqual(GroupNudges.toShow(nudges + [GroupNudge(from: "ana", fromName: "Ana", text: "now?", at: 300)], group: "g", state: state).map(\.text), ["now?"])
    }

    func testAPickIsARealItemThatLeadsTheQueueAndEarnsABonus() {
        let essay = WorkItem(title: "Essay outline", kind: .essay, due: Fx.mon(23, plusDays: 4), estimateMinutes: 90)
        let math = WorkItem(title: "Math set", kind: .assignment, due: Fx.mon(23, plusDays: 1), estimateMinutes: 60)
        var items = [essay, math]
        var stored: [GroupTask] = []
        let today = DayKeys.key(Fx.mon(12), cal)
        let pick = GroupPick(day: today, by: "fish", byName: "Fish", title: "essay outline", done: false)
        XCTAssertEqual(GroupPicks.adopt(pick, group: "g", items: &items, stored: &stored, now: Fx.mon(9), calendar: cal), essay.id, "the task of that exact name")
        XCTAssertEqual(GroupPicks.adopt(pick, group: "g", items: &items, stored: &stored, now: Fx.mon(10), calendar: cal), essay.id)
        XCTAssertEqual(stored.count, 1, "stored once, not held in memory")
        var input = Fx.input(now: Fx.mon(15, 30), items: items)
        XCTAssertEqual(Planner.plan(input).days?[0].queue.first?.title, "Math set", "due first, without a pick")
        input.first = GroupPicks.first(stored, items: items, now: Fx.mon(15, 30), calendar: cal)
        XCTAssertEqual(Planner.plan(input).days?[0].queue.first?.title, "Essay outline", "the pick leads today's queue")

        let other = GroupPick(day: today, by: "fish", byName: "Fish", title: "Call grandma", done: false)
        var more = items
        var kept: [GroupTask] = []
        let made = GroupPicks.adopt(other, group: "g2", items: &more, stored: &kept, now: Fx.mon(9), calendar: cal)
        XCTAssertEqual(more.last?.id, made)
        XCTAssertEqual(more.last?.notes, "Picked by Fish", "no task of that name: it becomes one")

        XCTAssertTrue(GroupPicks.finish(&stored, items: items).isEmpty)
        items[0].isDone = true
        XCTAssertEqual(GroupPicks.finish(&stored, items: items).map(\.title), ["essay outline"])
        XCTAssertTrue(GroupPicks.finish(&stored, items: items).isEmpty, "once")
        var ledger = DayLedger()
        XCTAssertEqual(Levels.award(.pick, on: Fx.mon(16), goalId: nil, ledger: &ledger, calendar: cal)?.line, "+10 bonus · a group pick")
    }

    func testTheSharedStreakCountsDaysBothLit() {
        func keys(_ back: [Int]) -> Set<DayKey> { Set(back.map { DayKeys.key(Fx.mon(12, plusDays: -$0), cal) }) }
        XCTAssertEqual(Streaks.shared(keys([1, 2, 3, 4]), keys([1, 2, 4]), today: Fx.mon(12), calendar: cal), 2)
        XCTAssertEqual(Streaks.shared(keys([0, 1]), keys([0, 1, 2]), today: Fx.mon(22), calendar: cal), 2)
        var state = AppState()
        state.ledger.lit = keys([1, 2])
        let progress = GroupProgress.make(state: state, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(progress.closed.count, 2)
        XCTAssertEqual(progress.streak, 2)
        XCTAssertEqual(progress.budgetLine, "No queue today", "a tracking-only partner")
        XCTAssertEqual(progress.levelLine, "Level 0 · 0 min")
        XCTAssertFalse(progress.closedToday(Fx.mon(12), calendar: cal))
    }
}
