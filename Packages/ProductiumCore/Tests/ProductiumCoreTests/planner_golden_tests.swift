import XCTest
@testable import ProductiumCore

// Pins the planner, nudges and timeline byte for byte on fixed inputs, so refactors can't change a plan.
final class PlannerGoldenTests: XCTestCase {
    let cal = Fx.cal

    func id(_ s: String) -> UUID { Planner.stableUUID("golden|\(s)") }

    func item(_ key: String, _ kind: TaskKind, due: Date, minutes: Int, importance: Int = 3, difficulty: Int = 2,
              parent: UUID? = nil) -> WorkItem {
        WorkItem(id: id(key), title: key, kind: kind, due: due, estimateMinutes: minutes, importance: importance,
                 difficulty: difficulty, parentId: parent, createdAt: Fx.mon(9, plusDays: -7 + key.count % 5))
    }

    /// Entries with ids fixed by position.
    func fixed(_ entries: [Entry]) -> [Entry] {
        entries.enumerated().map { i, e in var e = e; e.id = id("entry\(i)"); return e }
    }

    /// A scenario with its item and entry ids fixed.
    func scenario(_ s: Scenario, now: Date) -> AppState {
        var st = Scenarios.make(s, now: now, calendar: cal)
        let map = Dictionary(uniqueKeysWithValues: st.items.map { ($0.id, id("item:\($0.title)")) })
        for i in st.items.indices {
            st.items[i].id = map[st.items[i].id]!
            st.items[i].parentId = st.items[i].parentId.flatMap { map[$0] }
            st.items[i].prerequisiteStep = st.items[i].prerequisiteStep.flatMap { map[$0] }
        }
        st.entries = fixed(st.entries).map { e in var e = e; e.taskId = e.taskId.flatMap { map[$0] }; return e }
        return st
    }

    func input(now: Date, items: [WorkItem], entries: [Entry]? = nil, routines: [Routine] = Routine.defaults,
               horizon: Int = 14) -> PlannerInput {
        PlannerInput(now: now, calendar: cal, items: items, routines: routines, horizonDays: horizon,
                     entries: fixed(entries ?? Fx.timetable))
    }

    var basicItems: [WorkItem] {
        [item("Essay", .essay, due: Fx.mon(23, 59, plusDays: 6), minutes: 240, importance: 4),
         item("Chem test", .test, due: Fx.mon(9, plusDays: 4), minutes: 150, importance: 4, difficulty: 3),
         item("Reading", .reading, due: Fx.mon(23, 59, plusDays: 2), minutes: 90),
         item("Quiz", .quiz, due: Fx.mon(10, plusDays: 9), minutes: 60, difficulty: 1)]
    }

    var stepItems: [WorkItem] {
        let parent = item("Project", .project, due: Fx.mon(22, plusDays: 8), minutes: 300, importance: 4)
        var s1 = item("Research", .assignment, due: Fx.mon(22, plusDays: 3), minutes: 90, parent: parent.id)
        var s2 = item("Outline", .assignment, due: Fx.mon(22, plusDays: 5), minutes: 60, parent: parent.id)
        var s3 = item("Draft", .essay, due: Fx.mon(22, plusDays: 8), minutes: 150, parent: parent.id)
        s1.createdAt = Fx.mon(9, plusDays: -3); s2.createdAt = Fx.mon(10, plusDays: -3); s3.createdAt = Fx.mon(11, plusDays: -3)
        s2.prerequisiteStep = s1.id
        s3.prerequisiteStep = s2.id
        s3.sessionMinutes = 30
        var late = item("Overdue step", .assignment, due: Fx.mon(9, plusDays: -1), minutes: 45, parent: parent.id)
        late.createdAt = Fx.mon(8, plusDays: -3)
        return [parent, s1, s2, s3, late]
    }

    var heavyItems: [WorkItem] {
        var a = item("Lab report", .assignment, due: Fx.mon(23, plusDays: 3), minutes: 300, importance: 4)
        a.estimateBounds = EstimateBounds(lower: 200, likely: 300, upper: 480)
        var b = item("Bio test", .test, due: Fx.mon(8, 30, plusDays: 4), minutes: 180, importance: 5, difficulty: 3)
        b.estimateBounds = EstimateBounds(lower: 120, likely: 180, upper: 300)
        let c = item("Poem", .essay, due: Fx.mon(23, plusDays: 2), minutes: 120, importance: 2)
        let d = item("Worksheet", .assignment, due: Fx.mon(22, plusDays: 1), minutes: 60, importance: 1, difficulty: 1)
        return [a, b, c, d]
    }

