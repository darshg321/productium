import Foundation

// v1.6 H: schema 8 is the first of the new line; older data (1.5 and before) is refused, not converted. Adding a
// stored change: bump `AppState.schema`, add a step below, and extend `MigrationTests` (the `state-1.6.json` fixture
// must lose nothing). state.json, restores and backups all go through `upgrade`.

public enum Migrations {
    /// The oldest schema that can be read. Anything older is from before 1.6.
    public static let oldest = 8

    /// Fields schema 17 stopped storing (nothing read them); an older state's values are dropped on decode.
    /// "a.b" is a field inside a field, "a[].b" a field of each element.
    public static let retired: [String] = [
        "metricTiles", "pinnedCharts", "learned.estimateRatio", "items[].completedMinutes", "prefs.allowSleepTradeoffs",
        "prefs.interests", "prefs.wakeAlarms", "integrations.photos", "health[].hrv", "prefs.nudges.alarms",
        "prefs.nudges.scrollCheckIns", "prefs.nudges.deadlines", "prefs.nudges.movement", "prefs.nudges.daylight",
        "prefs.nudges.arrivingHome",
        // v2.0 (schema 20): life goals, if-then reminders, the screen-time taper, celebrations, the Review experiment
        // and the weekly note are gone (plan §4); the score board went with them.
        "lifeGoals", "items[].lifeGoalId", "goals[].lifeGoalId", "policy.intentions", "taper", "rewards", "rewardSettings",
        "experiment", "review", "leaderboard.boards", "leaderboard.lastPost", "leaderboard.lastPostAt",
    ]

    struct Step {
        var from: Int
        var run: (inout AppState, Date) -> Void
    }

    static let steps: [Step] = [
        Step(from: 8, run: step8),
        Step(from: 9, run: step9),
        Step(from: 10, run: step10),
        Step(from: 11, run: step11),
        Step(from: 12, run: step12),
        Step(from: 13, run: step13),
        Step(from: 14, run: step14),
        Step(from: 15, run: step15),
        Step(from: 16, run: step16),
        Step(from: 17, run: step17),
        Step(from: 18, run: step18),
        Step(from: 19, run: step19),
        Step(from: 20, run: step20),
        Step(from: 21, run: step21),
        Step(from: 22, run: step22),
        Step(from: 23, run: step23),
    ]

    /// v2.1 §2, §11.1 (schema 21 → 22): reality checks start empty, and entries from before have no sensor confidence
    /// (none is a draft, so the deck starts with what's sensed from now on).
    static func step21(_ state: inout AppState, _: Date) {}

    /// v2.1 §6.3–6.4, §11.3–11.4 (schema 23 → 24): sleep nights, quest bonuses (`XPBonus.key`), terms and commitments
    /// start empty.
    static func step23(_ state: inout AppState, _: Date) {}

    /// v2.1 §4.3 (schema 22 → 23): tasks carry their details. Open ones without any are asked once, on the Board's
    /// Details panel; task records learn per unit from now on.
    static func step22(_ state: inout AppState, _: Date) {
        for i in state.items.indices where state.items[i].isOpen && TaskDetailEstimates.asks(state.items[i]) {
            state.items[i].needsDetails = true
        }
    }

    /// v2.1 §6.1 (schema 20 → 21): the streak counts lit days. Every closed day, and every day with the minimum of
    /// work, is lit; at most two freezes are held.
    static func step20(_ state: inout AppState, _: Date) {
        state.ledger.lit.formUnion(state.ledger.closed)
        Streaks.lightFromWork(&state.ledger)
        state.ledger.freezes = min(state.ledger.freezes, Streaks.maxFreezes)
    }

    /// v2.0 §4–§5.6 (schema 19 → 20): what the plan removes is dropped on decode (`retired`); levels, closed days and
    /// findings start empty. A daily time target becomes a weekly one, so each goal has one number (a skill's weekly
    /// target), and the queue is balanced by it.
    static func step19(_ state: inout AppState, _: Date) {
        for i in state.goals.indices where state.goals[i].direction == .atLeast && !state.goals[i].isCount && state.goals[i].period == .day {
            state.goals[i].period = .week
            state.goals[i].target *= 7
        }
    }

