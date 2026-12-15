import XCTest
@testable import ProductiumCore

/// v2.1 §2: drafts from sensors, the evening deck, and gaps that become their guess at midnight.
final class AutopilotTests: XCTestCase {
    let cal = Fx.cal

    /// Four weekdays of YouTube at 16:00 last week, told by you.
    func history() -> [Entry] {
        (1...4).map { Fx.told("YouTube", Fx.mon(16, plusDays: -$0 - 2), Fx.mon(16, 45, plusDays: -$0 - 2), CategoryTree.scrolling) }
            + [Fx.told("Guitar", Fx.mon(20, plusDays: -3), Fx.mon(20, 30, plusDays: -3), CategoryTree.free)]
    }

    func app(_ title: String, _ s: Date, _ e: Date) -> Entry {
        var x = Entry(id: Entry.sensorId(title), title: title, start: s, end: e, category: CategoryTree.scrolling, source: .sensor)
        x.confidence = Autopilot.appConfidence
        return x
    }

    func input(_ entries: [Entry], rules: CategoryRules = CategoryRules(), waiting: [Inference] = [], now: Date = Fx.mon(21)) -> EveningDeck.Input {
        EveningDeck.Input(day: now, entries: entries, tree: CategoryTree(), rules: rules, waiting: waiting, now: now, calendar: cal)
    }

    func testWeakSensedTimeAndGapsAreDraftsShortGapsAreBetweenThings() throws {
        let es = history() + [
            Fx.told("Sleep", Fx.mon(0), Fx.mon(7), CategoryTree.sleep), Fx.told("School", Fx.mon(7), Fx.mon(15), CategoryTree.school),
            Fx.told("Walk", Fx.mon(15, 10), Fx.mon(16), CategoryTree.free),
            app("Instagram", Fx.mon(17), Fx.mon(17, 30)),
            Fx.told("Dinner", Fx.mon(18), Fx.mon(21), CategoryTree.meals),
        ]
        let cards = EveningDeck.cards(input(es))
        XCTAssertEqual(cards.map(\.kind), [.gap, .sensed(EntryRef.entry(Entry.sensorId("Instagram"))), .gap])
        let gap = cards[0]
        XCTAssertEqual(gap.start, Fx.mon(16))
        XCTAssertEqual(gap.title, "YouTube", "what you usually do at 16:00")
        XCTAssertEqual(gap.source, "usual at this hour")
        XCTAssertEqual(gap.line(tree: CategoryTree(), calendar: cal), "16:00–17:00 · YouTube · Unproductive? · usual at this hour")
        XCTAssertEqual(cards[1].source, "seen on the phone")
        XCTAssertEqual(cards[1].choices.first?.title, "YouTube")
        XCTAssertEqual(cards[2].start, Fx.mon(17, 30))
        XCTAssertNil(cards[2].title, "nothing usual at 17:30")
        XCTAssertFalse(cards.contains { $0.start == Fx.mon(15) }, "15:00–15:10 is between things")
    }

    func testARuleYouSetConfirmsMatchingDrafts() {
        var rules = CategoryRules()
        rules.correct("Instagram", from: CategoryTree.free, to: CategoryTree.scrolling, at: Fx.mon(0))
        XCTAssertFalse(Autopilot.isDraft(app("Instagram", Fx.mon(17), Fx.mon(17, 30)), rules: rules))
        XCTAssertTrue(Autopilot.isDraft(app("TikTok", Fx.mon(17), Fx.mon(17, 30)), rules: rules))
        var sure = app("TikTok", Fx.mon(17), Fx.mon(17, 30))
        sure.confidence = Autopilot.strong
        XCTAssertFalse(Autopilot.isDraft(sure, rules: rules), "a strong sensor is logged, not drafted")
    }

    func testAnInferenceWaitsInTheDeckUnlessItOnlyAddsTime() {
        let w = DateInterval(start: Fx.mon(18), end: Fx.mon(18, 25))
        let walk = Inference(id: "walk@1", kind: .walk, interval: w, evidence: ["motion: walking 25 min"], confidence: 0.6,
                             proposal: [BoxOp(.entry, .add, BoxFields(title: "Walk", start: "18:00", end: "18:25"))],
                             question: "Were you out for a walk?", answers: ["Yes", "No"], band: .ask)
        XCTAssertTrue(Autopilot.draftable(walk))
        var home = walk
        home.kind = .contradiction
        home.proposal = [BoxOp(.entry, .skip, ref: "e123")]
        XCTAssertFalse(Autopilot.draftable(home))
        let card = EveningDeck.cards(input([], waiting: [home])).first { $0.kind == .inference("walk@1") }
        XCTAssertEqual(card?.question, "Were you out for a walk?")
        XCTAssertEqual(card?.source, "motion: walking 25 min")
    }

