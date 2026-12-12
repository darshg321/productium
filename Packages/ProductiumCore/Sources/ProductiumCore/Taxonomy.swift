import Foundation

// v1.2 C5–C6: the background pass that keeps the category tree tidy. One Sonnet call, at most every 4 hours (v1.5), when
// something you logged went into Other, a broad node or a new / thin leaf since the last run, or daily (v1.7.6). It merges,
// renames, moves, creates and files, at most 12 ops a run, and remaps entries so no time is lost. It never touches nodes you named (`yours`), entries you
// filed, seed nodes code relies on, or anything a correction of yours points at. Every run can be reverted.

public struct TaxonomyOp: Codable, Hashable, Sendable {
    /// merge | rename | move | create | file (v1.5: entries titled `name` go `into` a category, and future ones too)
    public var op: String
    public var id: CategoryID?
    public var into: CategoryID?
    public var name: String?
    public var under: CategoryID?
    public var reason: String?

    public init(op: String, id: CategoryID? = nil, into: CategoryID? = nil, name: String? = nil, under: CategoryID? = nil, reason: String? = nil) {
        self.op = op
        self.id = id
        self.into = into
        self.name = name
        self.under = under
        self.reason = reason
    }
}

public struct TaxonomyRun: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var at: Date
    public var lines: [String]
    public var treeBefore: CategoryTree
    /// Entry id → its category before the run (only entries the run moved).
    public var remapped: [UUID: CategoryID]
    public var reverted: Bool
    /// The tree and rules the run left (nil before 1.9): revert keeps categories made since, and the run's filings go.
    public var treeAfter: CategoryTree?
    public var rulesBefore: CategoryRules?
    /// Merged id → where it went, so tasks, buttons and goals follow (`CategoryRetire`).
    public var merged: [CategoryID: CategoryID]?

    public init(id: UUID = UUID(), at: Date, lines: [String], treeBefore: CategoryTree, remapped: [UUID: CategoryID]) {
        self.id = id
        self.at = at
        self.lines = lines
        self.treeBefore = treeBefore
        self.remapped = remapped
        self.reverted = false
    }
}

public struct TaxonomyLog: Codable, Hashable, Sendable {
    public var runs: [TaxonomyRun] = []
    public var lastRun: Date?
    public init() {}

    /// Only the newest run can be reverted: restoring an older one's tree would undo the runs after it.
    public var revertible: UUID? { runs.last.flatMap { $0.reverted ? nil : $0.id } }
}

public enum TaxonomyPass {
    public static let maxOps = 12
    static let seedIds = Set(CategoryTree.seedNodes.map(\.id))

    public static let minHours = 4.0

    /// Due: at most every `minHours`; weekly at least; sooner when 3+ entries you logged went into Other, leaves made
    /// since the last run, or leaves with under 3 entries.
    public static func due(tree: CategoryTree, entries: [Entry], log: TaxonomyLog, now: Date) -> Bool {
        if let l = log.lastRun, now.timeIntervalSince(l) < minHours * 3600 { return false }
        let since = log.lastRun ?? now.addingTimeInterval(-14 * 86400)
        // New or thin as of the last run: what had under 3 entries before it.
        let counts = Dictionary(grouping: entries.filter { $0.source != .plan && $0.createdAt <= since }, by: \.category).mapValues(\.count)
        let thin = Set(tree.nodes.filter { !seedIds.contains($0.id) && (counts[$0.id] ?? 0) < 3 }.map(\.id))
        let recent = entries.filter { $0.createdAt > since && $0.source == .you && !$0.filedByYou
            && (thin.contains($0.category) || broad.contains($0.category)) }
        // v1.7.6: one new title in Other or a broad node is enough, and anything new at all once a day.
        if !recent.isEmpty { return true }
        let anyNew = entries.contains { $0.createdAt > since && $0.source == .you && $0.repeats == nil }
        return log.lastRun.map { now.timeIntervalSince($0) > (anyNew ? 86400 : 7 * 86400) } ?? false
    }

    /// Nodes that say little on their own: time sitting directly in them is worth filing somewhere more exact.
    static let broad: Set<CategoryID> = [CategoryTree.unlabelled, CategoryTree.work, CategoryTree.free, CategoryTree.essentials,
                                         CategoryTree.unproductive]

