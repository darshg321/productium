import Foundation

// v1.6 H: schema 8 is the first of the new line; older data (1.5 and before) is refused, not converted. Adding a
// stored change: bump `AppState.schema`, add a step below, and extend `MigrationTests` (the `state-1.6.json` fixture
// must lose nothing). state.json, restores and backups all go through `upgrade`.

public enum Migrations {
    /// The oldest schema that can be read. Anything older is from before 1.6.
    public static let oldest = 8

    struct Step {
        var from: Int
        var run: (inout AppState, Date) -> Void
    }

    static let steps: [Step] = [Step(from: 8) { state, _ in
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
                    guard let from = run.remapped[state.entries[j].id], from != CategoryTree.other,
                          let old = run.treeBefore.node(from), old.parentId == CategoryTree.free,
                          let restored = protected.first(where: { $0.name.plainKey == old.name.plainKey }) else { continue }
                    state.entries[j].category = restored.id
                }
            }
            for (id, category) in state.taxonomy.runs[i].remapped where category == duplicate {
                state.taxonomy.runs[i].remapped[id] = CategoryTree.free
            }
        }
    }, Step(from: 9) { state, now in
        EntryBuilder.repairPlaces(&state.entries, trace: state.trace, book: state.placeBook,
                                  home: state.places.first { $0.id == "home" }, tree: state.categories, now: now)
    }, Step(from: 10) { state, _ in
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
    }, Step(from: 11) { _, _ in }, Step(from: 12) { _, _ in }, Step(from: 13) { _, _ in }, Step(from: 14) { state, _ in
        // v1.8: buttons that are one activity ("Get ready" / "Getting ready") become one; WorkItem's new optional
        // choices (`sleepCutMinutes`, `mealMinutes`) decode as nil.
        ActivityIdentity.mergeDuplicates(&state.quickStarts, entries: state.entries)
    }, Step(from: 15) { state, _ in
        // v1.8: Mixed Home Time joins Essentials; the experiment, step refinements, merges and pinned beliefs are
        // new optional fields that decode as nil.
        if state.categories.node(CategoryTree.homeTime) == nil,
           let node = CategoryTree.seedNodes.first(where: { $0.id == CategoryTree.homeTime }),
           state.categories.node(CategoryTree.essentials) != nil {
            state.categories.nodes.append(node)
        }
    }]

    /// The schema stored data was written with (0: unreadable), read without decoding the rest.
    public static func storedSchema(_ data: Data) -> Int {
        struct Head: Decodable { var schema: Int? }
        return (try? JSONDecoder().decode(Head.self, from: data))?.schema ?? 0
    }

    /// Runs the steps from `stored` up to the current schema. Returns the schemas it migrated through.
    @discardableResult
    public static func upgrade(_ s: inout AppState, from stored: Int, now: Date = Date()) -> [Int] {
        var done: [Int] = []
        var v = stored
        while v < AppState.schema, let step = steps.first(where: { $0.from == v }) {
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