    func testAtMidnightAnUnansweredGapBecomesItsGuess() {
        var es = history() + [Fx.told("School", Fx.mon(8), Fx.mon(15, 50), CategoryTree.school),
                              Fx.told("Dinner", Fx.mon(17), Fx.mon(23, 59), CategoryTree.meals)]
        let x = input(es, now: Fx.mon(23, 59))
        XCTAssertEqual(EveningDeck.guessGaps(x, entries: &es), 1)
        let guessed = es.last!
        XCTAssertEqual(guessed.title, "YouTube")
        XCTAssertEqual(guessed.source, .sensor)
        XCTAssertEqual(guessed.note, "guessed: usual at this hour")
        XCTAssertTrue(Autopilot.isDraft(guessed, rules: CategoryRules()), "still shown faded, as a guess")
        XCTAssertEqual(EveningDeck.guessGaps(input(es, now: Fx.mon(23, 59)), entries: &es), 0, "once")
    }

    func testCandidatesAreUsualThenOften() {
        let c = GapPieces.candidates(DateInterval(start: Fx.mon(16), end: Fx.mon(16, 30)), entries: history(), tree: CategoryTree(), calendar: cal)
        XCTAssertEqual(c.map(\.title), ["YouTube", "Guitar"])
        XCTAssertEqual(c.map(\.why), [.usual, .often])
    }
}

/// v2.1 §11.1: the daily reality check.
final class RealityCheckTests: XCTestCase {
    let cal = Fx.cal

    func testTheMinuteIsAwakeOutsideClassAndTheSameEveryTime() throws {
        var plan = Plan(generatedAt: Fx.mon(6), blocks: [PlannedBlock(kind: .sleep, start: Fx.mon(22, 30), end: Fx.mon(7, plusDays: 1), title: "Sleep")],
                        warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        plan.wakePlans = [WakePlan(day: Fx.mon(0), wake: Fx.mon(7), leaveBy: nil, firstCommitment: nil, reason: "")]
        let t = try XCTUnwrap(RealityChecks.time(on: Fx.mon(12), plan: plan, entries: Fx.timetable, book: DayRuleBook(), tree: CategoryTree(),
                                                 schoolDay: true, calendar: cal))
        XCTAssertGreaterThanOrEqual(t, Fx.mon(7, 30))
        XCTAssertLessThan(t, Fx.mon(22))
        XCTAssertFalse(t >= Fx.mon(8, 30) && t < Fx.mon(15), "never in class")
        XCTAssertEqual(t, RealityChecks.time(on: Fx.mon(9), plan: plan, entries: Fx.timetable, book: DayRuleBook(), tree: CategoryTree(),
                                            schoolDay: true, calendar: cal))
    }

    func testWhatAutopilotHadAndHowOftenItWasRight() throws {
        var app = Entry(title: "Instagram", start: Fx.mon(17), end: Fx.mon(17, 30), category: CategoryTree.scrolling, source: .sensor)
        app.confidence = Autopilot.appConfidence
        let had = try XCTUnwrap(RealityChecks.autopilot(at: Fx.mon(17, 10), entries: [app], book: DayRuleBook(), tree: CategoryTree(),
                                                        now: Fx.mon(17, 12), calendar: cal))
        XCTAssertEqual(had.title, "Instagram")
        XCTAssertEqual(had.source, .phone)
        XCTAssertEqual(RealityChecks.choices(guess: "Instagram", likely: ["Homework", "instagram", "Guitar", "Food"]),
                       ["Instagram", "Homework", "Guitar"])
        let checks = [RealityCheck(day: "2026-11-16", at: Fx.mon(17, 10), autopilot: "Instagram", source: "phone", answer: "Instagram",
                                   answeredAt: Fx.mon(17, 13)),
                      RealityCheck(day: "2026-11-17", at: Fx.mon(17, plusDays: 1), autopilot: "Homework", source: "routine", answer: "YouTube",
                                   answeredAt: Fx.mon(17, 1, plusDays: 1)),
                      RealityCheck(day: "2026-11-18", at: Fx.mon(17, plusDays: 2), autopilot: "Homework", source: "routine")]
        XCTAssertTrue(checks[0].late, "three minutes")
        XCTAssertEqual(checks[1].right, false)
        XCTAssertNil(checks[2].right, "not answered")
        let a = RealityChecks.accuracy(checks, since: Fx.mon(0))
        XCTAssertEqual(a.right, 1)
        XCTAssertEqual(a.total, 2)
        XCTAssertEqual(a.bySource["phone"]?.right, 1)
        XCTAssertEqual(RealityChecks.line(checks, since: Fx.mon(0)), "Autopilot was right 1 of 2 times this month")
        XCTAssertEqual(RealityChecks.nudge(checks[2], choices: ["Homework", "YouTube"]).kind.category, .realityCheck)
    }
}

/// v2.1 §2.2, §5: triggers from Shortcuts automations.
final class PhoneTriggerTests: XCTestCase {
    let cal = Fx.cal

