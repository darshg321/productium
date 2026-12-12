import Foundation

// v1.2 D2 / v1.3 A: the activity grid. A seed set of templates ships with the app (onboarding unticks the ones that
// don't apply); starting something new by text adds a tile; the AI keeps the grid tidy (A4). Tiles are ranked by how
// likely they are now (time of day on this kind of day, place, what just ended; recency-weighted) from the log; one
// used once but not for 21 days drops to More; one a task or a planned habit covers today is hidden.
// D7: something done on most days at a similar time becomes a habit the planner gives a slot.

public enum QuickStartOrigin: String, Codable, Sendable {
    case template, you, ai
}

public struct QuickStart: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var category: CategoryID
    public var topics: [String]
    public var createdAt: Date
    /// Hidden (long press → Hide, unticked in onboarding, or the AI's tidy-up). It isn't made again from the same title.
    public var removed: Bool
    public var origin: QuickStartOrigin
    public var symbol: String?
    /// A pinned tile keeps its slot in the grid (0-based).
    public var pin: Int?
    /// You renamed or recategorised it: the AI leaves it alone.
    public var edited: Bool
    /// v2.0 §5.3: the goal this activity's time counts toward (its weekly target and its level).
    public var goalId: UUID?
    /// Other titles that start it (kept when the AI merges "Lunch" into "Eating").
    public var aliases: [String]

    public init(id: UUID = UUID(), title: String, category: CategoryID, topics: [String] = [], createdAt: Date, removed: Bool = false,
                origin: QuickStartOrigin = .you, symbol: String? = nil, pin: Int? = nil, edited: Bool = false, aliases: [String] = [],
                goalId: UUID? = nil) {
        self.goalId = goalId
        self.id = id
        self.title = title
        self.category = category
        self.topics = topics
        self.createdAt = createdAt
        self.removed = removed
        self.origin = origin
        self.symbol = symbol
        self.pin = pin
        self.edited = edited
        self.aliases = aliases
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        category = c.lenient(.category, CategoryTree.unlabelled)
        topics = c.lenient(.topics, [])
        createdAt = c.lenient(.createdAt, Date(timeIntervalSince1970: 0))
        removed = c.lenient(.removed, false)
        origin = c.lenient(.origin, .you)
        symbol = c.lenient(.symbol, nil)
        pin = c.lenient(.pin, nil)
        edited = c.lenient(.edited, false)
        aliases = c.lenient(.aliases, [])
        goalId = c.lenient(.goalId, nil)
    }

    enum CodingKeys: String, CodingKey { case id, title, category, topics, createdAt, removed, origin, symbol, pin, edited, aliases, goalId }

    public var key: String { CategoryRules.key(title) }
    /// Every title key that counts as this tile.
    public var keys: Set<String> { Set([key] + aliases.map(CategoryRules.key)) }
    /// v1.8: the same, however each name is worded (`ActivityIdentity`).
    public var identities: Set<String> { Set(([title] + aliases).map(ActivityIdentity.key)) }
    public var isPinned: Bool { pin != nil }
}

/// A1: the tiles a fresh install starts with, in their tie-break order.
public struct QuickStartTemplate: Hashable, Sendable {
    public var title: String
    public var category: CategoryID
    public var symbol: String
    public var topics: [String]

    public var aliases: [String]

    public init(_ title: String, _ category: CategoryID, _ symbol: String, topics: [String] = [], aliases: [String] = []) {
        self.title = title
        self.category = category
        self.symbol = symbol
        self.topics = topics
        self.aliases = aliases
    }

    /// v1.5: one button per distinction worth comparing. Ways of getting somewhere are all Commute; study splits by
    /// subject (`QuickStarts.seedSubjects`), with Studying for the rest.
    public static let all: [QuickStartTemplate] = [
        .init("Food", CategoryTree.meals, "fork.knife", topics: ["Breakfast", "Lunch", "Dinner", "Snack"],
              aliases: ["Eating", "Cooking", "Making food", "Preparing food"]),
        .init("Commute", CategoryTree.travel, "figure.walk", topics: ["To school", "Home"],
              aliases: ["Walking", "Walk", "Transport", "Bus", "Driving", "Biking"]),
        .init("Getting ready", CategoryTree.gettingReady, "tshirt"),
        .init("Shower", "essentials.shower", "shower"),
        .init("Studying", CategoryTree.studying, "book", aliases: ["Homework", "Study"]),
        .init("Reading", CategoryTree.studying, "book.closed"),
        .init("Practice", CategoryTree.extracurricular, "music.note", topics: ["Instrument", "Sport"]),
        .init("Exercise", CategoryTree.extracurricular, "figure.run"),
        .init("Chores", CategoryTree.essentials, "house"),
        .init("Errands", CategoryTree.essentials, "bag"),
        .init("Hanging out", CategoryTree.free, "person.2"),
        .init("Gaming", CategoryTree.free, "gamecontroller"),
        .init("Social media", CategoryTree.scrolling, "iphone"),
        .init("Video / TV", CategoryTree.unproductive, "play.rectangle"),
        .init("Phone call", CategoryTree.free, "phone"),
        .init("Nap", CategoryTree.sleep, "bed.double"),
        .init("Wind down", CategoryTree.windDown, "moon.haze"),
    ]

