import Foundation

// v1.2 O2: turns stored Entries into the occurrences on a range of days. The one view of time that the planner, the
// day screens, the ring, alarms, nudges and the box context all read. What the box sees here is exactly what it can
// edit, by the same ref.

public enum Days {
    /// Every occurrence overlapping `range`, sorted by start. Running entries end at `now`.
    /// Skipped occurrences are left out unless `includeSkipped` (the entry sheet and receipts show them).
    public static func expand(_ entries: [Entry], in range: DateInterval, now: Date, book: DayRuleBook = DayRuleBook(),
                              calendar cal: Calendar, includeSkipped: Bool = false,
                              evaluator: DayRuleEvaluator? = nil, keepWorkedPlans: Bool = false) -> [DayEntry] {
        let ev = evaluator ?? DayRuleEvaluator(book: book, calendar: cal)
        var out: [DayEntry] = []
        for e in entries {
            if let r = e.repeats {
                out += occurrences(of: e, r, in: range, ev: ev, includeSkipped: includeSkipped)
            } else {
                let end = max(e.start, e.end ?? now)
                guard e.start < range.end, end > e.start ? end > range.start : e.start >= range.start else { continue }
                let mark = e.marks.isEmpty ? nil : e.marks[DayKeys.key(e.start, cal)]
                if mark == .skipped && !includeSkipped { continue }
                out.append(DayEntry(entry: e, occurrence: nil, start: e.start, end: end,
                                    running: e.end == nil, mark: mark))
            }
        }
        let nearbySleep = entries.filter { e in
            e.category == CategoryTree.sleep && e.repeats == nil && e.start < range.end.addingTimeInterval(16 * 3600)
                && (e.end ?? .distantPast) > range.start.addingTimeInterval(-16 * 3600)
        }
        let shown = superseding(out, sleep: nearbySleep, now: now, calendar: cal, keepWorkedPlans: keepWorkedPlans)
        return clean(shown, now: now).sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
    }

    static func clean(_ entries: [DayEntry], now: Date) -> [DayEntry] {
        let logged = entries.filter { $0.source == .you && !$0.assumed && !$0.isPlannedSession && $0.mark != .skipped && $0.start <= now }
            .sorted { $0.start < $1.start }
        guard !logged.isEmpty else { return entries }
        return entries.flatMap { entry -> [DayEntry] in
            guard entry.mark != .skipped else { return [entry] }
            if entry.category == CategoryTree.sleep && !entry.assumed && entry.end <= now,
               let next = logged.first(where: { $0.start > entry.start && $0.start < entry.end && $0.category != CategoryTree.sleep }) {
                var shortened = entry
                shortened.end = next.start
                return [shortened]
            }
            guard entry.source == .sensor, CategoryTree.idIsUnder(entry.category, CategoryTree.scrolling) else { return [entry] }
            var start = entry.start
            var parts: [DayEntry] = []
            func add(_ end: Date) {
                guard end > start else { return }
                var part = entry
                part.start = start
                part.end = end
                if !parts.isEmpty { part.fragment = start }
                parts.append(part)
            }
            for own in logged where own.end > start && own.start < entry.end {
                add(own.start)
                start = max(start, own.end)
            }
            add(entry.end)
            return parts
        }
    }

    /// How far apart a tracked trip or routine and the planned one can start and still be the same thing.
    public static let supersedeMinutes = 45

    /// v1.5: a planned trip or routine you tracked yourself is gone from the log, not left to delete: the planned
    /// "Walk home" 15:00–15:20 and the Walking you tracked 15:36–16:17 are one walk. Same category (any Travel counts
    /// as the same), overlapping or starting within `supersedeMinutes`. v1.6: the same for one you said ahead ("dinner
    /// at 7:30"); a past planned task session with tracked time over it (A1); and a finished planned Sleep under a
    /// measured night (A5).
    static func superseding(_ occ: [DayEntry], sleep: [Entry], now: Date, calendar cal: Calendar, keepWorkedPlans: Bool) -> [DayEntry] {
        let s = Superseders(occ, sleep: sleep, now: now, calendar: cal)
        guard !s.told.isEmpty || !s.measured.isEmpty || !s.commutes.isEmpty else { return occ }
        return occ.filter { s.keeps($0, keepWorkedPlans: keepWorkedPlans) }
    }