    func testTheChargerAtNightStartsSleepAndWiFiEndsTheTrip() {
        let plan = Plan(generatedAt: Fx.mon(8), blocks: [PlannedBlock(kind: .sleep, start: Fx.mon(22, 30), end: Fx.mon(7, plusDays: 1), title: "Sleep")],
                        warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        let tree = CategoryTree()
        XCTAssertNil(PhoneTriggers.action(.chargerConnected, now: Fx.mon(15), plan: plan, running: nil, tree: tree, calendar: cal))
        XCTAssertEqual(PhoneTriggers.action(.chargerConnected, now: Fx.mon(21, 30), plan: plan, running: nil, tree: tree, calendar: cal), .start("Sleep"))
        let sleeping = Fx.told("Sleep", Fx.mon(22), nil, CategoryTree.sleep)
        XCTAssertNil(PhoneTriggers.action(.sleepFocusOn, now: Fx.mon(22, 10), plan: plan, running: sleeping, tree: tree, calendar: cal))
        let trip = Fx.told(Commute.title, Fx.mon(15), nil, CategoryTree.travel)
        XCTAssertEqual(PhoneTriggers.action(.homeWiFi, now: Fx.mon(15, 20), plan: plan, running: trip, tree: tree, calendar: cal), .stop)
        XCTAssertNil(PhoneTriggers.action(.schoolWiFi, now: Fx.mon(8), plan: plan, running: nil, tree: tree, calendar: cal))
    }

    func testAQuietAutomationIsAProblem() {
        var x = SetupProblems.Input(now: Fx.mon(12))
        x.serverConnected = true
        x.serverBackupAt = Fx.mon(11)
        x.automationsHeard = ["Scrolling": Fx.mon(12, plusDays: -4), "Charger Connected": Fx.mon(0)]
        XCTAssertEqual(SetupProblems.find(x).map(\.id), ["silent.Scrolling"])
        XCTAssertEqual(SetupProblems.find(x).first?.message, "It hasn't run in 4 days. Check it's still on in Shortcuts → Automation.")
    }
}

/// v2.1 §3: the laptop's stretches on the phone.
final class DeskCardTests: XCTestCase {
    let cal = Fx.cal

    func card(_ id: String, _ s: Date, _ e: Date, _ activity: String, _ category: String, focus: String = "focused",
              confidence: Double = 0.9, task: String? = nil) -> DeskCard {
        DeskCard(id: id, start: s.timeIntervalSince1970, end: e.timeIntervalSince1970, activity: activity, category: category,
                 focus: focus, confidence: confidence, task: task)
    }

    func testCardsBecomeSensorTimeStrongLoggedWeakDraftedAndAGrownStretchUpdates() throws {
        let essay = WorkItem(title: "Chem lab report", kind: .assignment, due: Fx.mon(23, plusDays: 2))
        var es: [Entry] = []
        let tree = CategoryTree()
        let cards = [card("s1", Fx.mon(16), Fx.mon(16, 30), "Chem lab report", "Work › Studying", task: essay.id.uuidString),
                     card("s2", Fx.mon(16, 30), Fx.mon(16, 50), "YouTube", CategoryTree.scrolling, focus: "passive", confidence: 0.6)]
        XCTAssertEqual(DeskCards.apply(cards, entries: &es, tree: tree, rules: CategoryRules(), items: [essay], now: Fx.mon(17)), 2)
        XCTAssertEqual(es[0].taskId, essay.id)
        XCTAssertEqual(es[0].category, tree.resolve("Work › Studying")?.id)
        XCTAssertEqual(es[0].note, "laptop · focused")
        XCTAssertFalse(Autopilot.isDraft(es[0], rules: CategoryRules()), "0.9: logged")
        XCTAssertTrue(Autopilot.isDraft(es[1], rules: CategoryRules()), "0.6: a draft")
        XCTAssertEqual(Autopilot.seenBy(es[1]), "seen on the laptop")
        es[1].title = "Chem lecture"
        es[1].category = CategoryTree.studying
        es[1].filedByYou = true
        let grown = [card("s2", Fx.mon(16, 30), Fx.mon(17), "YouTube", CategoryTree.scrolling, focus: "passive", confidence: 0.6)]
        XCTAssertEqual(DeskCards.apply(grown, entries: &es, tree: tree, rules: CategoryRules(), items: [essay], now: Fx.mon(17)), 1)
        XCTAssertEqual(es.count, 2)
        XCTAssertEqual(es[1].end, Fx.mon(17))
        XCTAssertEqual(es[1].title, "Chem lecture", "your fix stays")
        XCTAssertFalse(String(data: try JSONEncoder().encode(es), encoding: .utf8)!.contains("youtube.com"), "no URLs")
    }

    func testDriftingInsideAWorkSessionEarnsNoXP() {
        var es = [Fx.told("Essay", Fx.mon(16), Fx.mon(17), CategoryTree.studying)]
        DeskCards.apply([card("d", Fx.mon(16, 20), Fx.mon(16, 30), "YouTube", CategoryTree.scrolling, focus: "drifting", confidence: 0.9)],
                        entries: &es, tree: CategoryTree(), rules: CategoryRules(), items: [], now: Fx.mon(17))
        var ledger = DayLedger()
        Levels.refresh(&ledger, entries: es, items: [], goals: [], tiles: QuickStarts(), tree: CategoryTree(), since: Fx.mon(0),
                       now: Fx.mon(18), calendar: cal)
        XCTAssertEqual(ledger.days[DayKeys.key(Fx.mon(12), cal)]?.work, 50)
    }
}