    /// The model sometimes answers with a name or a path ("Work › Studying") instead of an id.
    static func resolve(_ ref: CategoryID?, in tree: CategoryTree) -> CategoryID? {
        guard let ref else { return nil }
        if tree.node(ref) != nil { return ref }
        let key = ref.plainKey
        if let n = tree.nodes.first(where: { tree.pathText($0.id).plainKey == key }) { return n.id }
        let named = tree.nodes.filter { $0.name.plainKey == key }
        return named.count == 1 ? named[0].id : nil
    }

    public static func system() -> String {
        """
        You keep a high-school student's time categories tidy. The app files every stretch of their day into a tree \
        (at most 3 levels). New leaves get made as things are logged, so duplicates and odd names creep in.

        Return ops (at most \(maxOps); none is a fine answer when it's already tidy):
        - merge {id, into}: the same activity twice ("Bball", "Basketball practice", "Hoops" → one). Entries move to `into`.
        - rename {id, name}: a clearer name ("Vball" → "Volleyball").
        - move {id, under}: a leaf in the wrong branch (Gaming under Work → Free Time).
        - create {name, under}: a parent that groups 3+ existing leaves (then move them).
        - file {name, into}: a title sitting in Other, directly in a broad node (Work, Free Time, Essentials, \
        Unproductive) when a more exact node fits, or clearly misfiled, belongs in an existing node; its time moves.
        Go through the recent titles every run and file each one that isn't where it belongs.
        Each with a short reason. Never touch nodes marked [yours] or [fixed], and keep the student's corrections true: a \
        title they moved somewhere stays there. Prefer fewer, clearer leaves; don't invent detail.
        Split only where the student would compare: study time per subject (Studying › Math, › English) matters; ways \
        of getting somewhere don't (walking, the bus, a ride are all Travel), nor do kinds of meal or getting ready.
        """
    }

    public static let schema: JSONValue = {
        let s = Schemas.str
        return Schemas.obj(["ops": Schemas.arr(Schemas.obj(["op": Schemas.strEnum(["merge", "rename", "move", "create", "file"]), "id": s,
                                                            "into": s, "name": s, "under": s, "reason": s], required: ["op", "reason"]))],
                           required: ["ops"])
    }()

    public struct Output: Codable, Hashable, Sendable { public var ops: [TaxonomyOp] }

    /// The tree with minutes (28 days) and example titles per node, recent new leaves, and the last 30 corrections.
    public static func request(tree: CategoryTree, entries: [Entry], rules: CategoryRules, now: Date, calendar cal: Calendar) -> String {
        let since = now.addingTimeInterval(-28 * 86400)
        let mine = entries.filter { $0.source != .plan && $0.repeats == nil && $0.start >= since }
        var minutes: [CategoryID: Int] = [:], titles: [CategoryID: [String: Int]] = [:]
        for e in mine {
            minutes[e.category, default: 0] += e.minutes(now: now)
            titles[e.category, default: [:]][e.title, default: 0] += 1
        }
        var l = ["Tree (id name · minutes in 28 days · example titles):"]
        func walk(_ parent: CategoryID?, _ depth: Int) {
            for n in tree.children(parent).sorted(by: { $0.name < $1.name }) {
                var line = String(repeating: "  ", count: depth) + "\(n.id) \(n.name)"
                if n.yours { line += " [yours]" } else if seedIds.contains(n.id) { line += " [fixed]" }
                line += " · \(minutesLabel(minutes[n.id] ?? 0))"
                let ex = (titles[n.id] ?? [:]).sorted { $0.value > $1.value }.prefix(3).map { "\"\($0.key)\"" }
                if !ex.isEmpty { line += " · " + ex.joined(separator: ", ") }
                l.append(line)
                walk(n.id, depth + 1)
            }
        }
        walk(nil, 0)
        let fresh = Set(mine.filter { $0.createdAt > now.addingTimeInterval(-7 * 86400) }.map(\.category))
            .filter { !seedIds.contains($0) }.map { tree.pathText($0) }.sorted()
        if !fresh.isEmpty { l.append("Used for the first time this week: " + fresh.joined(separator: "; ")) }
        let other = Dictionary(grouping: mine.filter { $0.category == CategoryTree.unlabelled }, by: \.title).mapValues(\.count)
            .sorted { $0.value > $1.value }.prefix(15).map { "\"\($0.key)\" ×\($0.value)" }
        if !other.isEmpty { l.append("In Other (file them if they fit somewhere): " + other.joined(separator: ", ")) }
        // v1.7.6: every recent title and where it's filed, so misfiled ones get moved, not only what's in Other.
        let corrected = Set(rules.learned.filter(\.value.byYou).keys)
        var seenTitles = Set<String>()
        let recent = mine.filter { $0.createdAt > now.addingTimeInterval(-7 * 86400) && !$0.filedByYou && $0.source == .you }
            .sorted { $0.start > $1.start }
            .filter { !corrected.contains(CategoryRules.key($0.title)) && seenTitles.insert(CategoryRules.key($0.title)).inserted }
            .prefix(40).map { "\"\($0.title)\" → \(tree.pathText($0.category))" }
        if !recent.isEmpty { l.append("Recent titles and where they're filed: " + recent.joined(separator: "; ")) }
        if !rules.corrections.isEmpty {
            l.append("The student's corrections (keep them true): " + rules.corrections.suffix(30).map {
                "\"\($0.title)\" → \(tree.pathText($0.to))"
            }.joined(separator: "; "))
        }
        return l.joined(separator: "\n")
    }

