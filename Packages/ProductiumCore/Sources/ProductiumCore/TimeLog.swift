import Foundation

// v1.2 Part B: the time log. Every minute of the past is an entry or Untracked.
//
// - Your one-off entries are kept non-overlapping when they're written: the newer one wins, and the receipt says
//   what was cut. (One thing is active at a time; what runs on the side, like music, is a note.)
// - Everything else (series, calendar, health, sensors, planned routines) is stored as it came and settled when
//   the log is read (`resolve`), by `DayEntry.rank`. So rebuilding sensor entries never has to undo a cut.
// - `TimeLog.past(_: Input, ...)` is the one entry point every screen, total, goal and query uses for "what happened".

public struct LogReceipt: Hashable, Sendable {
    public var lines: [String] = []
    /// Ids of entries added, changed, or removed (for Undo through `ChangeLog`).
    public var added: [UUID] = []
    public var changed: [UUID] = []
    public var removed: [Entry] = []
    public init() {}

    public mutating func merge(_ o: LogReceipt) {
        lines += o.lines
        added += o.added
        changed += o.changed
        removed += o.removed
    }
}

/// A piece of the resolved log: one entry wins it, or nothing explains it (`entry == nil`, Untracked).
public struct LogSlice: Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var entry: DayEntry?
    public var category: CategoryID { entry?.category ?? CategoryTree.untracked }
    public var assumed: Bool { entry?.assumed ?? false }
    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
}

public enum TimeLog {
    /// v1.6 E4: fixed time (a class from the timetable, a calendar event) counts as happened without asking.
    public static func isFixed(_ d: DayEntry, tree: CategoryTree, schoolDay: Bool = false) -> Bool {
        d.source == .calendar || (d.entry.repeats != nil && tree.isUnder(d.category, CategoryTree.school))
            || (schoolDay && d.source == .plan && (d.category == CategoryTree.gettingReady || isTrip(d.entry)))
    }

    public static func running(_ entries: [Entry]) -> Entry? {
        entries.filter(\.isRunning).max { $0.start < $1.start }
    }

    /// Starts a live entry at `at` (backdated if in the past), closing the running one there. Whatever else of
    /// yours was under way from `at` until now ends at `at`; plans of yours further ahead are left alone.
    @discardableResult
    public static func start(_ new: Entry, at: Date, now: Date? = nil, entries: inout [Entry], calendar cal: Calendar) -> LogReceipt {
        var e = new
        e.start = at
        e.end = nil
        e.repeats = nil
        var r = stop(at: at, entries: &entries, calendar: cal)
        r.merge(insert(e, now: max(at, now ?? at), entries: &entries, calendar: cal))
        r.lines.append("Started \(e.title) at \(TimeText.clock(at, cal))")
        return r
    }

    /// Stopped this soon after starting, it was a mis-tap: the entry goes instead of leaving a 0-minute stretch.
    public static let mistapSeconds: TimeInterval = 3 * 60
    static let taskDoneSeconds: TimeInterval = 60

    /// Ends the running entry at `at`. One that would end before it began, or under three minutes after, is removed.
    @discardableResult
    public static func stop(at: Date, entries: inout [Entry], calendar cal: Calendar,
                            minimumDuration: TimeInterval = mistapSeconds) -> LogReceipt {
        var r = LogReceipt()
        for i in entries.indices.reversed() where entries[i].isRunning {
            if at <= entries[i].start {
                r.removed.append(entries[i])
                r.lines.append("Removed \(entries[i].title) (it hadn't started yet)")
                entries.remove(at: i)
            } else if at.timeIntervalSince(entries[i].start) < minimumDuration && entries[i].source == .you {
                r.removed.append(entries[i])
                r.lines.append("Cancelled \(entries[i].title)")
                entries.remove(at: i)
            } else {
                entries[i].end = at
                r.changed.append(entries[i].id)
                r.lines.append("Stopped \(entries[i].title) at \(TimeText.clock(at, cal)) (\(minutesLabel(entries[i].minutes())))")
            }
        }
        return r
    }