    static let order: [String: Int] = Dictionary(all.enumerated().map { (CategoryRules.key($1.title), $0) }, uniquingKeysWith: min)
}

public struct QuickStarts: Codable, Hashable, Sendable {
    public var buttons: [QuickStart] = []
    /// v1.8: merges you chose in Settings, newest last, so each can be undone.
    public var merges: [ActivityMerge]?
    /// v1.8: pairs you said are different activities ("a|b" identity keys), never suggested again.
    public var keptApart: [String]?
    public init() {}

    public static let unusedDays = 21
    /// A2: tiles visible on Home before "More".
    public static let gridSize = 12
    /// Live Activity buttons and gap answers.
    public static let topSize = 3
    public static let halfLifeDays = 21.0

    public var live: [QuickStart] { buttons.filter { !$0.removed } }

    /// The tile a title starts: a live one by name, then one it was merged into, then a hidden one.
    public func button(for title: String) -> QuickStart? { index(for: title).map { buttons[$0] } }

    func index(for title: String) -> Int? {
        let k = CategoryRules.key(title), id = ActivityIdentity.key(title)
        return buttons.firstIndex { !$0.removed && $0.key == k } ?? buttons.firstIndex { !$0.removed && $0.keys.contains(k) }
            ?? buttons.firstIndex { !$0.removed && $0.identities.contains(id) }
            ?? buttons.firstIndex { $0.key == k }
    }

    /// A1: adds the templates that aren't there yet (by title), hidden ones staying hidden.
    public mutating func seedTemplates(at: Date, skip: Set<String> = []) {
        for t in QuickStartTemplate.all where button(for: t.title) == nil {
            buttons.append(QuickStart(title: t.title, category: t.category, topics: t.topics, createdAt: at,
                                      removed: skip.contains(CategoryRules.key(t.title)), origin: .template, symbol: t.symbol,
                                      aliases: t.aliases))
        }
    }

    /// v1.5: study time per subject. Each class subject (School › Math) gets Work › Studying › Math and a "Math study"
    /// button, once. Returns the buttons added.
    @discardableResult
    public mutating func seedSubjects(tree: inout CategoryTree, at: Date) -> [QuickStart] {
        var added: [QuickStart] = []
        for subject in tree.children(CategoryTree.school) {
            let title = "\(subject.name) study"
            guard button(for: title) == nil, let node = tree.find(subject.name, under: CategoryTree.studying)
                    ?? tree.add(subject.name, under: CategoryTree.studying) else { continue }
            let b = QuickStart(title: title, category: node.id, topics: [subject.name.lowercased()], createdAt: at, origin: .template,
                               symbol: "book")
            buttons.append(b)
            added.append(b)
        }
        return added
    }

    /// Something was started (by text, a notification, Siri). Tasks don't get buttons: their row has Start.
    @discardableResult
    public mutating func noteStart(_ e: Entry, at: Date) -> QuickStart? {
        guard e.taskId == nil, e.source == .you, !QuickParse.endsInTimeWord(e.title) else { return nil }
        let k = CategoryRules.key(e.title)
        guard !k.isEmpty else { return nil }
        if let i = index(for: e.title) {
            if buttons[i].removed { return nil }
            if buttons[i].key == k, !buttons[i].edited {
                buttons[i].category = e.category
                if !e.topics.isEmpty { buttons[i].topics = e.topics }
            }
            return buttons[i]
        }
        let b = QuickStart(title: e.title, category: e.category, topics: e.topics, createdAt: at)
        buttons.append(b)
        return b
    }