    static func step8(_ state: inout AppState, _: Date) {
        let duplicate = "free2"
        func repair(_ tree: inout CategoryTree) {
            guard let node = tree.node(duplicate), node.parentId == nil, node.name.plainKey == "free",
                  let free = tree.node(CategoryTree.free) else { return }
            for i in tree.nodes.indices where tree.nodes[i].parentId == duplicate {
                tree.nodes[i].parentId = free.id
                tree.nodes[i].group = free.group
            }
            tree.nodes.removeAll { $0.id == duplicate }
        }
        guard state.categories.node(duplicate)?.name.plainKey == "free" else { return }
        repair(&state.categories)
        for i in state.entries.indices where state.entries[i].category == duplicate { state.entries[i].category = CategoryTree.free }
        for i in state.items.indices where state.items[i].category == duplicate { state.items[i].category = CategoryTree.free }
        for i in state.quickStarts.buttons.indices where state.quickStarts.buttons[i].category == duplicate {
            state.quickStarts.buttons[i].category = CategoryTree.free
        }
        state.categoryRules.remap(duplicate, to: CategoryTree.free)
        let protected = state.categories.children(CategoryTree.free).filter(\.yours)
        for i in state.taxonomy.runs.indices {
            repair(&state.taxonomy.runs[i].treeBefore)
            if !state.taxonomy.runs[i].reverted {
                let run = state.taxonomy.runs[i]
                for j in state.entries.indices where state.entries[j].category == CategoryTree.messaging && !state.entries[j].filedByYou {
                    guard let from = run.remapped[state.entries[j].id], from != CategoryTree.unlabelled,
                          let old = run.treeBefore.node(from), old.parentId == CategoryTree.free,
                          let restored = protected.first(where: { $0.name.plainKey == old.name.plainKey }) else { continue }
                    state.entries[j].category = restored.id
                }
            }
            for (id, category) in state.taxonomy.runs[i].remapped where category == duplicate {
                state.taxonomy.runs[i].remapped[id] = CategoryTree.free
            }
        }
    }

    static func step9(_ state: inout AppState, _ now: Date) {
        EntryBuilder.repairPlaces(&state.entries, trace: state.trace, book: state.placeBook,
                                  home: state.savedHome, tree: state.categories, now: now)
    }

    static func step10(_ state: inout AppState, _: Date) {
        // v1.7.6: Meals is Food (making food counts too), and the Eating button is Food.
        if let i = state.categories.nodes.firstIndex(where: { $0.id == CategoryTree.meals }), state.categories.nodes[i].name == "Meals" {
            state.categories.nodes[i].name = "Food"
        }
        guard state.quickStarts.button(for: "Food") == nil,
              let i = state.quickStarts.buttons.firstIndex(where: { $0.title == "Eating" && $0.category == CategoryTree.meals }) else { return }
        state.quickStarts.buttons[i].title = "Food"
        for alias in ["Eating", "Cooking", "Making food", "Preparing food"] where !state.quickStarts.buttons[i].aliases.contains(alias) {
            state.quickStarts.buttons[i].aliases.append(alias)
        }
    }

    /// 11–13 changed only optional fields, which decode as nil.
    static func step11(_: inout AppState, _: Date) {}
    static func step12(_: inout AppState, _: Date) {}
    static func step13(_: inout AppState, _: Date) {}

    static func step14(_ state: inout AppState, _: Date) {
        // v1.8: buttons that are one activity ("Get ready" / "Getting ready") become one; WorkItem's new optional
        // choices (`sleepCutMinutes`, `mealMinutes`) decode as nil.
        ActivityIdentity.mergeDuplicates(&state.quickStarts, entries: state.entries)
    }

    /// v1.8: the experiment, step refinements, merges and pinned beliefs are new optional fields that decode as nil.
    /// (Mixed Home Time, added here once, is gone again in `step18`.)
    static func step15(_: inout AppState, _: Date) {}

    /// v1.9: dead fields stop being stored (`retired`); a taxonomy run's after-state and filings, and a refinement's
    /// step order, are new optional fields that decode as nil.
    static func step16(_: inout AppState, _: Date) {}