    /// Adds an entry. One of yours trims the one-offs of yours it overlaps (newer wins); others are stored as
    /// they are. A running entry covers `start…now`: what overlaps that ends at its start, and nothing later is cut.
    @discardableResult
    public static func insert(_ entry: Entry, now: Date? = nil, entries: inout [Entry], calendar cal: Calendar) -> LogReceipt {
        let new = endingSleepBeforeNextLog(entry, entries: entries, now: now ?? Date(), calendar: cal)
        var r = LogReceipt()
        if new.source == .you && new.repeats == nil {
            let ns = new.start, ne = new.end ?? max(now ?? ns, ns.addingTimeInterval(1))
            var out: [Entry] = []
            for x in entries {
                guard x.source == .you, x.repeats == nil, x.id != new.id else { out.append(x); continue }
                let xs = x.start, xe = x.end ?? .distantFuture
                guard xs < ne && ns < xe else { out.append(x); continue }
                var parts: [Entry] = []
                if xs < ns { var a = x; a.end = ns; parts.append(a) }
                let woke = x.category == CategoryTree.sleep && new.category != CategoryTree.sleep && xs < ns
                    && xe <= (now ?? Date()) && isLogged(x, calendar: cal) && isLogged(new, calendar: cal)
                if xe > ne && new.end != nil && !woke {
                    var b = x
                    b.start = ne
                    if !parts.isEmpty { b.id = UUID() }
                    parts.append(b)
                }
                parts.removeAll { ($0.end ?? .distantFuture).timeIntervalSince($0.start) < mistapSeconds }
                if !parts.isEmpty && !parts.contains(where: { $0.id == x.id }) { parts[0].id = x.id }
                if parts.isEmpty {
                    r.removed.append(x)
                    r.lines.append("Replaced \(x.title) \(span(x, cal))")
                } else {
                    r.changed.append(x.id)
                    r.added += parts.dropFirst().map(\.id)
                    r.lines.append("Trimmed \(x.title) to " + parts.map { span($0, cal) }.joined(separator: " and "))
                }
                out += parts
            }
            entries = out
        }
        entries.append(new)
        r.added.append(new.id)
        return r
    }

    static func endingSleepBeforeNextLog(_ entry: Entry, entries: [Entry], now: Date, calendar cal: Calendar) -> Entry {
        guard entry.source == .you, entry.repeats == nil, entry.category == CategoryTree.sleep,
              let end = entry.end, end <= now else { return entry }
        let next = entries.filter {
            $0.id != entry.id && $0.source == .you && $0.repeats == nil && $0.category != CategoryTree.sleep
                && $0.start > entry.start && $0.start < end
                && isLogged($0, calendar: cal)
        }.map(\.start).min()
        guard let next else { return entry }
        var shortened = entry
        shortened.end = next
        return shortened
    }

    private static func isLogged(_ e: Entry, calendar cal: Calendar) -> Bool {
        let mark = e.marks.isEmpty ? nil : e.marks[DayKeys.key(e.start, cal)]
        return mark != .skipped && (mark == .confirmed || e.isRunning || e.createdAt >= e.start.addingTimeInterval(-60))
    }

    /// The log as non-overlapping slices over `range`, highest rank winning each minute (B.0), newer winning ties.
    /// Time nothing covers is an Untracked slice. Pass the occurrences you want counted (e.g. only up to now, or
    /// without `plan` entries).
    public static func resolve(_ occurrences: [DayEntry], in range: DateInterval) -> [LogSlice] {
        let items = occurrences.filter { $0.end > $0.start && $0.start < range.end && $0.end > range.start }
        var cuts = Set([range.start, range.end])
        for o in items {
            cuts.insert(max(range.start, o.start))
            cuts.insert(min(range.end, o.end))
        }
        let points = cuts.sorted()
        var out: [LogSlice] = []
        for (a, b) in zip(points, points.dropFirst()) where b > a {
            let winner = items.filter { $0.start <= a && $0.end >= b }.max(by: beats)
            if let last = out.last, last.end == a, last.entry?.id == winner?.id {
                out[out.count - 1].end = b
            } else {
                out.append(LogSlice(start: a, end: b, entry: winner))
            }
        }
        return out
    }