    /// Applies what passes the rules (≤12, nothing of yours, no seed node moved or merged away, no correction undone,
    /// depth ≤3, no time lost). Returns the run (nil if nothing applied) and why the rest were refused.
    public static func apply(_ ops: [TaxonomyOp], tree: inout CategoryTree, entries: inout [Entry], rules: inout CategoryRules,
                             now: Date) -> (run: TaxonomyRun?, refused: [String]) {
        let before = tree, rulesBefore = rules
        var a = Applying(tree: tree, entries: entries, rules: rules, now: now)
        var refused: [String] = []
        for raw in ops.prefix(maxOps) {
            var op = raw
            if !["create"].contains(op.op) { op.id = resolve(op.id, in: a.tree) ?? op.id }
            op.into = resolve(op.into, in: a.tree) ?? op.into
            op.under = resolve(op.under, in: a.tree) ?? op.under
            if let why = a.apply(op) { refused.append(why) }
        }
        tree = a.tree
        entries = a.entries
        rules = a.rules
        if ops.count > maxOps { refused.append("\(ops.count - maxOps) over the limit of \(maxOps)") }
        guard !a.lines.isEmpty else { tree = before; return (nil, refused) }
        var run = TaxonomyRun(at: now, lines: a.lines, treeBefore: before, remapped: a.remapped)
        run.treeAfter = tree
        run.rulesBefore = rulesBefore
        run.merged = a.merged
        return (run, refused)
    }

    /// One run's ops applied in turn; each returns why it was refused, if it was.
    struct Applying {
        var tree: CategoryTree
        var entries: [Entry]
        var rules: CategoryRules
        let now: Date
        let corrected: Set<CategoryID>
        var remapped: [UUID: CategoryID] = [:], merged: [CategoryID: CategoryID] = [:]
        var lines: [String] = []

        init(tree: CategoryTree, entries: [Entry], rules: CategoryRules, now: Date) {
            self.tree = tree
            self.entries = entries
            self.rules = rules
            self.now = now
            corrected = Set(rules.learned.values.filter(\.byYou).map(\.category))
        }

        func protectedNode(_ id: CategoryID) -> String? {
            guard let n = tree.node(id) else { return "no node \(id)" }
            if n.yours { return "\(n.name) is yours" }
            if seedIds.contains(id) { return "\(n.name) is fixed" }
            if corrected.contains(id) { return "a correction of yours points at \(n.name)" }
            return nil
        }

        mutating func apply(_ op: TaxonomyOp) -> String? {
            switch op.op {
            case "merge": return merge(op)
            case "rename": return rename(op)
            case "move": return move(op)
            case "create": return create(op)
            case "file": return file(op)
            default: return "unknown op \(op.op)"
            }
        }

        mutating func merge(_ op: TaxonomyOp) -> String? {
            guard let from = op.id, let into = op.into, tree.node(into) != nil, from != into else { return "merge: bad ids" }
            if let why = protectedNode(from) { return "merge: \(why)" }
            if tree.nodes.contains(where: { $0.yours && tree.isUnder($0.id, from) }) {
                return "merge: this branch contains categories you named"
            }
            if tree.isUnder(into, from) { return "merge: into its own child" }
            if entries.contains(where: { $0.filedByYou && tree.isUnder($0.category, from) }) {
                return "merge: you filed time under \(tree.node(from)!.name)"
            }
            let name = tree.node(from)!.name
            for i in entries.indices where entries[i].category == from {
                if remapped[entries[i].id] == nil { remapped[entries[i].id] = from }
                entries[i].category = into
            }
            rules.remap(from, to: into)
            for (k, v) in merged where v == from { merged[k] = into }
            merged[from] = into
            tree.retire(from, into: into)
            lines.append("Merged \(name) into \(tree.pathText(into))")
            return nil
        }