    /// What can stand in for a planned or assumed occurrence: time you told, measured nights, and sensed commutes.
    struct Superseders {
        let told: [DayEntry]
        let measured: [DateInterval]
        let commutes: [DayEntry]
        let sleep: [Entry]
        let wakeDays: Set<Date>
        let now: Date
        let cal: Calendar

        init(_ occ: [DayEntry], sleep: [Entry], now: Date, calendar cal: Calendar) {
            told = occ.filter { $0.source == .you && !$0.assumed && !$0.isPlannedSession && ($0.running || $0.end.timeIntervalSince($0.start) >= 180) }
            measured = sleep.compactMap { e -> DateInterval? in
                guard let end = e.end, SleepNights.isRealNight(e, now: now, calendar: cal, titledAnyLength: true) else { return nil }
                if e.source == .health || e.source == .sensor || (e.source == .you
                    && (e.createdAt >= e.start.addingTimeInterval(-60) || e.marks[DayKeys.key(e.start, cal)] == .confirmed)) {
                    return DateInterval(start: e.start, end: end)
                }
                return nil
            }
            wakeDays = Set(measured.map { cal.startOfDay(for: $0.end) })
            commutes = occ.filter { $0.source == .sensor && $0.title == "Commute" && $0.category == CategoryTree.travel }
            self.sleep = sleep
            self.now = now
            self.cal = cal
        }

        func keeps(_ a: DayEntry, keepWorkedPlans: Bool) -> Bool {
            if !keepWorkedPlans && a.isPlannedSession && a.end <= now { return !workedOver(a) }
            if a.source == .plan && a.category == CategoryTree.sleep { return !nightOver(a) }
            if a.source == .plan && endsInNight(a) { return false }
            return !trackedOrSensed(a)
        }

        func measuredOn(_ day: Date) -> Bool { wakeDays.contains(cal.startOfDay(for: day)) }

        func overlap(_ a: DayEntry, _ b: DayEntry) -> TimeInterval { max(0, min(a.end, b.end).timeIntervalSince(max(a.start, b.start))) }

        /// A past planned task session with tracked time over it (A1).
        func workedOver(_ a: DayEntry) -> Bool {
            let len = a.end.timeIntervalSince(a.start)
            return told.contains { overlap($0, a) >= min(600, len / 2) }
        }

        /// A planned Sleep under a measured night (A5).
        func nightOver(_ a: DayEntry) -> Bool {
            measuredOn(a.end) || measured.contains { $0.start < a.end && a.start < $0.end }
        }

        /// Planned getting ready or wind-down inside a measured night, or wind-down before a planned Sleep that was measured.
        func endsInNight(_ a: DayEntry) -> Bool {
            if [CategoryTree.gettingReady, CategoryTree.windDown].contains(a.category),
               measured.contains(where: { $0.start < a.end && a.start < $0.end }) { return true }
            return a.category == CategoryTree.windDown && sleep.contains { planned in
                planned.source == .plan && abs(planned.start.timeIntervalSince(a.end)) <= 45 * 60
                    && (planned.end.map(measuredOn) ?? false)
            }
        }

        /// An assumed trip or routine that a sensed commute or the same thing you tracked covers.
        func trackedOrSensed(_ a: DayEntry) -> Bool {
            let root = CategoryTree.rootId
            guard a.assumed, a.source == .plan || a.source == .you,
                  a.taskId == nil, ["travel", "essentials"].contains(root(a.category)),
                  a.category != CategoryTree.transition else { return false }
            func same(_ a: CategoryID, _ b: CategoryID) -> Bool {
                a == b || (root(a) == root(CategoryTree.travel) && root(b) == root(CategoryTree.travel))
            }
            let near = Double(supersedeMinutes) * 60
            if a.source == .plan, root(a.category) == root(CategoryTree.travel),
               commutes.contains(where: { overlap($0, a) > 0 || abs($0.start.timeIntervalSince(a.start)) <= near }) { return true }
            return told.contains { t in
                t.entry.id != a.entry.id && same(t.category, a.category)
                    && ((t.start < a.end && t.end > a.start) || abs(t.start.timeIntervalSince(a.start)) <= near)
            }
        }
    }