    public mutating func suggestFromLog(_ entries: [Entry], now: Date) {
        let since = now.addingTimeInterval(-7 * 86_400)
        let recent = entries.filter { $0.source == .you && $0.repeats == nil && $0.taskId == nil && $0.start >= since
            && ($0.end ?? .distantFuture) <= now && $0.createdAt >= $0.start.addingTimeInterval(-60)
            && !$0.marks.values.contains(.skipped) && $0.minutes(now: now) >= 3 }
        for group in Dictionary(grouping: recent, by: { ActivityIdentity.key($0.title) }).sorted(by: { $0.key < $1.key })
            where group.value.count >= 3 {
            guard let entry = group.value.max(by: { $0.start < $1.start }), button(for: entry.title) == nil else { continue }
            noteStart(entry, at: now)
        }
    }

    /// v1.6 A4: a button you made from a task's name ("Reading frankenstein") goes once that task is closed and no
    /// open task has the name. Ones you edited stay. Returns how many were hidden.
    @discardableResult
    public mutating func hideFinishedTaskButtons(items: [WorkItem]) -> Int {
        let closed = items.filter { !$0.isOpen }.map { var t = $0; t.state = .open; return t }
        var n = 0
        for i in buttons.indices where buttons[i].origin == .you && !buttons[i].removed && !buttons[i].edited
            && TaskMatch.task(for: buttons[i].title, in: closed) != nil && TaskMatch.task(for: buttons[i].title, in: items) == nil {
            buttons[i].removed = true
            buttons[i].pin = nil
            n += 1
        }
        return n
    }

    public mutating func remove(_ id: UUID) {
        if let i = buttons.firstIndex(where: { $0.id == id }) { buttons[i].removed = true; buttons[i].pin = nil }
    }

    public mutating func unhide(_ id: UUID) {
        if let i = buttons.firstIndex(where: { $0.id == id }) { buttons[i].removed = false }
    }