    func cases() -> [(String, PlannerInput)] {
        var out: [(String, PlannerInput)] = []
        out.append(("basic", input(now: Fx.mon(7), items: basicItems)))
        out.append(("basicAfternoon", input(now: Fx.mon(15, 7, plusDays: 1), items: basicItems)))
        out.append(("steps", input(now: Fx.mon(15, 10), items: stepItems)))
        out.append(("heavy", input(now: Fx.mon(16), items: heavyItems)))

        var hard = input(now: Fx.mon(6, 50), items: heavyItems + basicItems)
        hard.moods = [MoodEntry(id: id("mood"), at: Fx.mon(6, 40), mood: 2, energy: 2)]
        hard.health = [HealthDay(day: Fx.mon(0), sleepMinutes: 300)]
        out.append(("hardDay", hard))
        var tired = input(now: Fx.mon(6, 50), items: basicItems)
        tired.health = [HealthDay(day: Fx.mon(0), sleepMinutes: 470)]
        tired.moods = [MoodEntry(id: id("mood2"), at: Fx.mon(6, 40), mood: 3)]
        out.append(("tired", tired))

        let base = Planner.plan(input(now: Fx.mon(16), items: heavyItems))
        var kept = input(now: Fx.mon(16, 30), items: heavyItems)
        kept.previous = base.blocks.filter { $0.isStudy && $0.start >= Fx.mon(16, 30) }
        out.append(("previousKept", kept))
        var moved = kept
        moved.previous = kept.previous.map { b in
            var b = b; b.start.addTimeInterval(3 * 3600); b.end.addTimeInterval(3 * 3600); return b
        }
        out.append(("previousMoved", moved))

        var cons = basicItems
        cons.indices.forEach { cons[$0].sessionMinutes = $0 == 1 ? 45 : nil }
        cons[0].maxMinutesPerDay = 60
        cons[2].notBefore = Fx.mon(0, plusDays: 1)
        cons[2].firstStep = "Read the first five pages"
        cons[3].mealMinutes = 20
        cons[1].sleepCutMinutes = 30
        var c = input(now: Fx.mon(12), items: cons + [item("Later", .assignment, due: Fx.mon(22, plusDays: 5), minutes: 60)])
        c.items[4].notBefore = Fx.mon(0, plusDays: 2)
        c.pullForwardMinutes = 60
        c.atRisk = [cons[2].id, cons[0].id]
        c.habits = [Habit(title: "Gym", category: CategoryTree.extracurricular, start: TimeOfDay(18), minutes: 60, days: 5),
                    Habit(title: "Piano", category: CategoryTree.extracurricular, start: TimeOfDay(20, 30), minutes: 30, days: 4)]
        out.append(("constraints", c))

        var r = input(now: Fx.mon(8), items: basicItems + heavyItems)
        r.rules = [Rule(id: id("r1"), text: "No study after 8", days: .weekdays([2, 3]),
                        limits: PlannerLimits(maxBlockMinutes: 30, noStudyAfter: TimeOfDay(20)), createdAt: Fx.mon(0)),
                   Rule(id: id("r2"), text: "Sleep in Saturday", days: .weekdays([7]),
                        limits: PlannerLimits(wake: TimeOfDay(9, 30), windDownMinutes: 60, capacityFactor: 0.5), createdAt: Fx.mon(0)),
                   Rule(id: id("r3"), text: "Quiet Thursday", days: .weekdays([5]),
                        limits: PlannerLimits(mute: [.start, .bedtime]), createdAt: Fx.mon(0)),
                   Rule(id: id("r4"), text: "Off Friday", days: .weekdays([6]), limits: PlannerLimits(muteAll: true), createdAt: Fx.mon(0))]
        r.locked = [PlannedBlock(id: id("locked"), kind: .work, start: Fx.mon(17, 45), end: Fx.mon(18, 30), title: "Essay",
                                 itemId: id("Essay"))]
        r.entries += fixed([
            Entry(title: "Spare", start: Fx.mon(11), end: Fx.mon(12), category: CategoryTree.school, open: true, source: .you,
                  createdAt: Fx.mon(0)),
            Entry(title: "Lunch", start: Fx.mon(12, 15, plusDays: 1), end: Fx.mon(12, 45, plusDays: 1), category: CategoryTree.meals,
                  source: .you, createdAt: Fx.mon(0)),
            Entry(title: "Concert", start: Fx.mon(19, plusDays: 2), end: Fx.mon(1, plusDays: 3), category: CategoryTree.extracurricular,
                  source: .you, createdAt: Fx.mon(0)),
            Entry(title: "Chem test", start: Fx.mon(19, plusDays: 1), end: Fx.mon(20, plusDays: 1), category: CategoryTree.studying,
                  taskId: id("Chem test"), source: .you, createdAt: Fx.mon(0)),
        ]).map { e in var e = e; e.id = Planner.stableUUID("extra|\(e.title)"); return e }
        out.append(("rules", r))

        let crunch = [item("Big essay", .essay, due: Fx.mon(23, 59, plusDays: 1), minutes: 600, importance: 5, difficulty: 3),
                      item("Math set", .assignment, due: Fx.mon(23, 59, plusDays: 1), minutes: 240, importance: 4),
                      item("Art", .project, due: Fx.mon(23, 59, plusDays: 2), minutes: 300, importance: 1),
                      item("Vocab", .quiz, due: Fx.mon(9, plusDays: 2), minutes: 90, importance: 2)]
        out.append(("crunch", input(now: Fx.mon(15, 30), items: crunch)))
        var sleepy = input(now: Fx.mon(15, 30), items: crunch)
        sleepy.items[0].sleepCutMinutes = 60
        sleepy.items[1].mealMinutes = 15
        out.append(("crunchSleep", sleepy))

        out.append(("night", input(now: Fx.mon(2, plusDays: 1), items: basicItems)))
        var plain = input(now: Fx.mon(10, plusDays: 5), items: basicItems + stepItems, horizon: 7)
        plain.preferences.assumeRoutines = false
        plain.preferences.planSleep = true
        out.append(("noRoutines", plain))
        out.append(("noTimetable", input(now: Fx.mon(9), items: basicItems, entries: [], routines: [])))

        let now = Fx.mon(16, 40, plusDays: 2)
        for s in [Scenario.today, .history, .evening, .alerts] {
            let st = scenario(s, now: now)
            var i = PlannerInput(now: now, calendar: cal, items: st.items, preferences: st.prefs, health: st.health,
                                 moods: st.moods, routines: [], horizonDays: 7, entries: st.entries, categories: st.categories)
            i.habits = Habits.detect(i.entries, tree: st.categories, now: now, calendar: cal)
            out.append(("scenario.\(s.rawValue)", i))
        }
        return out
    }

