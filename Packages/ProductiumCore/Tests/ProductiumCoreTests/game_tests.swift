import XCTest
@testable import ProductiumCore

/// v2.1 §6.3–6.4, §11.3–11.4: quests, the group's game, sleep in the game and seasons.
final class GameTests: XCTestCase {
    let cal = Fx.cal

    func testThreeDoableQuestsTheSameAllDayAndTheirProgress() {
        var s = AppState()
        s.moods = [MoodEntry(at: Fx.mon(8), mood: 4)]
        s.entries = [Fx.told("TikTok", Fx.mon(8, plusDays: -2), Fx.mon(8, 20, plusDays: -2), CategoryTree.scrolling)]
        s.checks = [RealityCheck(day: DayKeys.key(Fx.mon(12), cal), at: Fx.mon(16))]
        let quests = DailyQuests.make(state: s, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(quests.count, 3)
        XCTAssertEqual(quests.map(\.id), DailyQuests.make(state: s, now: Fx.mon(20), calendar: cal).map(\.id), "chosen by the day")
        let mood = DailyQuest(kind: .moodTwice, title: "Log mood twice")
        XCTAssertEqual(DailyQuests.status(mood, state: s, now: Fx.mon(12), calendar: cal).progress, "1 of 2")
        s.moods.append(MoodEntry(at: Fx.mon(11), mood: 3))
        XCTAssertTrue(DailyQuests.status(mood, state: s, now: Fx.mon(12), calendar: cal).done)
        let scroll = DailyQuest(kind: .noScrollingBefore, title: "No scrolling before 9", target: 9)
        XCTAssertFalse(DailyQuests.status(scroll, state: s, now: Fx.mon(8), calendar: cal).done, "not 9 yet")
        XCTAssertTrue(DailyQuests.status(scroll, state: s, now: Fx.mon(10), calendar: cal).done)
    }

    func testQuestBonusesHaveTheirOwnRoomBesideThePlansBonuses() {
        var ledger = DayLedger()
        XCTAssertNotNil(Levels.award(.quest, on: Fx.mon(12), key: "moodTwice", ledger: &ledger, calendar: cal))
        XCTAssertNil(Levels.award(.quest, on: Fx.mon(12), key: "moodTwice", ledger: &ledger, calendar: cal), "once a quest")
        XCTAssertNotNil(Levels.award(.quest, on: Fx.mon(12), key: "bedOnTime", ledger: &ledger, calendar: cal))
        XCTAssertNotNil(Levels.award(.budgetMet, on: Fx.mon(12), ledger: &ledger, calendar: cal), "quests don't use up the plan's bonus")
    }

    func testANightOnTargetLightsTheSleepStreak() {
        var ledger = DayLedger()
        let morning = DayKeys.key(Fx.mon(0, plusDays: 1), cal)
        let bed = [morning: Fx.mon(22, 30)]
        let slept = [Fx.told("Sleep", Fx.mon(22, 40), Fx.mon(7, 45, plusDays: 1), CategoryTree.sleep)]
        XCTAssertEqual(SleepGame.settle(&ledger, bedtimes: bed, entries: slept, health: [], need: 540, tree: CategoryTree(),
                                        now: Fx.mon(8, plusDays: 1), calendar: cal), [morning])
        XCTAssertEqual(SleepGame.streak(ledger, now: Fx.mon(12, plusDays: 1), calendar: cal), 1)
        XCTAssertEqual(SleepGame.xp(ledger), SleepGame.nightXP)
        var late = DayLedger()
        let scrolled = [Fx.told("Sleep", Fx.mon(23, 30), Fx.mon(8, 30, plusDays: 1), CategoryTree.sleep)]
        XCTAssertTrue(SleepGame.settle(&late, bedtimes: bed, entries: scrolled, health: [], need: 540, tree: CategoryTree(),
                                       now: Fx.mon(9, plusDays: 1), calendar: cal).isEmpty, "an hour late, even with 9 hours")
    }

    func testASeasonIsATermWithItsOwnXPAndBadges() {
        var s = AppState()
        let term = Term(name: "Fall", start: Fx.mon(0, plusDays: -30), end: Fx.mon(0, plusDays: 40))
        s.prefs.terms = [Term(name: "Summer", start: Fx.mon(0, plusDays: -120), end: Fx.mon(0, plusDays: -60)), term]
        for d in 0..<15 { let k = DayKeys.key(Fx.mon(12, plusDays: -d), cal); s.ledger.days[k] = DayXP(mark: 1, work: 60, goals: [:]); s.ledger.lit.insert(k) }
        s.ledger.days[DayKeys.key(Fx.mon(12, plusDays: -90), cal)] = DayXP(mark: 1, work: 500, goals: [:])
        XCTAssertEqual(Seasons.current(s.prefs.terms!, now: Fx.mon(12))?.name, "Fall")
        let r = Seasons.recap(state: s, term: term, now: Fx.mon(12), calendar: cal)
        XCTAssertEqual(r.xp, 15 * 60, "the summer's hours aren't this season's")
        XCTAssertEqual(r.lastXP, 500)
        XCTAssertEqual(r.longestStreak, 15)
        XCTAssertEqual(r.badges.map(\.id), ["streak"])
        XCTAssertFalse(Seasons.isExamSeason(term, now: Fx.mon(12)))
        XCTAssertTrue(Seasons.isExamSeason(term, now: Fx.mon(12, plusDays: 30)))
    }

    func testCommitmentsFriendQuestsAndStudyingTogether() {
        var ledger = DayLedger()
        ledger.days[DayKeys.key(Fx.mon(12), cal)] = DayXP(mark: 1, work: 90, goals: [:])
        ledger.days[DayKeys.key(Fx.mon(12, plusDays: 1), cal)] = DayXP(mark: 1, work: 40, goals: [:])
        var cs = [GroupCommitment(text: "2 h by Tuesday", minutes: 120, goalId: nil, made: Fx.mon(8), due: Fx.mon(12, plusDays: 1)),
                  GroupCommitment(text: "5 h by Monday", minutes: 300, goalId: nil, made: Fx.mon(8), due: Fx.mon(12))]
        XCTAssertEqual(GroupCommitment.settle(&cs, ledger: ledger, now: Fx.mon(9, plusDays: 2), calendar: cal).map(\.text), ["2 h by Tuesday"])
        XCTAssertEqual(cs.map(\.kept), [true, false])
        XCTAssertEqual(FriendQuests.teams(["a"], week: 1), [:])
        XCTAssertEqual(FriendQuests.teams(["a", "b"], week: 1), ["a": ["b"], "b": ["a"]], "two: the same pair every week")
        XCTAssertEqual(FriendQuests.teams(["c", "a", "b"], week: 1)["a"], ["b", "c"], "three: one team, nobody waits")
        let partners = (202647...202649).map { FriendQuests.teams(["a", "b", "c", "d"], week: $0)["a"]! }
        XCTAssertEqual(Set(partners), [["b"], ["c"], ["d"]], "four: everyone in turn over three weeks")
        let four = FriendQuests.teams(["a", "b", "c", "d"], week: 202647)
        XCTAssertTrue(four.allSatisfy { id, mates in mates.count == 1 && four[mates[0]] == [id] }, "pairs both ways")
        let five = FriendQuests.teams(["a", "b", "c", "d", "e"], week: 3)
        XCTAssertEqual(five.count, 5, "an odd one joins a pair")
        let mine = [Fx.told("Essay", Fx.mon(16), Fx.mon(17), CategoryTree.studying)]
        let theirs = [GroupActivity.Block(title: "Studying", category: "Studying", start: Int(Fx.mon(16, 30).timeIntervalSince1970),
                                          end: Int(Fx.mon(17, 30).timeIntervalSince1970))]
        XCTAssertEqual(FriendQuests.together(mine: mine, theirs: theirs, now: Fx.mon(18)), 30)
    }
}
