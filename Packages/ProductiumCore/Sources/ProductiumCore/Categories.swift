import Foundation

// v1.2 Part C: the category tree every Entry is filed into. Two or three levels; the AI grows it from the seed.
// Ids are opaque and stable (renames and moves keep them), so entries never need re-filing when the tree is tidied.
// Topics (Entry.topics) cut across the tree: "math class" and "studying for the math test" share topic `math`.

public enum CategoryGroup: String, Codable, CaseIterable, Sendable {
    case productive, essential, rest, unproductive
}

public struct CategoryNode: Codable, Hashable, Identifiable, Sendable {
    public var id: CategoryID
    public var name: String
    public var parentId: CategoryID?
    public var symbol: String
    /// A `Palette` colour name.
    public var colour: String
    public var group: CategoryGroup
    /// Created or named by you: the taxonomy pass never renames, moves or merges it.
    public var yours: Bool

    public init(id: CategoryID, name: String, parentId: CategoryID? = nil, symbol: String, colour: String,
                group: CategoryGroup, yours: Bool = false) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.symbol = symbol
        self.colour = colour
        self.group = group
        self.yours = yours
    }
}

public struct CategoryTree: Codable, Hashable, Sendable {
    public static let maxDepth = 3

    // Seed ids code refers to. Everything else is created by the AI or you.
    public static let sleep: CategoryID = "sleep"
    public static let school: CategoryID = "school"
    public static let work: CategoryID = "work"
    public static let studying: CategoryID = "work.studying"
    public static let extracurricular: CategoryID = "work.extracurricular"
    public static let essentials: CategoryID = "essentials"
    public static let gettingReady: CategoryID = "essentials.ready"
    public static let meals: CategoryID = "essentials.meals"
    public static let windDown: CategoryID = "essentials.winddown"
    public static let travel: CategoryID = "travel"
    public static let free: CategoryID = "free"
    public static let unproductive: CategoryID = "unproductive"
    public static let scrolling: CategoryID = "unproductive.scrolling"
    /// v1.3: a gap under 5 minutes between two things (`TimeLog.past`).
    public static let transition: CategoryID = "essentials.transition"
    /// v1.8: several short things after getting home (`TimeLog.mixedHome`).
    public static let homeTime: CategoryID = "essentials.hometime"
    /// v1.3: messaging apps from the "Opened an App" automation (Discord, Messages, WhatsApp…).
    public static let messaging: CategoryID = "free.messaging"
    public static let other: CategoryID = "other"
    /// Not a node: time nothing explains. Shown in the ring, never counted as free time.
    public static let untracked: CategoryID = "untracked"

    public var nodes: [CategoryNode]

    public init(nodes: [CategoryNode] = CategoryTree.seedNodes) { self.nodes = nodes }

    public static let seedNodes: [CategoryNode] = [
        CategoryNode(id: sleep, name: "Sleep", symbol: "moon.fill", colour: "indigo", group: .essential),
        CategoryNode(id: school, name: "School", symbol: "building.2", colour: "orange", group: .productive),
        CategoryNode(id: work, name: "Work", symbol: "pencil.line", colour: "blue", group: .productive),
        CategoryNode(id: studying, name: "Studying", parentId: work, symbol: "pencil.line", colour: "blue", group: .productive),
        CategoryNode(id: extracurricular, name: "Extracurricular", parentId: work, symbol: "figure.run", colour: "purple", group: .productive),
        CategoryNode(id: essentials, name: "Essentials", symbol: "checklist", colour: "green", group: .essential),
        CategoryNode(id: "essentials.shower", name: "Shower", parentId: essentials, symbol: "shower", colour: "teal", group: .essential),
        CategoryNode(id: meals, name: "Food", parentId: essentials, symbol: "fork.knife", colour: "green", group: .essential),
        CategoryNode(id: gettingReady, name: "Getting Ready", parentId: essentials, symbol: "tshirt", colour: "mint", group: .essential),
        CategoryNode(id: windDown, name: "Wind Down", parentId: essentials, symbol: "moon.haze", colour: "indigo", group: .essential),
        CategoryNode(id: transition, name: "Transition", parentId: essentials, symbol: "arrow.left.arrow.right", colour: "mint", group: .essential),
        CategoryNode(id: homeTime, name: "Mixed Home Time", parentId: essentials, symbol: "house", colour: "mint", group: .essential),
        CategoryNode(id: travel, name: "Travel", symbol: "figure.walk", colour: "brown", group: .essential),
        CategoryNode(id: free, name: "Free Time", symbol: "sun.max", colour: "yellow", group: .rest),
        CategoryNode(id: messaging, name: "Messaging", parentId: free, symbol: "message", colour: "green", group: .rest),
        CategoryNode(id: unproductive, name: "Unproductive", symbol: "hourglass", colour: "teal", group: .unproductive),
        CategoryNode(id: scrolling, name: "Scrolling", parentId: unproductive, symbol: "hourglass", colour: "pink", group: .unproductive),
        CategoryNode(id: other, name: "Other", symbol: "circle", colour: "cyan", group: .rest),
    ]

