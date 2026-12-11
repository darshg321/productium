import Foundation

// v1.2 Part G: where the time went in a range (Review), computed from the log (`TimeLog.past`), so every screen agrees.

public struct RingSlice: Hashable, Identifiable, Sendable {
    /// A category id, a group's raw value, or `untracked`.
    public var id: String
    public var name: String
    public var group: CategoryGroup?
    public var minutes: Int
    /// The hatched part: forecast (or planned) minutes still to come in the range.
    public var forecast: Int
    /// The same range one period earlier (Review's "▲ 1h 20 vs last week").
    public var previous: Int?
    public var symbol: String
    public var colour: String

}

public struct RingModel: Hashable, Sendable {
    public var range: DateInterval
    /// Inner ring: groups (and Untracked).
    public var groups: [RingSlice]
    /// Outer ring: the level-2 categories (School › Math, Work › Studying, a root without children).
    public var categories: [RingSlice]
    /// Actual minutes per leaf, for drilling down.
    public var leaves: [CategoryID: Int]
    public var actualMinutes: Int
    public var forecastMinutes: Int
    public var untrackedMinutes: Int
    public var trackingGaps: Int

    /// Awake minutes so far that are accounted for (the ring's centre).
    public var trackedMinutes: Int { actualMinutes - untrackedMinutes }

    static func level2(_ id: CategoryID, _ tree: CategoryTree) -> CategoryID {
        if id == CategoryTree.untracked { return id }
        let p = tree.path(id)
        return p.count >= 2 ? p[1].id : (p.first?.id ?? id)
    }

    /// `forecast`: minutes per level-2 category for the part of the range after `now` (nil: what's planned).
    public static func make(entries: [Entry], tree: CategoryTree, range: DateInterval, now: Date, forecast: [CategoryID: Int]? = nil,
                            previous: DateInterval? = nil, book: DayRuleBook = DayRuleBook(), homeArrivals: [Date] = [],
                            calendar cal: Calendar) -> RingModel {
        let log = TimeLog.Input(entries: entries, book: book, homeArrivals: homeArrivals)
        let past = TimeLog.past(log, in: range, now: now, calendar: cal)
        var leaves = TimeLog.totals(past)
        var cats: [CategoryID: Int] = [:]
        for (c, m) in leaves { cats[level2(c, tree), default: 0] += m }
        var ahead: [CategoryID: Int] = forecast ?? [:]
        if forecast == nil, range.end > now {
            // The rest of the range as planned (everything ahead, resolved by rank; free time isn't planned).
            let rest = DateInterval(start: max(now, range.start), end: range.end)
            let occ = Days.expand(entries, in: rest, now: now, book: book, calendar: cal).filter { !$0.running }
            for s in TimeLog.resolve(occ, in: rest) where s.entry != nil { ahead[level2(s.category, tree), default: 0] += s.minutes }
        }
        var prev: [CategoryID: Int] = [:]
        if let p = previous {
            for (c, m) in TimeLog.totals(TimeLog.past(log, in: p, now: now, calendar: cal)) { prev[level2(c, tree), default: 0] += m }
        }
        func slice(_ id: CategoryID) -> RingSlice {
            let n = tree.node(id)
            return RingSlice(id: id, name: id == CategoryTree.untracked ? "Untracked" : (n?.name ?? id), group: tree.group(id),
                             minutes: cats[id] ?? 0, forecast: ahead[id] ?? 0, previous: previous == nil ? nil : (prev[id] ?? 0),
                             symbol: id == CategoryTree.untracked ? "questionmark" : (n?.symbol ?? "circle"),
                             colour: id == CategoryTree.untracked ? "gray" : (n?.colour ?? "gray"))
        }
        let ids = Set(cats.keys).union(ahead.keys).union(prev.keys)
        let catSlices = ids.map(slice).filter { $0.minutes > 0 || $0.forecast > 0 || ($0.previous ?? 0) > 0 }
            .sorted { ($0.group.map(order) ?? 9, -($0.minutes + $0.forecast)) < ($1.group.map(order) ?? 9, -($1.minutes + $1.forecast)) }
        var groups: [RingSlice] = []
        for g in CategoryGroup.allCases {
            let mine = catSlices.filter { $0.group == g && $0.id != CategoryTree.untracked }
            guard !mine.isEmpty else { continue }
            groups.append(RingSlice(id: g.rawValue, name: g.title, group: g, minutes: mine.reduce(0) { $0 + $1.minutes },
                                    forecast: mine.reduce(0) { $0 + $1.forecast },
                                    previous: previous == nil ? nil : mine.reduce(0) { $0 + ($1.previous ?? 0) },
                                    symbol: g.symbol, colour: g.colour))
        }
        if let u = catSlices.first(where: { $0.id == CategoryTree.untracked }) { groups.append(u) }
        leaves[CategoryTree.untracked] = nil
        let untracked = cats[CategoryTree.untracked] ?? 0
        return RingModel(range: range, groups: groups, categories: catSlices, leaves: leaves,
                         actualMinutes: past.reduce(0) { $0 + $1.minutes }, forecastMinutes: ahead.values.reduce(0, +),
                         untrackedMinutes: untracked, trackingGaps: Goals.gaps(past).count)
    }

    static func order(_ g: CategoryGroup) -> Int { CategoryGroup.allCases.firstIndex(of: g) ?? 9 }

}

extension CategoryGroup {
    public var title: String {
        switch self {
        case .productive: return "Productive"
        case .essential: return "Essentials"
        case .rest: return "Free Time"
        case .unproductive: return "Unproductive"
        }
    }
    public var symbol: String {
        switch self {
        case .productive: return "pencil.line"
        case .essential: return "checklist"
        case .rest: return "sun.max"
        case .unproductive: return "hourglass"
        }
    }
    public var colour: String {
        switch self {
        case .productive: return "blue"
        case .essential: return "green"
        case .rest: return "yellow"
        case .unproductive: return "pink"
        }
    }
}