    /// v2.0: renaming a tile to what another live one is called (in any wording) merges the two instead of making a twin.
    public mutating func rename(_ id: UUID, to title: String, at: Date = Date()) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let i = buttons.firstIndex(where: { $0.id == id }), buttons[i].title != t else { return }
        let identity = ActivityIdentity.key(t)
        if let twin = buttons.first(where: { !$0.removed && $0.id != id && $0.identities.contains(identity) }) {
            _ = ActivityIdentity.merge(id, into: twin.id, in: &self, at: at)
            return
        }
        buttons[i].title = t
        buttons[i].edited = true
    }

    public mutating func recategorise(_ id: UUID, to category: CategoryID) {
        if let i = buttons.firstIndex(where: { $0.id == id }), buttons[i].category != category {
            buttons[i].category = category
            buttons[i].edited = true
        }
    }

    /// Pins a tile to `slot`, or the next free slot after it if that one is taken (nil unpins).
    public mutating func pin(_ id: UUID, at slot: Int?) {
        guard let i = buttons.firstIndex(where: { $0.id == id }) else { return }
        buttons[i].pin = nil
        guard var s = slot else { return }
        let taken = Set(buttons.compactMap(\.pin))
        while taken.contains(s) { s += 1 }
        buttons[i].pin = s
        buttons[i].edited = true
    }

    public struct Ranked: Hashable, Sendable {
        public var row: [QuickStart]
        public var more: [QuickStart]
        public var top: [QuickStart] { Array(row.filter { !$0.isPinned }.prefix(QuickStarts.topSize)) }
    }

    /// When each tile was last started (over the entries given).
    public func lastUse(_ entries: [Entry]) -> [UUID: Date] {
        var byKey: [String: Date] = [:]
        for e in entries where e.repeats == nil && e.source != .plan {
            let k = ActivityIdentity.key(e.title)
            byKey[k] = max(byKey[k] ?? .distantPast, e.start)
        }
        var out: [UUID: Date] = [:]
        for b in buttons { if let d = b.identities.compactMap({ byKey[$0] }).max() { out[b.id] = d } }
        return out
    }

    /// A3: ranked for `now`: `size` tiles (pinned ones in their slots), the rest in More. Each past start counts by how close
    /// its time of day is (σ 45 min), whether it was on the same kind of day (school / free, labels) and weekday, here,
    /// and right after what just ended, halving every 3 weeks. Ties fall back to the template order.
    public func ranked(entries: [Entry], now: Date, place: UUID? = nil, covered: Set<String> = [], book: DayRuleBook = DayRuleBook(),
                       schoolDays: Set<Int> = [2, 3, 4, 5, 6], size: Int = QuickStarts.gridSize, calendar cal: Calendar) -> Ranked {
        let live = buttons.filter { !$0.removed && ($0.edited || $0.keys.isDisjoint(with: covered)) }
        guard !live.isEmpty else { return Ranked(row: [], more: []) }
        let from = cal.date(byAdding: .day, value: -84, to: cal.startOfDay(for: now)) ?? now
        let past = entries.filter { $0.repeats == nil && $0.source != .plan && $0.start >= from && $0.start < now }
        let scorer = TileScorer(past: past, now: now, place: place, kinds: DayKinds(book: book, schoolDays: schoolDays, calendar: cal))
        let order = { (b: QuickStart) in QuickStartTemplate.order[b.key] ?? Int.max }
        let scored = live.map { ($0, scorer.score($0)) }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if order($0.0) != order($1.0) { return order($0.0) < order($1.0) }
            return $0.0.title < $1.0.title
        }
        let lastUse = lastUse(past)
        let row = Self.fill(size: size, pinned: live.filter(\.isPinned), by: scored.map(\.0)) { Self.isStale($0, lastUse: lastUse, now: now) }
        let used = Set(row.map(\.id))
        let more = scored.map(\.0).filter { !used.contains($0.id) }.sorted { $0.title < $1.title }
        return Ranked(row: row, more: more)
    }

    /// Pinned tiles in their slots, then the best-scored ones that aren't stale in the slots left.
    static func fill(size: Int, pinned: [QuickStart], by scored: [QuickStart], stale: (QuickStart) -> Bool) -> [QuickStart] {
        var slots = [QuickStart?](repeating: nil, count: size)
        for b in pinned { if let p = b.pin, p < size, slots[p] == nil { slots[p] = b } }
        var used = Set(slots.compactMap { $0?.id })
        var queue = scored.filter { !stale($0) && !used.contains($0.id) }[...]
        for i in slots.indices where slots[i] == nil {
            guard let b = queue.popFirst() else { break }
            slots[i] = b
            used.insert(b.id)
        }
        return slots.compactMap { $0 }
    }

    /// Not started in `unusedDays` (templates only once they've been used).
    static func isStale(_ b: QuickStart, lastUse: [UUID: Date], now: Date) -> Bool {
        guard b.origin != .template || lastUse[b.id] != nil else { return false }
        let last = max(lastUse[b.id] ?? .distantPast, b.createdAt)
        return now.timeIntervalSince(last) > Double(unusedDays) * 86400
    }

    /// The kind of day a date is ("school", "free+exam"), cached per day.
    final class DayKinds {
        let book: DayRuleBook
        let schoolDays: Set<Int>
        let cal: Calendar
        var kinds: [String: String] = [:]

        init(book: DayRuleBook, schoolDays: Set<Int>, calendar: Calendar) {
            self.book = book
            self.schoolDays = schoolDays
            cal = calendar
        }

        func kind(_ d: Date) -> String {
            let k = DayKeys.key(d, cal)
            if let s = kinds[k] { return s }
            let labels = book.labels.filter { $0.value.contains(k) }.map(\.key).sorted()
            let school = schoolDays.contains(cal.component(.weekday, from: d)) && !labels.contains("no-school")
            let s = ([school ? "school" : "free"] + labels.filter { $0 != "no-school" }).joined(separator: "+")
            kinds[k] = s
            return s
        }
    }

    /// A tile's score now from its past starts (see `ranked`).
    struct TileScorer {
        let now: Date
        let place: UUID?
        let kinds: DayKinds
        let byKey: [String: [Entry]]
        let hourNow: Double
        let weekday: Int
        let kindNow: String
        /// What usually follows what was just finished (in the last 30 minutes).
        let follows: [String: Int]

        init(past: [Entry], now: Date, place: UUID?, kinds: DayKinds) {
            let cal = kinds.cal
            self.now = now
            self.place = place
            self.kinds = kinds
            byKey = Dictionary(grouping: past, by: { ActivityIdentity.key($0.title) })
            hourNow = Double(cal.component(.hour, from: now)) + Double(cal.component(.minute, from: now)) / 60
            weekday = cal.component(.weekday, from: now)
            kindNow = kinds.kind(now)
            follows = Self.follows(past, now: now)
        }

        static func follows(_ past: [Entry], now: Date) -> [String: Int] {
            let justDone = past.filter { ($0.end ?? now) <= now && ($0.end ?? now) > now.addingTimeInterval(-30 * 60) }
                .max { ($0.end ?? now) < ($1.end ?? now) }
            var follows: [String: Int] = [:]
            guard let j = justDone else { return follows }
            let jk = ActivityIdentity.key(j.title)
            let sorted = past.sorted { $0.start < $1.start }
            for (a, b) in zip(sorted, sorted.dropFirst()) where ActivityIdentity.key(a.title) == jk
                && b.start.timeIntervalSince(a.end ?? a.start) < 45 * 60 {
                follows[ActivityIdentity.key(b.title), default: 0] += 1
            }
            return follows
        }

        func score(_ b: QuickStart) -> Double {
            let cal = kinds.cal
            var s = 0.0
            for e in b.identities.flatMap({ byKey[$0] ?? [] }) {
                let h = Double(cal.component(.hour, from: e.start)) + Double(cal.component(.minute, from: e.start)) / 60
                var d = abs(h - hourNow)
                d = min(d, 24 - d)
                var w = exp(-(d * d) / (2 * 0.75 * 0.75))
                if kinds.kind(e.start) != kindNow { w *= 0.25 }
                if cal.component(.weekday, from: e.start) == weekday { w *= 1.2 }
                if let p = place, e.placeId == p { w *= 2 }
                w *= pow(0.5, now.timeIntervalSince(e.start) / 86400 / QuickStarts.halfLifeDays)
                s += w
            }
            s += Double(b.identities.reduce(0) { $0 + (follows[$1] ?? 0) }) * 0.8
            // A brand-new tile of your own gets a little room so it can be found.
            if b.origin != .template, now.timeIntervalSince(b.createdAt) < 2 * 86400 { s += 0.3 }
            return s
        }
    }

    /// Title keys a task or a planned habit covers today: their buttons hide (the task row's Start is the way in).
    public static func covered(today day: Date, items: [WorkItem], planned: [Entry], calendar cal: Calendar) -> Set<String> {
        var out = Set<String>()
        for e in planned where cal.isDate(e.start, inSameDayAs: day) {
            if let t = e.taskId, let item = items.first(where: { $0.id == t }), item.isOpen { out.insert(CategoryRules.key(item.title)) }
            if e.taskId == nil, e.source == .plan, e.note == Habits.note { out.insert(CategoryRules.key(e.title)) }
        }
        for t in items where t.isOpen && cal.isDate(t.due, inSameDayAs: day) { out.insert(CategoryRules.key(t.title)) }
        return out
    }
}