    public func node(_ id: CategoryID) -> CategoryNode? { nodes.first { $0.id == id } }

    /// Root first: [School, Math].
    public func path(_ id: CategoryID) -> [CategoryNode] {
        var out: [CategoryNode] = []
        var cur = node(id)
        while let n = cur, out.count <= Self.maxDepth {
            out.insert(n, at: 0)
            cur = n.parentId.flatMap(node)
        }
        return out
    }

    /// "School › Math". Untracked and unknown ids get a plain name.
    public func pathText(_ id: CategoryID) -> String {
        if id == Self.untracked { return "Untracked" }
        let p = path(id)
        return p.isEmpty ? id : p.map(\.name).joined(separator: " › ")
    }


    /// The node itself or anything below it.
    public func isUnder(_ id: CategoryID, _ ancestor: CategoryID) -> Bool { path(id).contains { $0.id == ancestor } }

    /// `isUnder` from ids alone, for code without a tree (a child's id starts with its parent's: "travel.walk").
    public static func idIsUnder(_ id: CategoryID, _ ancestor: CategoryID) -> Bool { id == ancestor || id.hasPrefix(ancestor + ".") }

    /// The root's id from an id alone, for code without a tree ("travel.walk" → "travel").
    public static func rootId(_ id: CategoryID) -> CategoryID { id.split(separator: ".").first.map(String.init) ?? id }

    public func children(_ id: CategoryID?) -> [CategoryNode] { nodes.filter { $0.parentId == id } }

    /// Every node depth-first, siblings by name: the order pickers and Settings list them in.
    public func ordered() -> [CategoryNode] {
        var out: [CategoryNode] = []
        func walk(_ p: CategoryID?) { for n in children(p).sorted(by: { $0.name < $1.name }) { out.append(n); walk(n.id) } }
        walk(nil)
        return out
    }

    /// Removes `id` from the tree; its children move under `into`. Callers remap what named it (`CategoryRetire`).
    public mutating func retire(_ id: CategoryID, into: CategoryID) {
        for i in nodes.indices where nodes[i].parentId == id {
            nodes[i].parentId = into
            nodes[i].group = node(into)?.group ?? nodes[i].group
        }
        nodes.removeAll { $0.id == id }
    }

    /// v1.6 B3 / v1.8: task work and tasks filed by code go where their purpose says (`purposeNode`). What you filed
    /// yourself stays. Returns how many moved.
    @discardableResult
    public mutating func refileStudy(entries: inout [Entry], items: inout [WorkItem]) -> Int {
        var n = 0
        for i in items.indices {
            guard let c = items[i].category else { continue }
            let to = purposeNode(for: c, item: items[i])
            if to != c { items[i].category = to; n += 1 }
        }
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in entries.indices where entries[i].taskId != nil && entries[i].repeats == nil && !entries[i].filedByYou {
            let to = purposeNode(for: entries[i].category, item: entries[i].taskId.flatMap { byId[$0] })
            if to != entries[i].category { entries[i].category = to; n += 1 }
        }
        return n
    }

    /// v1.8: a subject says what the work is about, not that it was studying. Tests, reading, practice and homework
    /// are Studying › subject; essays, projects and applications are Work › Projects; chores and errands ("ask my
    /// teacher") are Essentials. Only categories code chose (a class, Studying) move; anything else stays.
    public mutating func purposeNode(for id: CategoryID, item: WorkItem?) -> CategoryID {
        guard let item else { return studyNode(for: id) }
        let codeChosen = isUnder(id, Self.school) || isUnder(id, Self.studying)
        switch TaskPurpose(item) {
        case .study:
            return studyNode(for: id)
        case .project:
            guard codeChosen else { return id }
            return add("Projects", under: Self.work)?.id ?? Self.work
        case .errand:
            return codeChosen ? Self.essentials : id
        }
    }

    /// v1.6 B3: study time has one tree. A class's subject (School › Math) as the home of task work is
    /// Work › Studying › Math, made if it's missing; anything else is returned as it is.
    public mutating func studyNode(for id: CategoryID) -> CategoryID {
        guard id != Self.school, isUnder(id, Self.school), let subject = path(id).dropFirst().first else { return id }
        return (find(subject.name, under: Self.studying) ?? add(subject.name, under: Self.studying))?.id ?? Self.studying
    }