    func name(_ id: UUID?, _ input: PlannerInput) -> String {
        guard let id else { return "-" }
        return input.items.first { $0.id == id }?.title ?? id.uuidString
    }

    func t(_ d: Date?) -> String { d.map { "\(Int($0.timeIntervalSince1970))" } ?? "-" }

    func render(_ p: Plan, _ input: PlannerInput) -> String {
        var lines = p.blocks.map { b in
            let bid = b.kind == .free || b.kind == .gap ? "-" : b.id.uuidString
            return [bid, b.kind.rawValue, t(b.start), t(b.end), b.title, name(b.itemId, input), b.hint ?? "-",
                    "\(b.borrowsSleep)", "\(b.usesFreeTime)", b.color ?? "-", b.sourceId ?? "-"].joined(separator: "|")
        }
        lines += p.warnings.map { "warn|\($0.level)|\($0.message)|\(name($0.itemId, input))|\($0.shortfall ?? -1)" }
        lines += shortfalls(p.shortfalls, input)
        lines.append("sleep|\(p.sleepTradeoffMinutes)|load|\(p.loadFactor)|gen|\(t(p.generatedAt))")
        lines += p.wakePlans.map { "wake|\(t($0.day))|\(t($0.wake))|\(t($0.leaveBy))|\(t($0.firstCommitment))|\($0.reason)" }
        lines += (p.mutes ?? []).map { "mute|\(t($0.day))|\($0.kind?.rawValue ?? "all")" }
        return lines.joined(separator: "\n")
    }

    func shortfalls(_ s: [UUID: Int], _ input: PlannerInput) -> [String] {
        s.map { "short|\(name($0.key, input))|\($0.value)" }.sorted()
    }

    func renderNudges(_ n: [PlannedNudge], _ input: PlannerInput) -> String {
        n.map { [$0.id, $0.kind.rawValue, t($0.at), $0.title, $0.body, $0.blockId?.uuidString ?? "-", name($0.itemId, input),
                 $0.deeplink ?? "-", "\($0.urgent)"].joined(separator: "|") }.joined(separator: "\n")
    }