    /// The occurrences overlapping one calendar day.
    public static func on(_ day: Date, _ entries: [Entry], now: Date, book: DayRuleBook = DayRuleBook(),
                          calendar cal: Calendar, includeSkipped: Bool = false, evaluator: DayRuleEvaluator? = nil) -> [DayEntry] {
        expand(entries, in: dayInterval(day, cal), now: now, book: book, calendar: cal, includeSkipped: includeSkipped,
               evaluator: evaluator)
    }

    public static func dayInterval(_ day: Date, _ cal: Calendar) -> DateInterval {
        let s = cal.startOfDay(for: day)
        return DateInterval(start: s, end: cal.date(byAdding: .day, value: 1, to: s) ?? s.addingTimeInterval(86400))
    }

    /// After the phone's time zone changes, a series keeps its clock time (school at 8:30 is 8:30 where you are now):
    /// each repeating entry's start, end and range move to read the same on the new zone's clock. Calendar series
    /// follow Calendar; one-off entries are moments and stay. Returns how many moved.
    @discardableResult
    public static func rezone(_ entries: inout [Entry], from old: TimeZone, to new: TimeZone) -> Int {
        guard old.identifier != new.identifier else { return 0 }
        var before = Calendar(identifier: .gregorian), after = before
        before.timeZone = old
        after.timeZone = new
        func move(_ d: Date) -> Date { after.date(from: before.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)) ?? d }
        var moved = 0
        for i in entries.indices where entries[i].repeats != nil && ![.calendar, .plan].contains(entries[i].source) {
            let e = entries[i], start = move(e.start)
            guard start != e.start else { continue }
            entries[i].start = start
            entries[i].end = e.end.map { start.addingTimeInterval($0.timeIntervalSince(e.start)) }
            entries[i].repeats?.from = e.repeats?.from.map(move)
            entries[i].repeats?.until = e.repeats?.until.map(move)
            moved += 1
        }
        return moved
    }

    /// `hours` on the clock from the start of `day` (negative: the evening before; over 24: the next day), so a window
    /// like "18:00 the evening before to 14:00" stays on the clock across a DST change.
    public static func clock(_ day: Date, hours: Int, _ cal: Calendar) -> Date {
        let days = Int((Double(hours) / 24).rounded(.down)), h = hours - days * 24
        let start = cal.startOfDay(for: day)
        guard let d = cal.date(byAdding: .day, value: days, to: start),
              let at = cal.date(bySettingHour: h, minute: 0, second: 0, of: d) else { return start.addingTimeInterval(Double(hours) * 3600) }
        return at
    }

    /// 23:59 on `day`: what a due date without a time means.
    public static func endOfDay(_ day: Date, _ cal: Calendar) -> Date { dayInterval(day, cal).end.addingTimeInterval(-60) }

    static func overlaps(_ d: DayEntry, _ r: DateInterval) -> Bool {
        if d.end <= d.start { return d.start >= r.start && d.start < r.end }
        return d.start < r.end && d.end > r.start
    }

    static func occurrences(of e: Entry, _ r: Repeat, in range: DateInterval, ev: DayRuleEvaluator,
                            includeSkipped: Bool) -> [DayEntry] {
        let cal = ev.calendar
        let first = cal.startOfDay(for: r.from ?? e.start)
        // An overnight occurrence (Sleep 22:30–7:00) that began the day before still overlaps the range.
        var day = max(first, cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: range.start))!)
        var to = cal.startOfDay(for: range.end)
        if let until = r.until { to = min(to, cal.startOfDay(for: until)) }
        let sh = cal.component(.hour, from: e.start), sm = cal.component(.minute, from: e.start)
        let length = max(0, Int(((e.end ?? e.start).timeIntervalSince(e.start) / 60).rounded()))
        var out: [DayEntry] = []
        var steps = 0
        while day <= to && steps < 800 {
            defer { day = cal.date(byAdding: .day, value: 1, to: day)!; steps += 1 }
            guard ev.matches(r.days, on: day) else { continue }
            let key = DayKeys.key(day, cal)
            let mark = e.marks[key]
            if mark == .skipped && !includeSkipped { continue }
            guard let s = cal.date(bySettingHour: sh, minute: sm, second: 0, of: day) else { continue }
            // Wall-clock end, so Sleep 22:30–7:00 still ends at 7:00 across a DST change.
            let endMinutes = sh * 60 + sm + length
            let endDay = cal.date(byAdding: .day, value: endMinutes / 1440, to: day)!
            let tod = TimeOfDay(minutes: endMinutes)
            let end = cal.date(bySettingHour: tod.hour, minute: tod.minute, second: 0, of: endDay) ?? s
            let d = DayEntry(entry: e, occurrence: key, start: s, end: max(s, end), running: false, mark: mark)
            if overlaps(d, range) { out.append(d) }
        }
        return out
    }

    // MARK: - Editing one occurrence

    /// The key an occurrence of this entry on `day` is marked under (one-offs: their start day).
    public static func key(_ e: Entry, on day: Date, _ cal: Calendar) -> DayKey {
        DayKeys.key(e.repeats == nil ? e.start : day, cal)
    }

    /// Changing one occurrence of a series (moved, retimed, renamed, a different alert): the series is skipped that
    /// day and the occurrence becomes its own one-off entry, which is then edited like any other.
    public static func detach(_ series: inout Entry, occurrence key: DayKey, calendar cal: Calendar,
                              now: Date) -> Entry? {
        guard series.repeats != nil, let day = DayKeys.date(key, cal),
              let occ = on(day, [series], now: now, calendar: cal).first(where: { $0.occurrence == key }) else { return nil }
        series.marks[key] = .skipped
        var one = series
        one.id = UUID()
        one.repeats = nil
        one.marks = [:]
        one.start = occ.start
        one.end = occ.end
        one.source = series.source == .calendar ? .you : series.source
        one.createdAt = series.createdAt
        return one
    }

    /// Skips everything on `day` filed under `category` ("No school Friday" = skip Friday's School entries).
    /// Plan entries are just replanned, so they're left alone. Skipping all of School labels the day `no-school`,
    /// so A/B rotations counted over school days shift by themselves. Returns the refs skipped.
    @discardableResult
    public static func skip(category: CategoryID, on day: Date, entries: inout [Entry], tree: CategoryTree,
                            book: inout DayRuleBook, now: Date, calendar cal: Calendar) -> [String] {
        let todays = on(day, entries, now: now, book: book, calendar: cal)
            .filter { tree.isUnder($0.category, category) && $0.source != .plan && cal.isDate($0.start, inSameDayAs: day) }
        var refs: [String] = []
        for d in todays {
            guard let i = entries.firstIndex(where: { $0.id == d.entry.id }) else { continue }
            entries[i].marks[d.occurrence ?? DayKeys.key(entries[i].start, cal)] = .skipped
            refs.append(d.ref)
        }
        if tree.isUnder(CategoryTree.school, category) { book.label(noSchoolLabel, [day], calendar: cal) }
        return refs
    }

    public static let noSchoolLabel = "no-school"

    // MARK: - School days

    /// A school day: some School entry happens that day; with no timetable yet, the weekdays in Settings.
    public static func isSchoolDay(_ day: Date, entries: [Entry], tree: CategoryTree, prefs: Preferences,
                                   book: DayRuleBook = DayRuleBook(), calendar cal: Calendar) -> Bool {
        guard hasTimetable(entries, tree: tree) else { return prefs.schoolDays.contains(cal.component(.weekday, from: day)) }
        let ds = on(day, entries.filter { $0.source != .plan }, now: day, book: book, calendar: cal)
        return ds.contains { tree.isUnder($0.category, CategoryTree.school) && cal.isDate($0.start, inSameDayAs: day) }
    }

    /// Whether the timetable lives in Entries (any repeating entry under School).
    public static func hasTimetable(_ entries: [Entry], tree: CategoryTree) -> Bool {
        entries.contains { $0.repeats != nil && tree.isUnder($0.category, CategoryTree.school) }
    }
}
