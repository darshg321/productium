import Foundation

// v2.1 §2: autopilot. Every stretch gets a draft from a sensor; you only confirm, in a batch. The confidence ladder
// (§2.1): what you said or started and fixed time are final; a strong sensor (≥ `strong`) is logged as `sensor` time
// with an "auto" mark; a weak one (≥ `weak`) is a draft, shown faded until the evening deck; nothing is a gap with a
// guess. Gaps under `betweenMinutes` between two known things are "between things": counted nowhere, never asked.

public enum Autopilot {
    public static let strong = 0.85, weak = 0.5
    /// App sessions from the phone's Shortcuts: a weak sensor (§2.1 rank 4).
    public static let appConfidence = 0.7
    public static let betweenMinutes = 20
    /// How a desk agent's entry's note starts (§3).
    public static let laptop = "laptop"

    /// A sensed entry waiting for the deck: weak, unanswered, and not covered by a rule you set for its title.
    public static func isDraft(_ e: Entry, rules: CategoryRules) -> Bool {
        guard e.source == .sensor, e.marks.isEmpty, !e.filedByYou, let c = e.confidence, c < strong else { return false }
        return !(rules.learned[CategoryRules.key(e.title)].map { $0.byYou && $0.category == e.category } ?? false)
    }

    /// An inference that can be a draft entry (its yes only adds time); others (a skip, a change) wait in the deck.
    public static func draftable(_ i: Inference) -> Bool {
        !i.proposal.isEmpty && i.proposal.allSatisfy { $0.noun == .entry && $0.verb == .add && $0.fields.title != nil }
    }

    /// Where a sensed entry's draft came from, for its card.
    public static func seenBy(_ e: Entry) -> String {
        if e.confidence == appConfidence { return "seen on the phone" }
        if e.note?.hasPrefix(laptop) == true { return "seen on the laptop" }
        return e.note.flatMap { $0.split(separator: ";").first.map(String.init) } ?? "sensed"
    }
}

/// v2.1 §2.5: one card of the evening deck: a draft to swipe right (right), left (fix: three answers + Other) or up
/// (not sure).
public struct DeckCard: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A weak sensed entry (its ref).
        case sensed(String)
        /// An inference waiting for a yes (its id).
        case inference(String)
        /// A gap, drafted from what you usually do.
        case gap
    }

    public var kind: Kind
    public var start: Date
    public var end: Date
    /// The draft: what autopilot thinks it was. Nil: no idea (a gap nothing guessed).
    public var title: String?
    public var category: CategoryID?
    /// "seen on the phone", "usual at this hour", "usual here".
    public var source: String
    /// The other answers for a fix, likeliest first.
    public var choices: [GapGuess]
    /// The question an inference asks, when it has one.
    public var question: String?

    public var id: String { "\(kind)|\(Int(start.timeIntervalSince1970))" }
    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    /// "16:05–16:50 · YouTube · Unproductive? · seen on the phone"
    public func line(tree: CategoryTree, calendar cal: Calendar) -> String {
        let group = category.flatMap { tree.group($0) }.map { "\($0.rawValue.capitalized)?" }
        return ["\(TimeText.clock(start, cal))–\(TimeText.clock(end, cal))", title ?? "Something", group, source]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

public enum EveningDeck {
    public struct Input {
        public var day: Date
        public var entries: [Entry]
        public var book: DayRuleBook
        public var tree: CategoryTree
        public var rules: CategoryRules
        /// Inferences waiting for a yes (`InferenceState.pending`).
        public var waiting: [Inference]
        /// The place a stretch was at, for guesses.
        public var place: (DateInterval) -> UUID?
        public var now: Date
        public var calendar: Calendar

        public init(day: Date, entries: [Entry], book: DayRuleBook = DayRuleBook(), tree: CategoryTree, rules: CategoryRules = CategoryRules(),
                    waiting: [Inference] = [], place: @escaping (DateInterval) -> UUID? = { _ in nil }, now: Date, calendar: Calendar) {
            self.day = day
            self.entries = entries
            self.book = book
            self.tree = tree
            self.rules = rules
            self.waiting = waiting
            self.place = place
            self.now = now
            self.calendar = calendar
        }
    }

    /// The day's drafts, oldest first: weak sensed time, inferences waiting for a yes, and gaps worth asking about.
    public static func cards(_ x: Input) -> [DeckCard] {
        let cal = x.calendar
        let range = Days.dayInterval(x.day, cal)
        let slices = TimeLog.past(.init(entries: x.entries, book: x.book), in: DateInterval(start: range.start, end: min(range.end, x.now)),
                                  now: x.now, calendar: cal)
        func choices(_ iv: DateInterval, besides title: String?) -> [GapGuess] {
            GapPieces.candidates(iv, entries: x.entries, tree: x.tree, place: x.place(iv), calendar: cal)
                .filter { title.map(ActivityIdentity.key) != ActivityIdentity.key($0.title) }
        }
        var out: [DeckCard] = []
        for (k, s) in slices.enumerated() {
            let iv = DateInterval(start: s.start, end: s.end)
            if let e = s.entry {
                guard e.occurrence == nil, Autopilot.isDraft(e.entry, rules: x.rules), !out.contains(where: { $0.kind == .sensed(e.ref) }) else { continue }
                out.append(DeckCard(kind: .sensed(e.ref), start: e.start, end: e.end, title: e.title, category: e.category,
                                    source: Autopilot.seenBy(e.entry), choices: choices(iv, besides: e.title)))
            } else if TimeLog.countsAsUntracked(s), !between(k, slices) {
                let all = GapPieces.candidates(iv, entries: x.entries, tree: x.tree, place: x.place(iv), calendar: cal)
                let draft = all.first { $0.why != .often }
                out.append(DeckCard(kind: .gap, start: s.start, end: s.end, title: draft?.title, category: draft?.category,
                                    source: draft.map { $0.why == .place ? "usual here" : "usual at this hour" } ?? "nothing seen",
                                    choices: all.filter { $0 != draft }))
            }
        }
        for i in x.waiting where range.contains(i.interval.start) {
            out.append(DeckCard(kind: .inference(i.id), start: i.interval.start, end: i.interval.end,
                                title: i.proposal.first?.fields.title, category: i.proposal.first?.fields.category,
                                source: i.evidence.first ?? "sensed", choices: [], question: i.question))
        }
        return out.sorted { $0.start < $1.start }
    }

    /// A gap shorter than `Autopilot.betweenMinutes` with known time on both sides.
    static func between(_ k: Int, _ slices: [LogSlice]) -> Bool {
        let s = slices[k]
        return s.end.timeIntervalSince(s.start) < Double(Autopilot.betweenMinutes) * 60
            && k > 0 && slices[k - 1].entry != nil && k + 1 < slices.count && slices[k + 1].entry != nil
    }

    /// At midnight a gap nobody answered becomes its guess, marked as one (a weak sensor entry with a "guessed" note),
    /// so skipping the deck costs nothing but accuracy. Returns how many were guessed.
    @discardableResult
    public static func guessGaps(_ x: Input, entries: inout [Entry]) -> Int {
        var n = 0
        for c in cards(x) where c.kind == .gap {
            guard let title = c.title, let category = c.category else { continue }
            let id = Entry.sensorId("guess|\(Int(c.start.timeIntervalSince1970))")
            guard !entries.contains(where: { $0.id == id }) else { continue }
            var e = Entry(id: id, title: title, start: c.start, end: c.end, category: category, note: "guessed: \(c.source)",
                          source: .sensor, createdAt: x.now)
            e.confidence = Autopilot.weak
            entries.append(e)
            n += 1
        }
        return n
    }
}