    func renderAll() -> [(String, String)] {
        var out: [(String, String)] = []
        for (key, input) in cases() {
            let plan = Planner.plan(input)
            var text = render(plan, input)
            if let f = Planner.forecastEstimates(input, likely: plan) {
                text += "\nforecast\n" + (shortfalls(f.likelyShortfalls, input) + ["--"] + shortfalls(f.conservativeShortfalls, input))
                    .joined(separator: "\n")
            }
            let decisions = FitDecisions.make(plan: plan, items: input.items, now: input.now)
            for d in decisions.prefix(2) {
                text += "\ndecision|\(d.title)|\(d.minutes)|\(d.items.map { name($0, input) })|\(d.critical)"
                for o in FitDecisions.outcomes(for: d, input: input, shortfalls: plan.shortfalls) {
                    text += "\noutcome|\(o.option.rawValue)|\(o.remaining)"
                }
            }
            out.append(("plan.\(key)", text))
            for (level, live) in [(NudgeLevel.gentle, false), (.standard, false), (.persistent, false), (.standard, true)] {
                var s = NudgeSettings(); s.level = level
                let started = plan.blocks.first { $0.isStudy && $0.itemId != nil && $0.end > input.now }?.id
                var n = Fx.nudgeInput(now: input.now, calendar: cal, plan: plan, items: input.items, settings: s,
                                      startedBlockId: level == .persistent ? started : nil,
                                      snoozedBlockIds: level == .standard && !live ? Set(started.map { [$0] } ?? []) : [],
                                      running: !live ? nil : Entry(id: id("run"), title: "Reading", start: input.now,
                                                                             end: nil, category: CategoryTree.studying, source: .you),
                                      timeLabel: { "\(Int($0.timeIntervalSince1970))" }, liveActivity: live)
                n.entries = input.entries
                n.weekWorkMinutes = 300
                out.append(("nudges.\(key).\(level)\(live ? ".live" : "")", renderNudges(NudgePlanner.plan(n), input)))
            }
        }
        out += timelines()
        return out
    }