    /// What the log reads: entries and day rules, so every reader sees a day's minutes the same way
    /// (`AppState.logInput(in:)` builds one).
    public struct Input: Sendable {
        public var entries: [Entry]
        public var book: DayRuleBook

        public init(entries: [Entry], book: DayRuleBook) {
            self.entries = entries
            self.book = book
        }
    }

    /// What happened over `range` (clipped to `now`): every entry except planned task sessions (they only count
    /// once you start them, say you did them, or confirm them), resolved by rank. What nothing explains stays a gap
    /// (v2.0: no filler; a place is evidence for a guess, never an entry).
    public static func past(_ x: Input, in range: DateInterval, now: Date, calendar cal: Calendar) -> [LogSlice] {
        let end = min(range.end, now)
        guard end > range.start else { return [] }
        let r = DateInterval(start: range.start, end: end)
        let occ = Days.expand(x.entries, in: r, now: now, book: x.book, calendar: cal)
            .filter { !$0.isPlannedSession && !isBriefMessaging($0.entry) }
        return resolve(occ, in: r)
    }

    /// v2.0: phone use inside something else (a class, a trip, sleep, what you were tracking). It is a stripe on
    /// that block and counts as phone time, but never takes the block's minutes.
    public struct Overlay: Hashable, Sendable {
        public var start: Date
        public var end: Date
        /// The phone use.
        public var entry: Entry
        /// What it happened during.
        public var over: DayEntry
        public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    }

    /// A sensed look at messages shorter than this isn't logged at all.
    public static let briefMessagingMinutes = 10

    static func isBriefMessaging(_ e: Entry) -> Bool {
        guard e.source == .sensor, e.category == CategoryTree.messaging, !e.filedByYou, let end = e.end else { return false }
        return end.timeIntervalSince(e.start) < Double(briefMessagingMinutes) * 60
    }