        mutating func rename(_ op: TaxonomyOp) -> String? {
            guard let id = op.id, let name = op.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return "rename: bad" }
            if let n = tree.node(id), n.yours { return "rename: \(n.name) is yours" }
            if seedIds.contains(id) { return "rename: fixed" }
            guard let i = tree.nodes.firstIndex(where: { $0.id == id }) else { return "rename: no node" }
            let old = tree.nodes[i].name
            tree.nodes[i].name = name
            lines.append("Renamed \(old) to \(name)")
            return nil
        }

        mutating func move(_ op: TaxonomyOp) -> String? {
            guard let id = op.id, let under = op.under, tree.node(under) != nil else { return "move: bad ids" }
            if let why = protectedNode(id) { return "move: \(why)" }
            if tree.isUnder(under, id) { return "move: under itself" }
            let height = 1 + (tree.nodes.contains { $0.parentId == id } ? 1 : 0)
            guard tree.depth(under) + height <= CategoryTree.maxDepth else { return "move: too deep" }
            guard let i = tree.nodes.firstIndex(where: { $0.id == id }) else { return nil }
            tree.nodes[i].parentId = under
            if let p = tree.node(under) { tree.nodes[i].group = p.group }
            lines.append("Moved \(tree.nodes[i].name) under \(tree.pathText(under))")
            return nil
        }

        mutating func create(_ op: TaxonomyOp) -> String? {
            guard let name = op.name, let made = tree.add(name, under: op.under) else { return "create: bad" }
            lines.append("Made \(tree.pathText(made.id))")
            return nil
        }

        mutating func file(_ op: TaxonomyOp) -> String? {
            guard let title = op.name, let into = op.into, tree.node(into) != nil else { return "file: bad" }
            let key = CategoryRules.key(title)
            if rules.learned[key]?.byYou == true || entries.contains(where: {
                CategoryRules.key($0.title) == key && tree.node($0.category)?.yours == true
            }) { return "file: you filed \(title)" }
            var moved = 0
            for i in entries.indices where CategoryRules.key(entries[i].title) == key && !entries[i].filedByYou
                && entries[i].source != .plan && entries[i].category != into {
                if remapped[entries[i].id] == nil { remapped[entries[i].id] = entries[i].category }
                entries[i].category = into
                moved += 1
            }
            rules.learn(title, into, byYou: false, at: now)
            lines.append("Filed \(title) under \(tree.pathText(into))" + (moved > 0 ? " (\(moved))" : ""))
            return nil
        }
    }

    /// Puts the tree, the moved entries and the run's filings back (entries you've moved since keep your choice;
    /// categories made since stay). Returns categories that are gone and where their time goes (`CategoryRetire`).
    @discardableResult
    public static func revert(_ run: TaxonomyRun, tree: inout CategoryTree, entries: inout [Entry],
                              rules: inout CategoryRules) -> [CategoryID: CategoryID] {
        let current = tree
        var restored = run.treeBefore
        let known = Set(run.treeBefore.nodes.map(\.id)).union((run.treeAfter ?? run.treeBefore).nodes.map(\.id))
        for n in current.nodes {
            if let i = restored.nodes.firstIndex(where: { $0.id == n.id }) {
                if n.yours && run.treeAfter?.node(n.id) != n { restored.nodes[i] = n }
            } else if !known.contains(n.id) || (run.treeAfter == nil && n.yours) {
                restored.nodes.append(n)
            }
        }
        for i in restored.nodes.indices {
            if let p = restored.nodes[i].parentId, restored.node(p) == nil { restored.nodes[i].parentId = CategoryTree.free }
        }
        var gone: [CategoryID: CategoryID] = [:]
        for n in current.nodes where restored.node(n.id) == nil {
            gone[n.id] = current.path(n.id).reversed().dropFirst().first { restored.node($0.id) != nil }?.id ?? CategoryTree.unlabelled
        }
        tree = restored
        for i in entries.indices {
            if let old = run.remapped[entries[i].id], !entries[i].filedByYou, tree.node(old) != nil || old == CategoryTree.unlabelled {
                entries[i].category = old
            } else if let to = gone[entries[i].category] {
                entries[i].category = to
            }
        }
        if let before = run.rulesBefore {
            for (k, r) in rules.learned where !r.byYou && before.learned[k] != r { rules.learned[k] = before.learned[k] }
        }
        for (from, to) in gone { rules.remap(from, to: to) }
        return gone
    }
}
