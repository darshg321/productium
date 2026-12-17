import Foundation

// v2.0 §5.1: a gap is labelled in pieces. Dividers, or typed words ("shower 20, dinner 30, then asic"), cut it in
// order. Each piece gets a guess to accept or change; "Not sure" leaves it unlabelled; an unanswered piece stays a gap.

public struct GapGuess: Hashable, Sendable {
    public enum Why: String, Sendable { case usual, place, often }
    public var title: String
    public var category: CategoryID
    public var why: Why
}

public struct GapPiece: Hashable, Identifiable, Sendable {
    public var id: Date { start }
    public var start: Date
    public var end: Date
    /// What it was (typed, or the guess you accepted). Nil: not answered yet.
    public var title: String?
    public var category: CategoryID?
    public var guess: GapGuess?
    /// "Not sure".
    public var unlabelled = false

    public init(start: Date, end: Date, title: String? = nil, category: CategoryID? = nil) {
        self.start = start
        self.end = end
        self.title = title
        self.category = category
    }

    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

public enum GapPieces {
    /// No piece is shorter than this; a divider closer to an edge or another divider is ignored.
    public static let shortest: TimeInterval = 60

    static func minute(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded() * 60) }

    /// The gap cut at `dividers` (to the minute), in order.
    public static func cut(_ gap: DateInterval, at dividers: [Date]) -> [GapPiece] {
        var cuts = [gap.start]
        for d in dividers.map(minute).sorted()
            where d.timeIntervalSince(cuts.last!) >= shortest && gap.end.timeIntervalSince(d) >= shortest {
            cuts.append(d)
        }
        cuts.append(gap.end)
        return zip(cuts, cuts.dropFirst()).map { GapPiece(start: $0, end: $1) }
    }

    /// The same pieces with one more divider: the piece holding `at` is split there and both halves start unanswered.
    public static func divide(_ pieces: [GapPiece], at: Date) -> [GapPiece] {
        let d = minute(at)
        return pieces.flatMap { p -> [GapPiece] in
            guard d.timeIntervalSince(p.start) >= shortest, p.end.timeIntervalSince(d) >= shortest else { return [p] }
            var a = p, b = GapPiece(start: d, end: p.end)
            a.end = d
            b.guess = nil
            return [a, b]
        }
    }

    /// Drags the divider that starts piece `index` to `to`, between its neighbours' far edges.
    public static func move(_ pieces: [GapPiece], divider index: Int, to: Date) -> [GapPiece] {
        guard index > 0, index < pieces.count else { return pieces }
        var out = pieces
        let low = out[index - 1].start.addingTimeInterval(shortest), high = out[index].end.addingTimeInterval(-shortest)
        guard low <= high else { return pieces }
        let d = min(max(minute(to), low), high)
        out[index - 1].end = d
        out[index].start = d
        return out
    }

    struct Typed: Hashable {
        var title: String
        var minutes: Int?
    }

    static let units: [(String, Double)] = [("hours", 60), ("hour", 60), ("hrs", 60), ("hr", 60), ("h", 60),
                                            ("minutes", 1), ("mins", 1), ("min", 1), ("m", 1)]

    /// "shower 20", "20 min shower", "dinner for 1.5h", "asic".
    static func typed(_ segment: String) -> Typed? {
        var words = segment.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var minutes: Int?
        func amount(_ w: String, unit: String?) -> Int? {
            if let unit, let n = Double(w), let u = units.first(where: { $0.0 == unit }) { return Int((n * u.1).rounded()) }
            for (name, per) in units where w.hasSuffix(name) {
                if let n = Double(w.dropLast(name.count)) { return Int((n * per).rounded()) }
            }
            return unit == nil ? Int(w) : nil
        }
        for i in words.indices.reversed() where minutes == nil {
            if i + 1 < words.count, units.contains(where: { $0.0 == words[i + 1] }), let m = amount(words[i], unit: words[i + 1]) {
                minutes = m
                words.removeSubrange(i...(i + 1))
            } else if (i == words.count - 1 || i == 0), let m = amount(words[i], unit: nil) {
                minutes = m
                words.remove(at: i)
            }
        }
        words.removeAll { ["for", "then", "and"].contains($0) }
        let title = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        if let m = minutes, m <= 0 { return nil }
        return Typed(title: title.prefix(1).uppercased() + title.dropFirst(), minutes: minutes)
    }

    /// Typed words cut the gap in order. Pieces without a length share what the timed ones leave; what nobody
    /// claimed stays an unanswered piece at the end; what doesn't fit is dropped.
    public static func typed(_ text: String, in gap: DateInterval) -> [GapPiece] {
        var t = " " + text.replacingOccurrences(of: "\n", with: ",") + " "
        for sep in [" and then ", " then ", ";"] { t = t.replacingOccurrences(of: sep, with: ",", options: .caseInsensitive) }
        let parts = t.split(separator: ",").compactMap { typed(String($0)) }
        guard !parts.isEmpty else { return [] }
        let total = Int(gap.duration / 60)
        let timed = parts.compactMap(\.minutes).reduce(0, +)
        let open = parts.filter { $0.minutes == nil }.count
        let share = open > 0 ? max(0, total - timed) / open : 0
        var out: [GapPiece] = []
        var at = gap.start
        for p in parts {
            let m = p.minutes ?? share
            let end = min(gap.end, at.addingTimeInterval(Double(m) * 60))
            guard end.timeIntervalSince(at) >= shortest else { continue }
            out.append(GapPiece(start: at, end: end, title: p.title))
            at = end
        }
        if open > 0, let last = out.indices.last, parts.last?.minutes == nil { out[last].end = gap.end; at = gap.end }
        if gap.end.timeIntervalSince(at) >= shortest { out.append(GapPiece(start: at, end: gap.end)) }
        return out
    }