    /// v2.0: every task has a category (steps take their parent's). Follow-through is judged by the day, so the
    /// per-session figure, which counted every moved session as skipped, starts over.
    static func step17(_ state: inout AppState, _ now: Date) {
        state.categories.fileTasks(&state.items)
        state.learned.adherence = LearnedModel().adherence
        state.learned.adherenceSamples = 0
        state.learned.learnedThrough = DayKeys.key(now.addingTimeInterval(-86400), Calendar.current)
    }

    /// v2.0 tracking: Other, Transition and Mixed Home Time are gone (what was filed there is unlabelled; Other's
    /// own children move to Free Time), a stray Exercise root joins Free Time, and Projects is a seed.
    static func step18(_ state: inout AppState, _: Date) {
        for id in CategoryTree.retired where state.categories.node(id) != nil {
            state.categories.retire(id, into: CategoryTree.free)
        }
        state.remapCategories(Dictionary(uniqueKeysWithValues: CategoryTree.retired.map { ($0, CategoryTree.unlabelled) }))
        if let free = state.categories.node(CategoryTree.free),
           let i = state.categories.nodes.firstIndex(where: { $0.parentId == nil && $0.name.plainKey == "exercise" }) {
            let id = state.categories.nodes[i].id
            state.categories.nodes[i].parentId = free.id
            for j in state.categories.nodes.indices where state.categories.isUnder(state.categories.nodes[j].id, id) {
                state.categories.nodes[j].group = free.group
            }
        }
        if state.categories.node(CategoryTree.projects) == nil, state.categories.node(CategoryTree.work) != nil,
           let seed = CategoryTree.seedNodes.first(where: { $0.id == CategoryTree.projects }) {
            state.categories.nodes.append(seed)
        }
        // §5.3: one activity, one row. Twin categories and twin tiles (two wordings of one name) merge.
        state.remapCategories(state.categories.mergeTwins())
        ActivityIdentity.mergeDuplicates(&state.quickStarts, entries: state.entries)
    }

    /// The schema stored data was written with (0: unreadable), read without decoding the rest.
    public static func storedSchema(_ data: Data) -> Int {
        struct Head: Decodable { var schema: Int? }
        return (try? ExportBundle.decoder().decode(Head.self, from: data))?.schema ?? 0
    }

    /// Stored data from a newer build: refused as it is, never decoded, set aside or saved over.
    public static func newer(_ data: Data) -> NewerSchema? {
        let stored = storedSchema(data)
        return stored > AppState.schema ? NewerSchema(schema: stored) : nil
    }

    /// Runs the steps from `stored` up to the current schema. Returns the schemas it migrated through.
    @discardableResult
    public static func upgrade(_ s: inout AppState, from stored: Int, now: Date = Date()) -> [Int] {
        var done: [Int] = []
        var v = stored
        while v < AppState.schema {
            // A missing step would skip every one after it and still stamp the schema (`MigrationTests` checks the chain).
            guard let step = steps.first(where: { $0.from == v }) else {
                assertionFailure("no migration from schema \(v)")
                break
            }
            step.run(&s, now)
            done.append(v)
            v += 1
        }
        s.schema = AppState.schema
        return done
    }
}

/// Stored data from before 1.6 (schema < `Migrations.oldest`).
public struct BeforeBaseline: Error, CustomStringConvertible {
    public var schema: Int
    public var description: String { "This backup is from before 1.6. Restore it with 1.5, or start fresh." }
}

/// Stored data from a newer build (schema > `AppState.schema`); decoding it here would drop what this build can't read.
public struct NewerSchema: Error, CustomStringConvertible {
    public var schema: Int
    public var description: String { "This backup is from a newer Productium. Update the app, then restore it." }
}

/// Set as `JSONDecoder.userInfo[DecodeReport.key]` to learn which `AppState` fields fell back to their defaults.
public final class DecodeReport: @unchecked Sendable {
    public static let key = CodingUserInfoKey(rawValue: "productium.decodeReport")!
    public var unreadKeys: [String] = []
    public init() {}
}
