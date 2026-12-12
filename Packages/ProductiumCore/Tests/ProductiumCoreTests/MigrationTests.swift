import XCTest
@testable import ProductiumCore

/// v1.6 H: `state-1.6.json` (the `history` scenario, schema 8) decodes on every later schema with nothing lost, and
/// anything from before 1.6 is refused.
final class MigrationTests: XCTestCase {
    let cal = Fx.cal

    static func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "state-1.6", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    func encoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys; return e }
    func object(_ d: Data) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

    /// The stored JSON without the fields a migration retired (`Migrations.retired`).
    func withoutRetired(_ o: [String: Any]) -> [String: Any] {
        func drop(_ path: [Substring], from v: Any) -> Any {
            guard let head = path.first else { return v }
            if head.hasSuffix("[]") {
                let k = String(head.dropLast(2))
                guard var d = v as? [String: Any], let xs = d[k] as? [Any] else { return v }
                d[k] = xs.map { drop(Array(path.dropFirst()), from: $0) }
                return d
            }
            guard var d = v as? [String: Any] else { return v }
            if path.count == 1 { d[String(head)] = nil } else if let inner = d[String(head)] { d[String(head)] = drop(Array(path.dropFirst()), from: inner) }
            return d
        }
        var out: Any = o
        for p in Migrations.retired { out = drop(p.split(separator: "."), from: out) }
        return out as? [String: Any] ?? o
    }

    func testLifeGoalsRoundTripWithoutReplacingTrackingTargets() throws {
        var state = try decoder().decode(AppState.self, from: Self.fixture())
        XCTAssertTrue(state.lifeGoals.isEmpty)
        let recurring = state.goals
        let goal = LifeGoal(title: "Prepare for university")
        let milestone = LifeGoal(title: "Complete applications", parentId: goal.id)
        state.lifeGoals = [goal, milestone]
        state.items[0].lifeGoalId = milestone.id
        let restored = try decoder().decode(AppState.self, from: encoder().encode(state))
        XCTAssertEqual(restored.goals, recurring)
        XCTAssertEqual(restored.lifeGoals, [goal, milestone])
        XCTAssertEqual(restored.items.first?.lifeGoalId, milestone.id)
    }

    func testTargetsKeepTheirLifeGoal() throws {
        var state = try decoder().decode(AppState.self, from: Self.fixture())
        XCTAssertTrue(state.goals.allSatisfy { $0.lifeGoalId == nil }, "schema 13 targets are everyday targets")
        let goal = LifeGoal(title: "Get fit")
        state.lifeGoals = [goal]
        var target = Goal(title: "Exercise", measure: .category(CategoryTree.free), period: .week, target: 180, createdAt: Fx.mon(8))
        target.lifeGoalId = goal.id
        state.goals.append(target)
        let restored = try decoder().decode(AppState.self, from: encoder().encode(state))
        XCTAssertEqual(restored.goals.last?.lifeGoalId, goal.id)
    }

    /// `WRITE_FIXTURE=<path> swift test --filter MigrationTests/testWriteFixture` saves a new fixture (only at a schema bump).
    func testWriteFixture() throws {
        guard let path = ProcessInfo.processInfo.environment["WRITE_FIXTURE"] else { return }
        let s = Scenarios.make(.history, now: Fx.mon(16, 40, plusDays: 2), calendar: Fx.cal)
        try encoder().encode(s).write(to: URL(fileURLWithPath: path))
    }

    /// `READ_EXPORT=<path> swift test --filter MigrationTests/testReadsAnExport` checks a real export decodes and plans.
    func testReadsAnExport() throws {
        guard let path = ProcessInfo.processInfo.environment["READ_EXPORT"] else { return }
        let b = try ExportBundle.read(try Data(contentsOf: URL(fileURLWithPath: path)))
        let s = b.state
        print("READ_EXPORT", b.summary, "schema", s.schema, "open tasks", s.items.filter(\.isOpen).map(\.title))
        let again = try ExportBundle.decoder().decode(ExportBundle.self, from: try ExportBundle.encoder().encode(b))
        XCTAssertEqual(again.state.entries.count, s.entries.count)
        var input = PlannerInput(now: b.exportedAt, calendar: .current, items: s.items, preferences: s.prefs, learned: s.learned,
                                 health: s.health, moods: s.moods, routines: [], horizonDays: 14, entries: s.entries, rules: s.rules)
        input.categories = s.categories
        let plan = Planner.plan(input)
        print("READ_EXPORT plan", plan.blocks.filter(\.isStudy).count, "study blocks;", plan.warnings.map(\.message))
        let decisions = FitDecisions.make(plan: plan, items: s.items, now: b.exportedAt)
        print("READ_EXPORT decisions", decisions.map { $0.message(now: b.exportedAt, calendar: .current) })
        for d in decisions.prefix(2) {
            let o = FitDecisions.outcomes(for: d, input: input, shortfalls: plan.shortfalls)
            print("READ_EXPORT options", d.title, o.map { "\($0.option.title): \($0.detail)" })
        }
        print("READ_EXPORT buttons", s.quickStarts.live.filter { $0.category == CategoryTree.gettingReady }.map { "\($0.title) \($0.aliases)" })
    }

    /// READ_EXPORT=<a real export>: it loads at the current schema and re-exports with the same counts.
    func testARealExportMigratesAndRoundTrips() throws {
        guard let path = ProcessInfo.processInfo.environment["READ_EXPORT"] else { return }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let raw = try object(data)
        let b = try ExportBundle.read(data)
        XCTAssertEqual(b.state.schema, AppState.schema)
        let stored = try XCTUnwrap(raw["state"] as? [String: Any])
        XCTAssertEqual(b.state.entries.count, (stored["entries"] as? [Any])?.count)
        XCTAssertEqual(b.state.items.count, (stored["items"] as? [Any])?.count)
        let again = try ExportBundle.read(ExportBundle.encoder().encode(b))
        XCTAssertEqual(again.state.entries.count, b.state.entries.count)
        XCTAssertEqual(again.state.items.count, b.state.items.count)
        print("READ_EXPORT round trip", stored["schema"] ?? "?", "→", again.state.schema, again.state.entries.count, "entries", again.state.items.count, "tasks")
    }

    func testExportDailyPerformance() throws {
        guard let path = ProcessInfo.processInfo.environment["READ_EXPORT"] else { return }
        let b = try ExportBundle.read(Data(contentsOf: URL(fileURLWithPath: path)))
        let s = b.state
        let cal = Fx.calendar(try XCTUnwrap(TimeZone(identifier: b.device.timeZone)))
        let now = b.exportedAt
        var day = cal.startOfDay(for: s.trackingSince ?? now)
        let limit = DayRings.limit(goals: s.goals, taper: s.taper, tree: s.categories)
        func measure(_ name: String, _ work: () -> Void) {
            let start = ContinuousClock.now
            work()
            let elapsed = start.duration(to: .now)
            print(DayKeys.key(day, cal), name, elapsed)
            XCTAssertLessThan(elapsed, .milliseconds(50), "\(DayKeys.key(day, cal)) \(name)")
        }
        while day <= now {
            let cutoff = min(now, Days.dayInterval(day, cal).end.addingTimeInterval(-1))
            measure("rings") {
                _ = DayRings.make(day, asked: s.dayPlans[DayKeys.key(day, cal)] ?? [:], entries: s.entries, items: s.items,
                                  tree: s.categories, limit: limit, now: cutoff, book: s.dayRules, calendar: cal)
            }
            measure("slices") {
                _ = TimeLog.past(.init(entries: s.entries, book: s.dayRules, homeArrivals: []), in: Days.dayInterval(day, cal),
                                 now: cutoff, calendar: cal)
            }
            measure("buttons") {
                let covered = QuickStarts.covered(today: day, items: s.items, planned: s.entries.filter { $0.source == .plan }, calendar: cal)
                _ = s.quickStarts.ranked(entries: s.entries, now: cutoff, covered: covered,
                                         book: s.dayRules, schoolDays: s.prefs.schoolDays, calendar: cal)
            }
            day = Days.dayInterval(day, cal).end
        }
    }

    func testRepairsDuplicateFreeTimeBranch() throws {
        var state = AppState()
        state.schema = 8
        let duplicate = try XCTUnwrap(state.categories.add("free", under: nil))
        let chatting = try XCTUnwrap(state.categories.add("Chatting", under: duplicate.id, yours: true))
        let original = try XCTUnwrap(state.categories.add("Chatting", under: CategoryTree.free))
        let logged = Entry(title: "Chatting", start: Fx.mon(11), end: Fx.mon(12), category: CategoryTree.messaging, source: .you)
        state.entries = [logged]
        state.taxonomy.runs = [TaxonomyRun(at: Fx.mon(14), lines: [], treeBefore: state.categories, remapped: [logged.id: original.id])]
        state.categories.nodes.removeAll { $0.id == original.id }
        let restored = try decoder().decode(AppState.self, from: encoder().encode(state))
        XCTAssertEqual(restored.schema, AppState.schema)
        XCTAssertNil(restored.categories.node(duplicate.id))
        XCTAssertEqual(restored.categories.resolve("Free Time › Chatting")?.id, chatting.id)
        XCTAssertEqual(restored.entries.first?.category, chatting.id)
    }

    func testFixtureIsTheBaseline() throws {
        XCTAssertEqual(Migrations.storedSchema(try Self.fixture()), Migrations.oldest)
    }

    func testNothingIsLost() throws {
        let data = try Self.fixture()
        let old = withoutRetired(try object(data))
        let dec = decoder()
        let report = DecodeReport()
        dec.userInfo[DecodeReport.key] = report
        let s = try dec.decode(AppState.self, from: data)
        XCTAssertEqual(report.unreadKeys, [])
        XCTAssertEqual(s.schema, AppState.schema)
        XCTAssertTrue(s.onboarded)
        let new = try object(try encoder().encode(s))
        XCTAssertEqual(Set(new.keys), Set(old.keys).union(new.keys), "no stored field disappears")
        // v1.7.6 (schema 10 → 11) renames Meals to Food and the Eating button: checked in `testMealsBecomeFood`.
        for (k, v) in old where !["schema", "categories", "quickStarts"].contains(k) {
            XCTAssertEqual(new[k] as? NSObject, v as? NSObject, "\(k) changed")
        }
        // v1.8 (schema 15 → 16) adds Mixed Home Time.
        XCTAssertEqual(s.categories.nodes.count, ((old["categories"] as? [String: Any])?["nodes"].flatMap { $0 as? [Any] }?.count ?? 0) + 1)
        XCTAssertNotNil(s.categories.node(CategoryTree.homeTime))
        XCTAssertEqual(s.quickStarts.buttons.count, (old["quickStarts"] as? [String: Any])?["buttons"].flatMap { $0 as? [Any] }?.count)
        XCTAssertGreaterThan(s.entries.count, 100)
        XCTAssertFalse(s.items.isEmpty)
    }

    func testOneBadElementKeepsTheRestOfItsArray() throws {
        let data = try Self.fixture()
        let clean = try decoder().decode(AppState.self, from: data)
        var o = try object(data)
        var entries = try XCTUnwrap(o["entries"] as? [Any])
        var broken = try XCTUnwrap(entries[2] as? [String: Any])
        broken["start"] = "yesterday"
        entries[2] = broken
        entries.insert("oops", at: 1)
        entries.append(NSNull())
        o["entries"] = entries
        o["items"] = (o["items"] as? [Any] ?? []) + [42]
        let dec = decoder()
        let report = DecodeReport()
        dec.userInfo[DecodeReport.key] = report
        let s = try dec.decode(AppState.self, from: JSONSerialization.data(withJSONObject: o))
        XCTAssertEqual(s.entries.map(\.id), clean.entries.map(\.id).enumerated().filter { $0.offset != 2 }.map(\.element))
        XCTAssertEqual(s.items.map(\.id), clean.items.map(\.id))
        XCTAssertEqual(report.unreadKeys, ["entries (3 of \(entries.count) dropped)", "items (1 of \(clean.items.count + 1) dropped)"])
    }

    func testOutboxAttachmentsDecodeAcrossSchemaChange() throws {
        let data = Data(#"{"schema":11,"outbox":{"items":[{"id":"26D64628-EBCF-4004-8724-E825E55ED6B1","text":"Study","source":"app","at":"2026-11-16T16:00:00Z","attempts":0}]}}"#.utf8)
        var state = try decoder().decode(AppState.self, from: data)
        XCTAssertEqual(state.schema, AppState.schema)
        XCTAssertEqual(state.outbox.items.first?.text, "Study")
        XCTAssertNil(state.outbox.items.first?.images)
        let image = AIImage(mediaType: "image/jpeg", base64: "aW1hZ2U=")
        XCTAssertNotNil(state.outbox.add("", images: [image], source: .app, at: Fx.mon(16)))
        let restored = try decoder().decode(AppState.self, from: ExportBundle.encoder().encode(state))
        XCTAssertEqual(restored.outbox.items.last?.images, [image])
    }

    func testMealsBecomeFood() throws {
        var s = try decoder().decode(AppState.self, from: try Self.fixture())
        XCTAssertEqual(s.categories.node(CategoryTree.meals)?.name, "Food")
        let food = try XCTUnwrap(s.quickStarts.button(for: "Food"))
        XCTAssertEqual(food.category, CategoryTree.meals)
        XCTAssertEqual(s.quickStarts.button(for: "Eating")?.id, food.id, "old Eating logs still start it")
        XCTAssertEqual(s.quickStarts.button(for: "Cooking")?.id, food.id)
        let count = s.quickStarts.buttons.count
        s.quickStarts.seedTemplates(at: Date())
        XCTAssertEqual(s.quickStarts.buttons.count, count, "no second Food button")
    }

    func testDecodedStateIsStable() throws {
        let once = try decoder().decode(AppState.self, from: try Self.fixture())
        let twice = try decoder().decode(AppState.self, from: try encoder().encode(once))
        XCTAssertEqual(try encoder().encode(once), try encoder().encode(twice))
    }

    func testBackupRestores() throws {
        let state = try XCTUnwrap(String(data: try Self.fixture(), encoding: .utf8))
        let bundle = #"{"format":"productium-export","version":5,"exportedAt":"2026-11-25T20:37:00Z","device":{"timeZone":"America/Toronto"},"#
            + #""aboutMe":"","callLog":{"calls":[]},"files":{},"state":"# + state + "}"
        let b = try ExportBundle.read(Data(bundle.utf8))
        XCTAssertEqual(b.state.schema, AppState.schema)
        XCTAssertGreaterThan(b.state.entries.count, 100)
    }

    func testABackupWithDamagedExtrasStillRestores() throws {
        let state = try XCTUnwrap(String(data: try Self.fixture(), encoding: .utf8))
        let bundle = #"{"format":"productium-export","version":5,"callLog":{"calls":[{"feature":"gone"}]},"#
            + #""pendingNotifications":[{"id":1}],"files":[],"state":"# + state + "}"
        let b = try ExportBundle.read(Data(bundle.utf8))
        XCTAssertGreaterThan(b.state.entries.count, 100)
        XCTAssertTrue(b.callLog.calls.isEmpty)
        XCTAssertThrowsError(try ExportBundle.read(Data(#"{"format":"productium-export","version":5}"#.utf8))) {
            guard case ExportBundle.ReadError.unreadable = $0 else { return XCTFail("\($0)") }
        }
    }

    func testBefore16IsRefused() throws {
        XCTAssertThrowsError(try decoder().decode(AppState.self, from: Data(#"{"schema":7,"onboarded":true,"entries":[]}"#.utf8))) {
            XCTAssertTrue($0 is BeforeBaseline, "\($0)")
        }
        let old = #"{"format":"productium-export","version":4,"state":{"schema":7}}"#
        XCTAssertThrowsError(try ExportBundle.read(Data(old.utf8))) {
            guard case ExportBundle.ReadError.oldFormat = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual("\($0)", "This backup is from before 1.6. Restore it with 1.5, or start fresh.")
        }
        let mixed = #"{"format":"productium-export","version":5,"state":{"schema":7}}"#
        XCTAssertThrowsError(try ExportBundle.read(Data(mixed.utf8))) {
            guard case ExportBundle.ReadError.oldFormat = $0 else { return XCTFail("\($0)") }
        }
    }

    func testTheStepsAreOneUnbrokenChainToTheCurrentSchema() {
        XCTAssertEqual(Migrations.steps.map(\.from), Array(Migrations.oldest..<AppState.schema))
    }

    func testANewerSchemaIsRefusedNotEmptied() throws {
        let newer = #"{"format":"productium-export","version":5,"state":{"schema":\#(AppState.schema + 1),"entries":{"new":1}}}"#
        XCTAssertThrowsError(try ExportBundle.read(Data(newer.utf8))) {
            guard case ExportBundle.ReadError.newerFormat(let schema) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(schema, AppState.schema + 1)
        }
        XCTAssertEqual(Migrations.newer(Data(#"{"schema":\#(AppState.schema + 1),"entries":[]}"#.utf8))?.schema, AppState.schema + 1)
        XCTAssertNil(Migrations.newer(Data(#"{"schema":\#(AppState.schema)}"#.utf8)))
        XCTAssertNil(Migrations.newer(try Self.fixture()))
        XCTAssertNil(Migrations.newer(Data("not json".utf8)))
    }

    func testStoredSchemaIsReadAlone() {
        XCTAssertEqual(Migrations.storedSchema(Data(#"{"schema":16,"entries":{"x":1}}"#.utf8)), 16)
        XCTAssertEqual(Migrations.storedSchema(Data("not json".utf8)), 0)
    }

    func testUnreadFieldsAreReported() throws {
        let dec = decoder()
        let report = DecodeReport()
        dec.userInfo[DecodeReport.key] = report
        let s = try dec.decode(AppState.self, from: Data(#"{"schema":\#(AppState.schema),"entries":{"x":1},"onboarded":true}"#.utf8))
        XCTAssertTrue(s.onboarded)
        XCTAssertEqual(report.unreadKeys, ["entries"])
    }

    func testStaleVisitCannotTakeLaterEntriesAndHomeFixWinsForSleep() throws {
        let now = Fx.mon(13)
        let mall = Place(name: "Mall", latitude: 43.55, longitude: -79.71, createdAt: now)
        let home = Place(name: "Home", latitude: 43.60, longitude: -79.71, createdAt: now)
        var s = AppState()
        s.schema = 9
        s.placeBook.places = [mall, home]
        s.trace.visits = [PlaceVisit(latitude: mall.latitude, longitude: mall.longitude, arrival: Fx.mon(14, plusDays: -2))]
        s.trace.points = [TracePoint(at: Fx.mon(3), latitude: home.latitude, longitude: home.longitude, accuracy: 15)]
        s.entries = [
            Entry(title: "Sleep", start: Fx.mon(1), end: Fx.mon(8), category: CategoryTree.sleep, placeId: mall.id, source: .health),
            Entry(title: "Work", start: Fx.mon(9), end: Fx.mon(10), category: CategoryTree.work, placeId: mall.id, source: .you),
        ]
        XCTAssertEqual(Migrations.upgrade(&s, from: 9, now: now), Array(9..<AppState.schema))
        XCTAssertEqual(s.entries[0].placeId, home.id)
        XCTAssertNil(s.entries[1].placeId)

        s.trace.points = []
        s.trace.visits.append(PlaceVisit(latitude: home.latitude, longitude: home.longitude, arrival: Fx.mon(7, 45), departure: Fx.mon(8)))
        s.entries[0].placeId = nil
        EntryBuilder.places(&s.entries, visits: s.trace.visits, book: s.placeBook, since: Fx.mon(0), now: now, calendar: cal)
        XCTAssertEqual(s.entries[0].placeId, home.id)
        XCTAssertNil(s.entries[1].placeId)
    }
}