/// D7: something you do on most days at a similar time. The planner gives it a slot, so it doesn't collide with study.
public struct Habit: Codable, Hashable, Sendable {
    public var title: String
    public var category: CategoryID
    /// The usual start (median), and the usual length.
    public var start: TimeOfDay
    public var minutes: Int
    public var days: Int

    public var key: String { CategoryRules.key(title) }
}

public enum Habits {
    /// Plan entries a habit made carry this note, so the button they cover can hide.
    public static let note = "Your usual time"
    static let window = 7, needed = 4, spread = 45

    /// Activities on ≥4 of the last 7 days, starting within ±45 minutes of their median. Timetable, calendar, sleep,
    /// school and tasks aren't habits (they're already planned); neither is anything you made a series for. v1.7.6: only
    /// productive time is planned this way (free time and scrolling never are).
    public static func detect(_ entries: [Entry], tree: CategoryTree, now: Date, calendar cal: Calendar) -> [Habit] {
        let today = cal.startOfDay(for: now)
        guard let from = cal.date(byAdding: .day, value: -window, to: today) else { return [] }
        let own = entries.filter { $0.repeats != nil && $0.source == .you }.map { ActivityIdentity.key($0.title) }
        let past = entries.filter {
            $0.repeats == nil && ($0.source == .you || $0.source == .sensor) && $0.taskId == nil && $0.start >= from && $0.start < today
                && $0.end != nil && !tree.isUnder($0.category, CategoryTree.sleep) && !tree.isUnder($0.category, CategoryTree.school)
                && tree.group($0.category) == .productive
        }
        var out: [Habit] = []
        for (k, es) in Dictionary(grouping: past, by: { ActivityIdentity.key($0.title) }) where !own.contains(k) {
            // One per day: the first of the day.
            let firsts = Dictionary(grouping: es, by: { cal.startOfDay(for: $0.start) }).compactMap { $0.value.min { $0.start < $1.start } }
            guard firsts.count >= needed else { continue }
            let mins = firsts.map { cal.component(.hour, from: $0.start) * 60 + cal.component(.minute, from: $0.start) }
            guard let median = mins.median else { continue }
            let near = firsts.filter { e in
                let m = cal.component(.hour, from: e.start) * 60 + cal.component(.minute, from: e.start)
                return abs(m - median) <= spread
            }
            guard near.count >= needed else { continue }
            let lengths = near.map { $0.minutes() }
            let latest = near.max { $0.start < $1.start }!
            out.append(Habit(title: latest.title, category: latest.category, start: TimeOfDay(minutes: median),
                             minutes: max(5, lengths.median ?? 0), days: near.count))
        }
        return out.sorted { $0.start < $1.start }
    }
}