    public static func overlays(_ x: Input, in range: DateInterval, now: Date, calendar cal: Calendar) -> [Overlay] {
        let phone = x.entries.filter { e in
            guard isPhoneUse(e), e.repeats == nil, let end = e.end, end > range.start, e.start < min(range.end, now) else { return false }
            return !e.marks.values.contains(.skipped) && !isBriefMessaging(e)
        }
        guard !phone.isEmpty else { return [] }
        var out: [Overlay] = []
        for s in past(x, in: range, now: now, calendar: cal) {
            guard let over = s.entry, !isPhoneUse(over.entry) else { continue }
            for p in phone where p.start < s.end && (p.end ?? p.start) > s.start {
                let a = max(p.start, s.start), b = min(p.end ?? p.start, s.end)
                if b.timeIntervalSince(a) >= 60 { out.append(Overlay(start: a, end: b, entry: p, over: over)) }
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    /// A gap this long or shorter between two things is moving from one to the next: it isn't asked about and
    /// doesn't hold a day open.
    public static let transitionMinutes = TrackPrompts.goalMinutes

    /// A gap long enough to settle: label it (in pieces) or leave it unlabelled.
    public static func countsAsUntracked(_ s: LogSlice) -> Bool {
        s.entry == nil && s.end.timeIntervalSince(s.start) > Double(transitionMinutes) * 60
    }

    /// v2.0: a day in three numbers. Tracked has an activity; unlabelled is what you answered "Not sure" to; open
    /// is a gap nobody settled. Short gaps between two things are in none of them.
    public struct Tally: Hashable, Sendable {
        public var tracked = 0, unlabelled = 0, open = 0
        public init(tracked: Int = 0, unlabelled: Int = 0, open: Int = 0) {
            self.tracked = tracked
            self.unlabelled = unlabelled
            self.open = open
        }
    }

    public static func tally(_ slices: [LogSlice]) -> Tally {
        var t = Tally()
        for s in slices {
            if s.entry == nil { if countsAsUntracked(s) { t.open += s.minutes } }
            else if s.category == CategoryTree.unlabelled { t.unlabelled += s.minutes }
            else { t.tracked += s.minutes }
        }
        return t
    }

    public static let unlabelledTitle = "Unlabelled"

    /// "Not sure": the stretch becomes Unlabelled. It is counted as that and never asked about again.
    @discardableResult
    public static func leaveUnlabelled(_ range: DateInterval, now: Date, entries: inout [Entry], calendar cal: Calendar) -> LogReceipt {
        guard range.duration >= 60 else { return LogReceipt() }
        var e = Entry(title: unlabelledTitle, start: range.start, end: range.end, category: CategoryTree.unlabelled, source: .you,
                      createdAt: max(now, range.start))
        e.filedByYou = true
        return insert(e, now: now, entries: &entries, calendar: cal)
    }

    /// Untracked stretches at least `minutes` long (what the "what was it?" prompts ask about).
    public static func untracked(_ slices: [LogSlice], atLeast minutes: Int) -> [LogSlice] {
        slices.filter { $0.entry == nil && $0.minutes >= minutes }
    }

    public static func confirmationQueue(_ slices: [LogSlice], now: Date, tree: CategoryTree, schoolDay: Bool) -> [DayEntry] {
        let eligible = slices.filter { slice in
            guard let entry = slice.entry, entry.end <= now,
                  slice.end.timeIntervalSince(slice.start) >= Double(transitionMinutes) * 60,
                  !tree.isUnder(entry.category, CategoryTree.sleep),
                  !isFixed(entry, tree: tree, schoolDay: schoolDay) else { return false }
            // v2.0: sensed phone use is what it is, in a gap or as a stripe; there's nothing to confirm.
            return !isPhoneUse(entry.entry)
        }
        return assumed(eligible)
    }

    /// Assumed time to confirm with a quick yes / no (or in the end-of-day review).
    public static func assumed(_ slices: [LogSlice]) -> [DayEntry] {
        var seen = Set<String>()
        return slices.compactMap(\.entry).filter { $0.assumed && seen.insert($0.id).inserted }
    }

    /// `a < b` in priority: rank, then (v1.8) a measured trip over phone use, then newer, then the later start, then id
    /// (so the result is deterministic).
    static func beats(_ a: DayEntry, _ b: DayEntry) -> Bool {
        if isTrip(a.entry) != isTrip(b.entry) {
            let (trip, other) = isTrip(a.entry) ? (a, b) : (b, a)
            if [.sensor, .plan].contains(trip.source), isPhoneUse(other.entry) { return isTrip(b.entry) }
        }
        if a.rank != b.rank { return a.rank < b.rank }
        if a.entry.source == .sensor, b.entry.source == .sensor, isTrip(a.entry) != isTrip(b.entry) { return isTrip(b.entry) }
        if a.entry.createdAt != b.entry.createdAt { return a.entry.createdAt < b.entry.createdAt }
        if a.start != b.start { return a.start < b.start }
        return a.id < b.id
    }

    /// v1.8: a walk, drive or commute: on a supported trip, scrolling on the way doesn't take its time.
    static func isTrip(_ e: Entry) -> Bool { CategoryTree.idIsUnder(e.category, CategoryTree.travel) }

    /// Phone time a sensor logged (scrolling, video, games, messaging).
    static func isPhoneUse(_ e: Entry) -> Bool {
        e.source == .sensor && (CategoryTree.idIsUnder(e.category, CategoryTree.unproductive) || e.category == CategoryTree.messaging)
    }

    /// v1.6 D2: unfocused work counts half in the Work ring and the score; Tracked time stays as it was.
    public static func focusWeight(_ focus: Int?) -> Double { focus == 1 ? 0.5 : 1 }

    /// v1.7.6: the one rule for work time (rings, score, Review, learning): time on a task, or productive time you
    /// did yourself. Classes, calendar events, the plan and assumed time aren't work.
    public static func isWork(_ s: LogSlice, tree: CategoryTree) -> Bool {
        guard let e = s.entry, !s.assumed else { return false }
        if e.taskId != nil { return true }
        return tree.group(s.category) == .productive && !tree.isUnder(s.category, CategoryTree.school)
            && e.source != .calendar && e.source != .plan
    }

    /// Minutes of rated work per focus level (v1.6: 1 unfocused, 2 focused) in `range`.
    public static func focusMinutes(_ entries: [Entry], in range: DateInterval) -> [Int: Int] {
        entries.reduce(into: [:]) { out, e in
            guard let f = e.focus, (1...2).contains(f), let end = e.end, end > range.start, e.start < range.end else { return }
            out[f, default: 0] += Int(min(end, range.end).timeIntervalSince(max(e.start, range.start)) / 60)
        }
    }

    /// Rated work in `range` as (focused, total) minutes, overall and by part of day.
    public struct FocusStats: Sendable {
        public var focused = 0, total = 0
        public var parts: [(name: String, focused: Int, total: Int)] = []
        public var share: Double { total == 0 ? 0 : Double(focused) / Double(total) }

        /// The part of day with the highest share, when at least two parts have an hour of ratings.
        public var best: String? {
            let enough = parts.filter { $0.total >= 60 }
            guard enough.count >= 2 else { return nil }
            return enough.max { Double($0.focused) / Double($0.total) < Double($1.focused) / Double($1.total) }?.name
        }

        /// For the insight pass: "Focus ratings (14 days): 5h rated, 70% focused; morning 80% of 2h, …".
        public func line(days: Int) -> String? {
            guard total > 0 else { return nil }
            let p = parts.filter { $0.total > 0 }.map { "\($0.name) \(Int((Double($0.focused) / Double($0.total) * 100).rounded()))% of \(minutesLabel($0.total))" }
            return "Focus ratings (\(days) days): \(minutesLabel(total)) rated, \(Int((share * 100).rounded()))% focused"
                + (p.isEmpty ? "" : "; " + p.joined(separator: ", "))
        }
    }

    public static func focusStats(_ entries: [Entry], in range: DateInterval, calendar cal: Calendar) -> FocusStats {
        let names = ["morning", "afternoon", "evening"]
        var f = [0, 0, 0], t = [0, 0, 0]
        for e in entries {
            guard let r = e.focus, (1...2).contains(r), let end = e.end, end > range.start, e.start < range.end else { continue }
            let start = max(e.start, range.start)
            let m = Int(min(end, range.end).timeIntervalSince(start) / 60)
            let h = cal.component(.hour, from: start)
            let i = h < 12 ? 0 : h < 17 ? 1 : 2
            t[i] += m
            if r >= 2 { f[i] += m }
        }
        return FocusStats(focused: f.reduce(0, +), total: t.reduce(0, +), parts: (0..<3).map { (names[$0], f[$0], t[$0]) })
    }

    /// v1.8: minutes by how they're known: told (you or a confirmed assumption), measured (Health, sensors),
    /// assumed (a class, an event or a planned routine nobody confirmed) and unknown.
    public struct Coverage: Hashable, Sendable {
        public var told = 0, measured = 0, assumed = 0, unknown = 0
    }

    public static func coverage(_ slices: [LogSlice]) -> Coverage {
        var c = Coverage()
        for s in slices {
            let m = s.minutes
            guard let e = s.entry else { c.unknown += m; continue }
            if e.assumed { c.assumed += m }
            else if e.entry.source == .health || e.entry.source == .sensor { c.measured += m }
            else { c.told += m }
        }
        return c
    }

    /// Minutes per category in the resolved slices (Untracked included).
    public static func totals(_ slices: [LogSlice]) -> [CategoryID: Int] {
        slices.reduce(into: [:]) { $0[$1.category, default: 0] += $1.minutes }
    }

    static func span(_ e: Entry, _ cal: Calendar) -> String {
        "\(TimeText.clock(e.start, cal))–" + (e.end.map { TimeText.clock($0, cal) } ?? "now")
    }
}

public extension AppState {
    /// The log's inputs for `range`: entries and day rules.
    func logInput(in range: DateInterval) -> TimeLog.Input {
        TimeLog.Input(entries: entries, book: dayRules)
    }

    /// `TimeLog.past` with this state's day rules.
    func past(in range: DateInterval, now: Date, calendar cal: Calendar) -> [LogSlice] {
        TimeLog.past(logInput(in: range), in: range, now: now, calendar: cal)
    }
}