    func timelines() -> [(String, String)] {
        let now = Fx.mon(16, 40, plusDays: 2)
        var out: [(String, String)] = []
        for s in [Scenario.today, .history, .evening] {
            let st = scenario(s, now: now)
            for back in [0, 1, 3] {
                let day = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now))!
                let next = cal.date(byAdding: .day, value: 1, to: day)!
                var d = DayInputs(day: day, entries: st.entries, categories: st.categories, routines: Routine.defaults,
                                  itemsById: Dictionary(uniqueKeysWithValues: st.items.map { ($0.id, $0) }),
                                  health: st.health.first { cal.isDate($0.day, inSameDayAs: day) },
                                  nextHealth: st.health.first { cal.isDate($0.day, inSameDayAs: next) },
                                  screen: ScreenDay(day: day, distractingMinutes: 70 + back * 20), prefs: st.prefs,
                                  motion: [MotionSpan(id: id("m"), start: day.addingTimeInterval(15 * 3600 + 300),
                                                      end: day.addingTimeInterval(15 * 3600 + 1800), kind: .walking, confidence: 2)],
                                  scrollSessions: [ScrollSession(id: id("s"), app: "TikTok", openedAt: day.addingTimeInterval(20 * 3600),
                                                                 endedAt: day.addingTimeInterval(20 * 3600 + 1500), endSource: .closed)],
                                  scrollingApps: ["TikTok": true])
                d.homeArrivals = [day.addingTimeInterval(15 * 3600 + 2400)]
                for n in [now, nil] {
                    let segs = TimelineBuilder.segments(d, calendar: cal, now: n)
                    out.append(("timeline.\(s.rawValue).\(back).\(n == nil ? "all" : "now")",
                                segs.map { "\(t($0.start))|\(t($0.end))|\($0.category.rawValue)|\($0.label)|\($0.inferred)" }
                                    .joined(separator: "\n")))
                }
            }
        }
        return out
    }

    func testRendersAreDeterministic() {
        XCTAssertEqual(renderAll().map(\.1), renderAll().map(\.1))
    }

    func testPlanWithForecastReusesTheConservativePlan() {
        var forecasts = 0
        for (key, input) in cases() {
            let (plan, forecast) = Planner.planWithForecast(input)
            XCTAssertEqual(render(plan, input), render(Planner.plan(input), input), key)
            let fresh = Planner.forecastEstimates(input, likely: plan)
            XCTAssertEqual(forecast?.likelyShortfalls, fresh?.likelyShortfalls, key)
            XCTAssertEqual(forecast?.conservativeShortfalls, fresh?.conservativeShortfalls, key)
            let run = Planner.planned(input)
            if !run.widened, let high = run.conservative, let again = Planner.conservative(input) {
                XCTAssertEqual(render(high.plan, input), render(again.plan, input), key)
                forecasts += 1
            }
        }
        XCTAssertGreaterThan(forecasts, 3)
    }

    func testPlansNudgesAndTimelinesMatchTheirPins() throws {
        let all = renderAll()
        if let dir = ProcessInfo.processInfo.environment["PLANNER_GOLDEN_DUMP"] {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (k, v) in all { try v.write(toFile: "\(dir)/\(k).txt", atomically: true, encoding: .utf8) }
        }
        var got: [String: String] = [:]
        for (k, v) in all { got[k] = Planner.stableUUID(v).uuidString.prefix(13).lowercased() }
        let missing = Self.pins.isEmpty
        for (k, v) in got.sorted(by: { $0.key < $1.key }) {
            if missing { print("        \"\(k)\": \"\(v)\",") } else { XCTAssertEqual(v, Self.pins[k], k) }
        }
        XCTAssertEqual(Set(got.keys), Set(Self.pins.keys))
    }

    static let pins: [String: String] = [
        "nudges.basic.gentle": "b60aec1b-ae61",
        "nudges.basic.persistent": "8d030477-f248",
        "nudges.basic.standard": "5c5329fd-c2b5",
        "nudges.basic.standard.live": "8b1fc2fb-30b9",
        "nudges.basicAfternoon.gentle": "6a8e1511-725b",
        "nudges.basicAfternoon.persistent": "c65edff7-e610",
        "nudges.basicAfternoon.standard": "3990c47e-9ae4",
        "nudges.basicAfternoon.standard.live": "2b6baf20-e89f",
        "nudges.constraints.gentle": "24dd4f3e-9a43",
        "nudges.constraints.persistent": "53d78f19-053f",
        "nudges.constraints.standard": "01039487-b768",
        "nudges.constraints.standard.live": "68311ad5-ccd6",
        "nudges.crunch.gentle": "62f0ea4c-acac",
        "nudges.crunch.persistent": "6aa6a554-40fb",
        "nudges.crunch.standard": "c29b623f-045e",
        "nudges.crunch.standard.live": "68311ad5-ccd6",
        "nudges.crunchSleep.gentle": "9a7e97a5-0587",
        "nudges.crunchSleep.persistent": "ade5624a-aa49",
        "nudges.crunchSleep.standard": "b609d02e-720e",
        "nudges.crunchSleep.standard.live": "68311ad5-ccd6",
        "nudges.hardDay.gentle": "ca7820be-d374",
        "nudges.hardDay.persistent": "39cc560f-b775",
        "nudges.hardDay.standard": "e524bcbb-3e81",
        "nudges.hardDay.standard.live": "8b1fc2fb-30b9",
        "nudges.heavy.gentle": "f0c70e20-4625",
        "nudges.heavy.persistent": "7dfd15ad-2b4d",
        "nudges.heavy.standard": "4f425d81-e6d6",
        "nudges.heavy.standard.live": "68311ad5-ccd6",
        "nudges.night.gentle": "2f9d18f3-fbda",
        "nudges.night.persistent": "bed4ec74-f4b6",
        "nudges.night.standard": "6f7ef1d8-6944",
        "nudges.night.standard.live": "68311ad5-ccd6",
        "nudges.noRoutines.gentle": "c866fb56-1610",
        "nudges.noRoutines.persistent": "be0358c7-feaa",
        "nudges.noRoutines.standard": "8204f0dc-b402",
        "nudges.noRoutines.standard.live": "25232284-e49c",
        "nudges.noTimetable.gentle": "ff972922-f078",
        "nudges.noTimetable.persistent": "badbf019-a77d",
        "nudges.noTimetable.standard": "84febabd-a614",
        "nudges.noTimetable.standard.live": "25232284-e49c",
        "nudges.previousKept.gentle": "f0c70e20-4625",
        "nudges.previousKept.persistent": "7dfd15ad-2b4d",
        "nudges.previousKept.standard": "4f425d81-e6d6",
        "nudges.previousKept.standard.live": "68311ad5-ccd6",
        "nudges.previousMoved.gentle": "9cb369ef-0557",
        "nudges.previousMoved.persistent": "25799806-b851",
        "nudges.previousMoved.standard": "5783d31e-6812",
        "nudges.previousMoved.standard.live": "68311ad5-ccd6",
        "nudges.rules.gentle": "986ddb63-f4e3",
        "nudges.rules.persistent": "a04b347f-1930",
        "nudges.rules.standard": "4981c407-f9da",
        "nudges.rules.standard.live": "25232284-e49c",
        "nudges.scenario.alerts.gentle": "93c7ffdd-9a71",
        "nudges.scenario.alerts.persistent": "be6361c6-443f",
        "nudges.scenario.alerts.standard": "4f76feda-2469",
        "nudges.scenario.alerts.standard.live": "1c6c8e60-c8bd",
        "nudges.scenario.evening.gentle": "51720065-58aa",
        "nudges.scenario.evening.persistent": "ba9ba246-9fe4",
        "nudges.scenario.evening.standard": "093d4453-3088",
        "nudges.scenario.evening.standard.live": "1c6c8e60-c8bd",
        "nudges.scenario.history.gentle": "51720065-58aa",
        "nudges.scenario.history.persistent": "ba9ba246-9fe4",
        "nudges.scenario.history.standard": "093d4453-3088",
        "nudges.scenario.history.standard.live": "1c6c8e60-c8bd",
        "nudges.scenario.today.gentle": "9a756fe0-59b3",
        "nudges.scenario.today.persistent": "42b1c2d8-ea05",
        "nudges.scenario.today.standard": "7bb3a940-58bd",
        "nudges.scenario.today.standard.live": "1c6c8e60-c8bd",
        "nudges.steps.gentle": "a410f843-8dda",
        "nudges.steps.persistent": "66ecdebb-414e",
        "nudges.steps.standard": "c9f45b0b-a932",
        "nudges.steps.standard.live": "68311ad5-ccd6",
        "nudges.tired.gentle": "b60aec1b-ae61",
        "nudges.tired.persistent": "8d030477-f248",
        "nudges.tired.standard": "5c5329fd-c2b5",
        "nudges.tired.standard.live": "8b1fc2fb-30b9",
        "plan.basic": "4e0aeae2-4479",
        "plan.basicAfternoon": "ec33f3e2-ef63",
        "plan.constraints": "aae37f9a-82a9",
        "plan.crunch": "647b2315-2590",
        "plan.crunchSleep": "fb850f08-1d15",
        "plan.hardDay": "09c65043-7b6c",
        "plan.heavy": "5c10661c-9c26",
        "plan.night": "42217424-e8ad",
        "plan.noRoutines": "6ce3fd11-7f9f",
        "plan.noTimetable": "1cd73f79-b889",
        "plan.previousKept": "a196c707-a0d2",
        "plan.previousMoved": "a1047396-1b84",
        "plan.rules": "b8ec48a3-e699",
        "plan.scenario.alerts": "1d0bbbd5-8a95",
        "plan.scenario.evening": "dc2794a0-a9bc",
        "plan.scenario.history": "dc2794a0-a9bc",
        "plan.scenario.today": "16083b3a-fdaf",
        "plan.steps": "611f3927-a2c5",
        "plan.tired": "c8a6dfeb-2f04",
        "timeline.evening.0.all": "afd6863b-c80e",
        "timeline.evening.0.now": "8485cd42-6917",
        "timeline.evening.1.all": "fb9c31f1-0b26",
        "timeline.evening.1.now": "fb9c31f1-0b26",
        "timeline.evening.3.all": "45d81cdf-3a07",
        "timeline.evening.3.now": "45d81cdf-3a07",
        "timeline.history.0.all": "ec1ff955-ba3d",
        "timeline.history.0.now": "ade67455-7c9e",
        "timeline.history.1.all": "fb9c31f1-0b26",
        "timeline.history.1.now": "fb9c31f1-0b26",
        "timeline.history.3.all": "45d81cdf-3a07",
        "timeline.history.3.now": "45d81cdf-3a07",
        "timeline.today.0.all": "ec1ff955-ba3d",
        "timeline.today.0.now": "ade67455-7c9e",
        "timeline.today.1.all": "866f74fa-bafd",
        "timeline.today.1.now": "866f74fa-bafd",
        "timeline.today.3.all": "34e9ae11-18d5",
        "timeline.today.3.now": "34e9ae11-18d5",
    ]
}