    /// The group of the node, inherited from the root when unset differently below.
    public func group(_ id: CategoryID) -> CategoryGroup? { node(id)?.group ?? path(id).first?.group }

    public func depth(_ id: CategoryID) -> Int { path(id).count }

    /// Finds a node by name under a parent (case and spacing insensitive), the way the box names categories.
    public func find(_ name: String, under parent: CategoryID? = nil) -> CategoryNode? {
        let k = name.plainKey
        return nodes.first { $0.name.plainKey == k && (parent == nil || $0.parentId == parent) }
    }

    public func resolve(_ path: String) -> CategoryNode? {
        if let node = node(path) { return node }
        let names = Self.pathNames(path)
        guard let first = names.first else { return nil }
        var current = node(first) ?? (first.plainKey == "free" ? node(Self.free) : nil) ?? find(first)
        for name in names.dropFirst() {
            guard let parent = current else { return nil }
            current = node(name).flatMap { $0.parentId == parent.id ? $0 : nil } ?? find(name, under: parent.id)
        }
        return current
    }

    static func pathNames(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: "›>/"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Adds a child (or returns the existing one with that name). Nil if the depth limit would be passed.
    @discardableResult
    public mutating func add(_ name: String, under parent: CategoryID?, yours: Bool = false) -> CategoryNode? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let hit = nodes.first(where: { $0.name.plainKey == name.plainKey && $0.parentId == parent }) { return hit }
        if let parent, node(parent) == nil || depth(parent) >= Self.maxDepth { return nil }
        let p = parent.flatMap(node)
        var id = (parent.map { $0 + "." } ?? "") + name.plainKey
        var n = 2
        while node(id) != nil { id = (parent.map { $0 + "." } ?? "") + name.plainKey + "\(n)"; n += 1 }
        let new = CategoryNode(id: id, name: name, parentId: parent, symbol: p?.symbol ?? "circle",
                               colour: p?.colour ?? "gray", group: p?.group ?? .rest, yours: yours)
        nodes.append(new)
        return new
    }

    /// The v1.1 eight-way category, for code that hasn't moved to the tree yet (the ring colours, `DayTotals`).
    public func legacy(_ id: CategoryID) -> TimeCategory {
        if id == Self.untracked { return .free }
        if isUnder(id, Self.sleep) { return .sleep }
        if isUnder(id, Self.school) { return .school }
        if isUnder(id, Self.extracurricular) { return .activities }
        if isUnder(id, Self.work) { return .study }
        if isUnder(id, Self.travel) { return .commute }
        if isUnder(id, Self.essentials) { return .routine }
        if isUnder(id, Self.unproductive) { return .screen }
        return .free
    }
}

/// v1.8: what a task's time is for, from its kind and (for errands) its first word. Only a chore or an unkinded task can be
/// an errand by its verb: "Book report" and "Text analysis" are schoolwork.
public enum TaskPurpose: Sendable {
    case study, project, errand

    static let errandVerbs: Set<String> = ["ask", "email", "tell", "talk", "message", "text", "call", "print", "buy", "pick",
                                           "drop", "return", "sign", "book", "hand"]

    public init(_ item: WorkItem) {
        let verb = CategoryRules.key(item.title).split(separator: " ").first.map { Self.errandVerbs.contains(String($0)) } ?? false
        if item.kind == .chore || (item.kind == .other && verb) {
            self = .errand
        } else if [.project, .essay, .application].contains(item.kind) {
            self = .project
        } else {
            self = .study
        }
    }
}

/// Categories that are gone (merged, removed, reverted away): everything that filed time under one files it under its
/// replacement, so no entry, task, button, goal or rule keeps a dead id.
public enum CategoryRetire {
    public static func remap(_ map: [CategoryID: CategoryID], entries: inout [Entry], items: inout [WorkItem],
                             quickStarts: inout QuickStarts, goals: inout [Goal], rules: inout CategoryRules) {
        guard !map.isEmpty else { return }
        for i in entries.indices { if let to = map[entries[i].category] { entries[i].category = to } }
        for i in items.indices { if let c = items[i].category, let to = map[c] { items[i].category = to } }
        for i in quickStarts.buttons.indices { if let to = map[quickStarts.buttons[i].category] { quickStarts.buttons[i].category = to } }
        for i in goals.indices { if case .category(let c) = goals[i].measure, let to = map[c] { goals[i].measure = .category(to) } }
        for (from, to) in map { rules.remap(from, to: to) }
    }
}

extension AppState {
    public mutating func remapCategories(_ map: [CategoryID: CategoryID]) {
        CategoryRetire.remap(map, entries: &entries, items: &items, quickStarts: &quickStarts, goals: &goals, rules: &categoryRules)
    }
}