    /// Days of history a guess reads, and how many of them must agree.
    static let historyDays = 28, agreeing = 3

    /// What you told about yourself in the 28 days before `first`: the history every guess reads. Sleep, classes,
    /// tasks, plans and unlabelled time are never guessed.
    static func history(before first: Date, entries: [Entry], tree: CategoryTree) -> [Entry] {
        let from = first.addingTimeInterval(-Double(historyDays) * 86400)
        return entries.filter { e in
            guard let end = e.end, e.repeats == nil, e.source == .you, e.taskId == nil, end <= first, e.start >= from else { return false }
            return !e.saidAhead && e.category != CategoryTree.unlabelled && !tree.isUnder(e.category, CategoryTree.sleep)
                && !tree.isUnder(e.category, CategoryTree.school)
        }
    }

    /// Activities of `es` done at the hour of `p` (for at least a third of it), with the days they were, most days first.
    static func usual(_ es: [Entry], at p: DateInterval, calendar cal: Calendar) -> [(entry: Entry, days: Int)] {
        func clock(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        let ps = clock(p.start), pm = Int((p.duration / 60).rounded()), pe = ps + pm
        var days: [String: Set<Date>] = [:], latest: [String: Entry] = [:]
        for e in es {
            var s = clock(e.start), en = s + e.minutes()
            if en <= ps { s += 1440; en += 1440 }
            let shared = min(en, pe > ps ? pe : pe + 1440) - max(s, ps)
            guard shared * 3 >= min(pm, e.minutes()), shared > 0 else { continue }
            let k = ActivityIdentity.key(e.title)
            days[k, default: []].insert(cal.startOfDay(for: e.start))
            if (latest[k]?.start ?? .distantPast) < e.start { latest[k] = e }
        }
        return days.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.compactMap { k, d in latest[k].map { ($0, d.count) } }
    }

    /// A guess for each unanswered piece: what you usually do at that place, else at that hour (on at least three of
    /// the last 28 days, for at least a third of the piece).
    public static func guessed(_ pieces: [GapPiece], entries: [Entry], tree: CategoryTree, place: (DateInterval) -> UUID? = { _ in nil },
                               calendar cal: Calendar) -> [GapPiece] {
        guard let first = pieces.map(\.start).min() else { return pieces }
        let past = history(before: first, entries: entries, tree: tree)
        func best(_ es: [Entry], _ p: GapPiece) -> Entry? { usual(es, at: p.interval, calendar: cal).first { $0.days >= agreeing }?.entry }
        return pieces.map { p in
            guard p.title == nil, !p.unlabelled else { return p }
            var p = p
            if let id = place(p.interval), let e = best(past.filter { $0.placeId == id }, p) {
                p.guess = GapGuess(title: e.title, category: e.category, why: .place)
            } else if let e = best(past, p) {
                p.guess = GapGuess(title: e.title, category: e.category, why: .usual)
            }
            return p
        }
    }

    /// v2.1 §2.5: up to three answers for a stretch, likeliest first: what you usually do there, then at that hour,
    /// then what you've done most in the last four weeks.
    public static func candidates(_ interval: DateInterval, entries: [Entry], tree: CategoryTree, place: UUID? = nil,
                                  calendar cal: Calendar) -> [GapGuess] {
        let past = history(before: interval.start, entries: entries, tree: tree)
        var out: [GapGuess] = [], seen = Set<String>()
        func add(_ e: Entry, _ why: GapGuess.Why) {
            guard out.count < 3, seen.insert(ActivityIdentity.key(e.title)).inserted else { return }
            out.append(GapGuess(title: e.title, category: e.category, why: why))
        }
        if let place { usual(past.filter { $0.placeId == place }, at: interval, calendar: cal).forEach { add($0.entry, .place) } }
        usual(past, at: interval, calendar: cal).forEach { add($0.entry, .usual) }
        let counts = Dictionary(grouping: past) { ActivityIdentity.key($0.title) }
        for (_, es) in counts.sorted(by: { ($0.value.count, $1.key) > ($1.value.count, $0.key) }) {
            if let e = es.max(by: { $0.start < $1.start }) { add(e, .often) }
        }
        return out
    }

    /// Answers a piece with its guess.
    public static func accept(_ p: GapPiece) -> GapPiece {
        guard let g = p.guess else { return p }
        var p = p
        p.title = g.title
        p.category = g.category
        p.unlabelled = false
        return p
    }

    /// Writes the answered pieces: a labelled one is an entry of yours (filed by `category` when it has none),
    /// "Not sure" is Unlabelled. Unanswered pieces are left as the gap they are.
    @discardableResult
    public static func apply(_ pieces: [GapPiece], entries: inout [Entry], now: Date, calendar cal: Calendar,
                             category: (String) -> CategoryID) -> LogReceipt {
        var r = LogReceipt()
        for p in pieces where p.end.timeIntervalSince(p.start) >= shortest {
            if p.unlabelled {
                r.merge(TimeLog.leaveUnlabelled(p.interval, now: now, entries: &entries, calendar: cal))
            } else if let title = p.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
                let e = Entry(title: title, start: p.start, end: p.end, category: p.category ?? category(title),
                              filedByYou: p.category != nil, source: .you, createdAt: max(now, p.start))
                r.merge(TimeLog.insert(e, now: now, entries: &entries, calendar: cal))
                r.lines.append("Logged \(title) \(TimeText.clock(p.start, cal))–\(TimeText.clock(p.end, cal))")
            }
        }
        return r
    }
}
