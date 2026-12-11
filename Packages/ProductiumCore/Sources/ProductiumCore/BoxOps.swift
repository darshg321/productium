import Foundation

// v1.2 O6 / O8: the box's operations. A few nouns and verbs with refs, so Sonnet always knows how to say the
// everyday things, and open values (free titles, category paths, any DayRule, notes, rules) so it can say the odd
// ones. The AI may change anything, past included: you may not have tracked something, or want it corrected.
//
// There are no refusals for "risky" things. An op that would
//   - remove a whole repeating series,
//   - remove or overwrite an hour or more of time you logged yourself, or
//   - add a full-screen alarm (Part J)
// is held, and shown to you as one Approve / Decline. Everything applied has a receipt line and Undo.
// Calendar is never written: "change" on a calendar event = skip it there and make it your own entry.

public struct BoxSubtask: Codable, Hashable, Sendable {
    public var title: String
    public var minutes: Int?

    public init(title: String, minutes: Int? = nil) {
        self.title = title
        self.minutes = minutes
    }
}

public struct BoxFields: Codable, Hashable, Sendable {
    // Time
    public var title: String?
    /// ISO date-time, `yyyy-MM-dd HH:mm`, `HH:mm` (on `day`, else today), or `now`.
    public var start: String?
    public var end: String?
    /// `yyyy-MM-dd`: the day for `HH:mm` times and for `skip`.
    public var day: String?
    /// A category id ("work.studying") or a path ("Work › Extracurricular › Volleyball"); missing nodes are created.
    public var category: String?
    public var topics: [String]?
    public var note: String?
    public var repeats: DayRule?
    public var from: String?
    public var until: String?
    /// Open time (a spare, lunch): you're there, but light work can be planned in it.
    public var open: Bool?
    /// "notify", "notify:10", "alarm:30", "alarm@end", "none".
    public var alert: String?
    /// A task ref: this entry is time for that task.
    public var task: String?
    // Tasks
    public var due: String?
    public var minutes: Int?
    public var kind: String?
    public var difficulty: Int?
    public var importance: Int?
    public var maxMinutesPerDay: Int?
    /// v1.6 B5: every session of the task is this long.
    public var sessionMinutes: Int?
    public var firstStep: String?
    public var subtasks: [BoxSubtask]?
    public var subtaskMinutes: Int?
    /// Not scheduled before this (`yyyy-MM-dd` or a time).
    public var notBefore: String?
    // Rules
    public var text: String?
    public var said: String?
    public var limits: PlannerLimits?
    // Side ops (`BoxSideOps`): mood 1-5 with energy, a Screen Time reading.
    public var mood: Int?
    public var energy: Int?
    public var screen: BoxScreen?
    // Goals (I2): target minutes (or a count of tasks), per "day" / "week", at most instead of at least.
    public var target: Int?
    public var period: String?
    public var atMost: Bool?
    /// A category's colour (K1: "make volleyball green"), a `Palette` name.
    public var colour: String?

    public init(title: String? = nil, start: String? = nil, end: String? = nil, day: String? = nil, category: String? = nil,
                topics: [String]? = nil, note: String? = nil, repeats: DayRule? = nil, from: String? = nil,
                until: String? = nil, open: Bool? = nil, alert: String? = nil, task: String? = nil, due: String? = nil,
                minutes: Int? = nil, kind: String? = nil, difficulty: Int? = nil, importance: Int? = nil,
                maxMinutesPerDay: Int? = nil, sessionMinutes: Int? = nil, firstStep: String? = nil, notBefore: String? = nil, text: String? = nil,
                said: String? = nil, limits: PlannerLimits? = nil, mood: Int? = nil, energy: Int? = nil, screen: BoxScreen? = nil,
                target: Int? = nil, period: String? = nil, atMost: Bool? = nil, colour: String? = nil,
                subtasks: [BoxSubtask]? = nil, subtaskMinutes: Int? = nil) {
        self.colour = colour
        self.target = target
        self.period = period
        self.atMost = atMost
        self.mood = mood
        self.energy = energy
        self.screen = screen
        self.title = title
        self.start = start
        self.end = end
        self.day = day
        self.category = category
        self.topics = topics
        self.note = note
        self.repeats = repeats
        self.from = from
        self.until = until
        self.open = open
        self.alert = alert
        self.task = task
        self.due = due
        self.minutes = minutes
        self.kind = kind
        self.difficulty = difficulty
        self.importance = importance
        self.maxMinutesPerDay = maxMinutesPerDay
        self.sessionMinutes = sessionMinutes
        self.firstStep = firstStep
        self.subtasks = subtasks
        self.subtaskMinutes = subtaskMinutes
        self.notBefore = notBefore
        self.text = text
        self.said = said
        self.limits = limits
    }
}

public struct BoxOp: Codable, Hashable, Sendable {
    public enum Noun: String, Codable, CaseIterable, Sendable { case entry, task, rule, setting, mood, screen_time, query, goal, place, category, quick_start, schedule }
    public enum Verb: String, Codable, CaseIterable, Sendable {
        case add, change, remove, start, stop, skip, confirm, done, drop, move, tidy
    }

    public var noun: Noun
    public var verb: Verb
    /// `e…`, `e…@yyyy-MM-dd`, `t…`, `u…`.
    public var ref: String?
    public var fields: BoxFields

    public init(_ noun: Noun, _ verb: Verb, ref: String? = nil, _ fields: BoxFields = BoxFields()) {
        self.noun = noun
        self.verb = verb
        self.ref = ref
        self.fields = fields
    }
}

/// An op waiting for your Approve / Decline, with why.
public struct HeldOp: Hashable, Sendable {
    public var op: BoxOp
    public var why: String

    public init(op: BoxOp, why: String) {
        self.op = op
        self.why = why
    }
}

/// What the box's turn did, line by line, plus what Undo needs.
public struct BoxReceipt: Hashable, Sendable {
    public var lines: [String] = []
    public var warnings: [String] = []
    public var problems: [String] = []
    public var held: [HeldOp] = []
    /// Entries as they were before this turn (nil = didn't exist). Undo restores these.
    public var before: [UUID: Entry?] = [:]
    public var rulesBefore: [UUID: Rule?] = [:]
    public var tasksBefore: [UUID: WorkItem?] = [:]
    public var categoriesBefore: CategoryTree?
    var quickStartsBefore: QuickStarts?
    public var dayRulesBefore: DayRuleBook?
    public var goalsBefore: [Goal]?
    public var placesBefore: PlaceBook?
    var plannedRemoved: [Entry] = []
    var taskRecordsBefore: [UUID: TaskRecord?] = [:]
    public init() {}

    /// v1.5 C4: the reply follows what actually happened, not the model's text. When nothing it asked for worked, the
    /// reply says so; when some of it failed, what failed is added.
    public func honest(_ reply: String, asked ops: Int) -> String {
        if !held.isEmpty {
            let waiting = "Waiting for your approval: " + held.map(\.why).joined(separator: "; ") + "."
            return (lines.isEmpty ? "" : "Other changes were applied. ")
                + waiting + (problems.isEmpty ? "" : " " + problems.joined(separator: " "))
        }
        guard !problems.isEmpty else { return ModelText.clean(reply) }
        let failed = problems.joined(separator: " ")
        if lines.isEmpty && held.isEmpty && ops > 0 { return "That didn't work: \(failed)" }
        return (reply.isEmpty ? "" : reply + " ") + "But this didn't work: \(failed)"
    }
}

/// The parts of `AppState` the box works on.
public struct BoxState: Sendable {
    public var entries: [Entry]
    public var rules: [Rule]
    public var items: [WorkItem]
    public var taskHistory = TaskHistory()
    public var learned = LearnedModel()
    public var quickStarts = QuickStarts()
    public var categories: CategoryTree
    public var dayRules: DayRuleBook
    public var sleepFloorMinutes: Int
    /// v1.2 I2 / E3: goals, places, and where you are now (the open visit) for "this is the library".
    public var goals: [Goal] = []
    public var places = PlaceBook()
    public var here: PlaceVisit?
    /// The planner's future entries (shown in the context with refs). Editing or removing one makes it yours.
    public var planned: [Entry] = []
    public var categoryRules = CategoryRules()

    public init(entries: [Entry] = [], rules: [Rule] = [], items: [WorkItem] = [], categories: CategoryTree = CategoryTree(),
                dayRules: DayRuleBook = DayRuleBook(), sleepFloorMinutes: Int = 420) {
        self.entries = entries
        self.rules = rules
        self.items = items
        self.categories = categories
        self.dayRules = dayRules
        self.sleepFloorMinutes = sleepFloorMinutes
    }
}

public enum BoxApplier {
    /// Removing or overwriting this much of your own logged time needs your Approve.
    public static let approvalMinutes = 60

    /// Applies ops in order. With `approved`, held ops are applied too (you tapped Approve).
    public static func apply(_ ops: [BoxOp], to s: inout BoxState, now: Date, calendar cal: Calendar,
                             approved: Bool = false) -> BoxReceipt {
        var ctx = Ctx(now: now, cal: cal)
        for op in ops {
            var trial = s
            var tctx = ctx
            tctx.apply(op, &trial)
            if !approved, let why = risk(before: s, after: trial, op: op, now: now) {
                ctx.r.held.append(HeldOp(op: op, why: why))
                continue
            }
            s = trial
            ctx = tctx
        }
        return ctx.r
    }

    /// Why a change needs your Approve, if it does.
    static func risk(before: BoxState, after: BoxState, op: BoxOp, now: Date) -> String? {
        let afterIds = Set(after.entries.map(\.id))
        if let gone = before.entries.first(where: { $0.repeats != nil && !afterIds.contains($0.id) }) {
            return "Removes “\(gone.title)” every time it repeats"
        }
        func ownPast(_ es: [Entry], only ids: Set<UUID>) -> Int {
            // Skipped is gone; confirmed is still there (a "yes" must never look like a removal).
            es.filter { $0.source == .you && $0.repeats == nil && ids.contains($0.id) && !$0.marks.values.contains(.skipped) }
                .reduce(0) { $0 + max(0, Int((min($1.end ?? now, now).timeIntervalSince($1.start)) / 60)) }
        }
        let cutoff = now.addingTimeInterval(-2 * 3600)
        let revised = Dictionary(after.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let existing = Set(before.entries.filter { e in
            guard e.source == .you, e.repeats == nil else { return true }
            if op.verb == .stop, e.isRunning { return false }
            guard op.verb == .change, op.noun == .entry, e.isRunning || (e.end ?? .distantPast) >= cutoff,
                  let next = revised[e.id], next.start >= e.start,
                  (next.end ?? now) <= (e.end ?? now),
                  next.title == e.title, next.category == e.category,
                  !next.marks.values.contains(.skipped) else { return true }
            return false
        }.map(\.id))
        let lost = ownPast(before.entries, only: existing) - ownPast(after.entries, only: existing)
        if lost >= approvalMinutes { return "Removes or replaces \(minutesLabel(lost)) you logged" }
        let oldAlarms = Set(before.entries.filter { $0.alert?.kind == .alarm }.map(\.id))
        if let a = after.entries.first(where: { $0.alert?.kind == .alarm && !oldAlarms.contains($0.id) }) {
            return "Adds a full-screen alarm for “\(a.title)”"
        }
        return nil
    }

    /// Puts back everything a receipt changed.
    public static func undo(_ r: BoxReceipt, in s: inout BoxState) {
        for (id, old) in r.before {
            s.entries.removeAll { $0.id == id }
            if let old { s.entries.append(old) }
        }
        for (id, old) in r.rulesBefore {
            s.rules.removeAll { $0.id == id }
            if let old { s.rules.append(old) }
        }
        for (id, old) in r.tasksBefore {
            s.items.removeAll { $0.id == id }
            if let old { s.items.append(old) }
        }
        if let t = r.categoriesBefore { s.categories = t }
        if let q = r.quickStartsBefore { s.quickStarts = q }
        if let b = r.dayRulesBefore { s.dayRules = b }
        if let g = r.goalsBefore { s.goals = g }
        let plannedIds = Set(s.planned.map(\.id))
        s.planned += r.plannedRemoved.filter { !plannedIds.contains($0.id) }
        for (id, old) in r.taskRecordsBefore {
            s.taskHistory.records.removeAll { $0.id == id }
            if let old { s.taskHistory.add(old) }
        }
        if let p = r.placesBefore { s.places = p }
    }

    struct Ctx {
        let now: Date
        let cal: Calendar
        var r = BoxReceipt()

        // MARK: Snapshots

        mutating func snapAll(_ old: [Entry], _ new: [Entry]) {
            let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for e in new where oldById[e.id] != e && r.before[e.id] == nil { r.before[e.id] = .some(oldById[e.id]) }
            let newIds = Set(new.map(\.id))
            for e in old where !newIds.contains(e.id) && r.before[e.id] == nil { r.before[e.id] = .some(e) }
        }
        mutating func snapTask(_ id: UUID, _ s: BoxState) {
            if r.tasksBefore[id] == nil { r.tasksBefore[id] = .some(s.items.first { $0.id == id }) }
        }

        // MARK: Parsing

        func dayDate(_ f: BoxFields) -> Date { f.day.flatMap { DayKeys.date($0, cal) } ?? cal.startOfDay(for: now) }

        func time(_ v: String?, _ f: BoxFields) -> Date? {
            guard let v = v?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
            if v.lowercased() == "now" { return now }
            if !v.contains("-"), let t = ClockText.timeOfDay(v) {
                return cal.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: dayDate(f))
            }
            if v.count == 10, let d = DayKeys.date(v, cal) { return d }
            return AIMapper.parseDate(v, timeZone: cal.timeZone)
        }

        /// A bare clock end ("07:00") before the start is the next morning: "sleep 23:00–07:00".
        func end(_ v: String?, after start: Date, _ f: BoxFields) -> Date? {
            guard let e = time(v, f) else { return nil }
            let bare = v.map { !$0.contains("-") && ClockText.timeOfDay($0.trimmingCharacters(in: .whitespaces)) != nil } ?? false
            return bare && e < start ? cal.date(byAdding: .day, value: 1, to: e) : e
        }

        /// A due date without a time is the end of that day ("due 2026-12-15" isn't midnight the night before).
        func dueDate(_ v: String?, _ f: BoxFields) -> Date? {
            guard let v = v?.trimmingCharacters(in: .whitespaces), v.count == 10, let d = DayKeys.date(v, cal) else { return time(v, f) }
            return Days.endOfDay(d, cal)
        }

        func dayOnly(_ v: String?) -> Date? { v.flatMap { DayKeys.date(String($0.prefix(10)), cal) } }

        func alert(_ v: String?) -> Alert?? {
            guard let raw = v?.lowercased().trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
            if raw == "none" || raw == "off" { return .some(nil) }
            let edge: Alert.Edge = raw.contains("@end") ? .end : .start
            let base = raw.replacingOccurrences(of: "@end", with: "").replacingOccurrences(of: "@start", with: "")
            let parts = base.split(separator: ":")
            guard let k = parts.first.flatMap({ Alert.Kind(rawValue: String($0)) }) else { return nil }
            // An alarm only gets here through Approve (`risk` holds new ones), so it's approved.
            return .some(Alert(k, edge: edge, minutesBefore: parts.count > 1 ? Int(parts[1]) ?? 0 : 0, approved: k == .alarm))
        }

        func task(_ ref: String?, _ s: BoxState) -> Int? {
            guard let ref, let p = EntryRef.parse(ref), p.kind == .task else { return nil }
            let hits = s.items.indices.filter { EntryRef.matches(p, s.items[$0].id) }
            return hits.count == 1 ? hits[0] : nil
        }

        /// A category id, or a path created as needed (depth ≤3; the taxonomy pass tidies later).
        mutating func category(_ raw: String?, fallback: CategoryID, _ s: inout BoxState) -> CategoryID {
            guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return fallback }
            if let hit = s.categories.resolve(raw) { return hit.id }
            var parent: CategoryID?
            for n in CategoryTree.pathNames(raw) {
                let hit = parent.flatMap { s.categories.find(n, under: $0) } ?? (parent == nil ? s.categories.resolve(n) : nil)
                if let hit { parent = hit.id; continue }
                if r.categoriesBefore == nil { r.categoriesBefore = s.categories }
                guard let made = s.categories.add(n, under: parent) else { break }
                r.lines.append("New category \(s.categories.pathText(made.id))")
                parent = made.id
            }
            return parent ?? fallback
        }

        mutating func problem(_ p: String) { r.problems.append(p) }

        func span(_ e: Entry) -> String { TimeLog.span(e, cal) }

        // MARK: Dispatch

        mutating func apply(_ op: BoxOp, _ s: inout BoxState) {
            switch (op.noun, op.verb) {
            case (.entry, .add): addEntry(op.fields, &s)
            case (.entry, .change): changeEntry(op, &s)
            case (.entry, .remove): removeEntry(op, &s)
            case (.entry, .skip): skip(op, &s)
            case (.entry, .confirm): confirm(op, &s)
            case (.entry, .start), (.task, .start): start(op, &s)
            case (.entry, .stop), (.task, .stop): stop(op.fields, &s)
            case (.task, .add): addTask(op.fields, &s)
            case (.task, .change), (.task, .done), (.task, .drop): changeTask(op, &s)
            case (.task, .remove): removeTask(op, &s)
            case (.rule, .add): addRule(op.fields, &s)
            case (.rule, .change), (.rule, .remove): changeRule(op, &s)
            case (.goal, .add), (.goal, .change), (.goal, .remove): goal(op, &s)
            case (.place, .add), (.place, .change), (.place, .remove): place(op, &s)
            case (.category, .add), (.category, .change), (.category, .remove), (.category, .move): categoryOp(op, &s)
            case (.schedule, .tidy): tidy(op.fields, &s)
            default: problem("\(op.noun.rawValue) \(op.verb.rawValue) isn't handled here")
            }
        }

        mutating func tidy(_ fields: BoxFields, _ s: inout BoxState) {
            let day = dayDate(fields)
            let range = Days.dayInterval(day, cal)
            let old = s.entries
            let all = old + s.planned.filter { p in !old.contains { $0.id == p.id } }
            let visible = Days.expand(all, in: range, now: now, book: s.dayRules, calendar: cal, keepWorkedPlans: true)
            let shown = Dictionary(grouping: visible, by: { $0.entry.id })
            let routines = [CategoryTree.sleep, CategoryTree.windDown, CategoryTree.gettingReady]
            func duplicate(_ e: Entry) -> Bool {
                e.source == .plan && e.repeats == nil && routines.contains(e.category)
                    && e.start < range.end && (e.end ?? e.start) > range.start && shown[e.id] == nil
            }
            r.plannedRemoved += s.planned.filter(duplicate)
            s.planned.removeAll(where: duplicate)
            s.entries = old.flatMap { e -> [Entry] in
                if duplicate(e) { return [] }
                guard e.repeats == nil, let end = e.end, e.start < range.end, end > range.start,
                      e.source == .sensor, e.marks.isEmpty, !e.filedByYou,
                      s.categories.isUnder(e.category, CategoryTree.scrolling) else { return [e] }
                return (shown[e.id] ?? []).enumerated().map { i, part in
                    var updated = e
                    updated.start = part.start
                    updated.end = part.end
                    if i > 0 { updated.id = Entry.sensorId("trim|\(e.id)|\(part.start.timeIntervalSince1970)") }
                    return updated
                }
            }
            snapAll(old, s.entries)
            if r.before.isEmpty && r.plannedRemoved.isEmpty { r.lines.append("No plan or sensor duplicates left on that day") }
            else { r.lines.append("Tidied plan and sensor overlaps on \(DayKeys.key(day, cal))") }
        }

        // MARK: Entries

        mutating func addEntry(_ f: BoxFields, _ s: inout BoxState) {
            guard let title = f.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
                  let start = time(f.start, f) else { return problem("An entry needs a title and a start") }
            let end = end(f.end, after: start, f)
            // end == start is a moment (an alarm, a reminder): it shows on the day but counts no time.
            if let end, end < start { return problem("“\(title)” ends before it starts") }
            let matched = f.task == nil && f.repeats == nil ? TaskMatch.task(for: title, in: s.items) : nil
            let ti = task(f.task, s) ?? matched.flatMap { item in s.items.firstIndex { $0.id == item.id } }
            let button = ti == nil && f.repeats == nil ? TaskMatch.button(for: title, in: s.quickStarts.live) : nil
            let fallback = ti.flatMap { s.items[$0].category } ?? button?.category ?? CategoryTree.other
            let running = end == nil && f.repeats == nil && start <= now
            var cat = category(f.category, fallback: fallback, &s)
            if let ti { cat = s.categories.purposeNode(for: cat, item: s.items[ti]) }
            let canonical = ti.map { s.items[$0].title }
                ?? button.flatMap { f.category == nil || $0.category == cat ? $0.title : nil } ?? title
            var e = Entry(title: String(canonical.prefix(120)), start: start,
                          end: running ? nil : (end ?? start.addingTimeInterval(1800)),
                          category: cat, topics: f.topics ?? [], note: originalNote(for: title, canonical: canonical, note: f.note),
                          taskId: ti.map { s.items[$0].id }, open: f.open ?? false, source: .you, createdAt: now)
            if let rep = f.repeats { e.repeats = Repeat(rep, from: dayOnly(f.from), until: dayOnly(f.until)) }
            if case .some(let a) = alert(f.alert) { e.alert = a }
            let old = s.entries
            e = TimeLog.endingSleepBeforeNextLog(e, entries: old, now: now, calendar: cal)
            if running {
                r.lines += TimeLog.start(e, at: start, now: now, entries: &s.entries, calendar: cal).lines
            } else {
                let lr = TimeLog.insert(e, now: now, entries: &s.entries, calendar: cal)
                r.lines.append((start < now && e.repeats == nil ? "Logged " : "Added ") + "\(e.title) \(span(e))"
                               + (e.repeats.map { ", \($0.days.text(cal))" } ?? "") + " · \(s.categories.pathText(e.category))")
                r.lines += lr.lines
            }
            snapAll(old, s.entries)
            sleepCheck(e, s)
        }

        func find(_ ref: String?, _ s: BoxState) -> (Int, DayKey?)? {
            guard let ref, let hit = EntryRef.resolve(ref, in: s.entries) else { return nil }
            return (hit.index, hit.occurrence)
        }

        /// A ref, adopting a planned entry first if that's what it names (it's yours from now on).
        mutating func find(_ ref: String?, _ s: inout BoxState) -> (Int, DayKey?)? {
            if let hit = find(ref, s) { return hit }
            guard let ref, let p = EntryRef.parse(ref), p.kind == .entry else { return nil }
            let hits = s.planned.indices.filter { EntryRef.matches(p, s.planned[$0].id) }
            guard hits.count == 1 else { return nil }
            var e = s.planned.remove(at: hits[0])
            r.plannedRemoved.append(e)
            e.source = .you
            e.createdAt = now
            r.before[e.id] = .some(nil)
            s.entries.append(e)
            return (s.entries.count - 1, p.occurrence)
        }

        mutating func changeEntry(_ op: BoxOp, _ s: inout BoxState) {
            // A failed change leaves a planned block planned: `find` may adopt it, so snapshot before.
            let old = s.entries, oldPlanned = s.planned, oldRemoved = r.plannedRemoved, oldBefore = r.before
            func fail(_ p: String, _ s: inout BoxState) {
                s.entries = old
                s.planned = oldPlanned
                r.plannedRemoved = oldRemoved
                r.before = oldBefore
                problem(p)
            }
            guard var (i, occ) = find(op.ref, &s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
            var f = op.fields
            // A bare "09:53" in a change means that time on the entry's own day (or the occurrence's), not today.
            if f.day == nil { f.day = occ ?? DayKeys.key(s.entries[i].start, cal) }
            // One occurrence of a series, or a calendar event: it becomes your own entry, the original is skipped.
            if s.entries[i].source == .calendar && occ == nil { occ = DayKeys.key(s.entries[i].start, cal) }
            if let key = occ {
                if s.entries[i].repeats != nil {
                    guard let one = Days.detach(&s.entries[i], occurrence: key, calendar: cal, now: now) else {
                        return fail("“\(s.entries[i].title)” doesn't happen on \(key)", &s)
                    }
                    s.entries.append(one)
                    i = s.entries.count - 1
                } else if s.entries[i].source == .calendar {
                    var one = s.entries[i]
                    s.entries[i].marks[key] = .skipped
                    one.id = UUID()
                    one.source = .you
                    one.marks = [:]
                    s.entries.append(one)
                    i = s.entries.count - 1
                } else {
                    occ = nil
                }
            }
            var e = s.entries[i]
            if let t = f.title { e.title = String(t.prefix(120)) }
            if let st = time(f.start, f) {
                // Moving keeps the length unless an end is given. Something that already happened keeps its end:
                // "actually it started at 3:30" corrects the start, it doesn't move the whole stretch.
                let len = (e.end ?? st).timeIntervalSince(e.start)
                let happened = (e.end ?? .distantFuture) <= now && e.repeats == nil && occ == nil
                e.start = st
                if e.end != nil && !happened { e.end = st.addingTimeInterval(len) }
            }
            if let en = end(f.end, after: e.start, f) { e.end = en }
            if let end = e.end, end <= e.start { return fail("“\(e.title)” would end before it starts", &s) }
            if f.category != nil { e.category = category(f.category, fallback: e.category, &s) }
            if let t = f.topics { e.topics = t }
            if let n = f.note { e.note = n }
            if let rep = f.repeats { e.repeats = Repeat(rep, from: dayOnly(f.from) ?? e.repeats?.from, until: dayOnly(f.until)) }
            else if let u = f.until, e.repeats != nil { e.repeats?.until = dayOnly(u) }
            if let o = f.open { e.open = o }
            if case .some(let a) = alert(f.alert) { e.alert = a }
            if f.task != nil { e.taskId = task(f.task, s).map { s.items[$0].id } }
            // Moving a planned block makes it yours: the planner works around it from now on. A sensor or Health
            // entry you re-time is yours too, so the next read doesn't put the old times back.
            if e.source == .plan || ((e.source == .sensor || e.source == .health) && (f.start != nil || f.end != nil)) {
                e.source = .you
                e.createdAt = now
            }
            e = TimeLog.endingSleepBeforeNextLog(e, entries: s.entries, now: now, calendar: cal)
            s.entries[i] = e
            if e.source == .you && e.repeats == nil {
                s.entries.remove(at: i)
                r.lines += TimeLog.insert(e, now: now, entries: &s.entries, calendar: cal).lines
            }
            snapAll(old, s.entries)
            r.lines.append("Changed \(e.title)" + (occ.map { " on \($0)" } ?? "") + " to \(span(e))")
            sleepCheck(e, s)
        }

        mutating func removeEntry(_ op: BoxOp, _ s: inout BoxState) {
            guard let (i, occ) = find(op.ref, &s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
            let e = s.entries[i]
            let old = s.entries
            if e.source == .calendar || (occ != nil && e.repeats != nil) {
                let key = occ ?? DayKeys.key(e.start, cal)
                s.entries[i].marks[key] = .skipped
                r.lines.append(e.source == .calendar ? "Hid \(e.title) on \(key) (it's still in Calendar)" : "Skipped \(e.title) on \(key)")
            } else if e.source == .sensor || e.source == .health {
                // v1.8: an automatic log you delete stays deleted: the next read of the same signal finds it rejected.
                s.entries[i].marks[DayKeys.key(e.start, cal)] = .skipped
                r.lines.append("Removed \(e.title) \(span(e))")
            } else {
                s.entries.remove(at: i)
                r.lines.append("Removed \(e.title)" + (e.repeats == nil ? " \(span(e))" : " (every time)"))
            }
            snapAll(old, s.entries)
        }

        /// `skip` by ref (one occurrence: it didn't / won't happen) or by category and day ("no school Friday").
        mutating func skip(_ op: BoxOp, _ s: inout BoxState) {
            let f = op.fields
            let old = s.entries
            if let ref = op.ref {
                guard let (i, occ) = find(ref, &s) else { return problem("Couldn't find entry \(ref)") }
                let key = occ ?? Days.key(s.entries[i], on: dayDate(f), cal)
                s.entries[i].marks[key] = .skipped
                snapAll(old, s.entries)
                return r.lines.append("Skipped \(s.entries[i].title) on \(key)")
            }
            guard let raw = f.category, let cat = s.categories.resolve(raw)?.id else {
                return problem("Skip needs an entry, or a category and a day")
            }
            if r.dayRulesBefore == nil { r.dayRulesBefore = s.dayRules }
            let refs = Days.skip(category: cat, on: dayDate(f), entries: &s.entries, tree: s.categories,
                                 book: &s.dayRules, now: now, calendar: cal)
            snapAll(old, s.entries)
            let day = DayKeys.key(dayDate(f), cal)
            r.lines.append(refs.isEmpty ? "Nothing in \(s.categories.pathText(cat)) on \(day) to skip"
                                        : "\(s.categories.pathText(cat)) skipped on \(day) (\(refs.count))")
        }

        /// Yes to assumed time.
        mutating func confirm(_ op: BoxOp, _ s: inout BoxState) {
            if let ref = op.ref, find(ref, s) == nil, let hit = EntryRef.resolve(ref, in: s.planned) {
                let key = hit.occurrence ?? DayKeys.key(s.planned[hit.index].start, cal)
                s.planned[hit.index].marks[key] = .confirmed
                return r.lines.append("Confirmed \(s.planned[hit.index].title) on \(key)")
            }
            guard let (i, occ) = find(op.ref, s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
            let old = s.entries
            let key = occ ?? DayKeys.key(s.entries[i].start, cal)
            s.entries[i].marks[key] = .confirmed
            snapAll(old, s.entries)
            r.lines.append("Confirmed \(s.entries[i].title) on \(key)")
        }

        func originalNote(for title: String, canonical: String, note: String?) -> String? {
            guard title.plainKey != canonical.plainKey else { return note }
            return [note, title].compactMap { $0 }.joined(separator: " · ")
        }

        mutating func start(_ op: BoxOp, _ s: inout BoxState) {
            let original = op.fields.title
            var f = op.fields
            if op.noun == .task, f.task == nil { f.task = op.ref }
            var ti = task(f.task, s)
            if let t = f.task, ti == nil { return problem("Couldn't find task \(t)") }
            // v1.6 A4: starting something named like an open task ("reading frankenstein") starts that task.
            if ti == nil, let t = f.title, TaskMatch.button(for: t, in: s.quickStarts.live)?.edited != true,
               let hit = TaskMatch.task(for: t, in: s.items) {
                ti = s.items.firstIndex { $0.id == hit.id }
                f.title = hit.title
                if hit.category != nil { f.category = nil }
            }
            guard let title = f.title ?? ti.map({ s.items[$0].title }), !title.isEmpty else { return problem("Start what?") }
            let at = min(time(f.start, f) ?? now, now)
            let button = ti == nil ? TaskMatch.button(for: title, in: s.quickStarts.live) : nil
            let fallback = ti.map { s.items[$0].category ?? CategoryTree.studying } ?? button?.category ?? CategoryTree.other
            var cat = category(f.category, fallback: fallback, &s)
            if let ti { cat = s.categories.purposeNode(for: cat, item: s.items[ti]) }
            let canonical = button.flatMap { f.category == nil || $0.category == cat ? $0.title : nil } ?? title
            let e = Entry(title: canonical, start: at, end: nil, category: cat,
                          topics: f.topics ?? [], note: originalNote(for: original ?? title, canonical: canonical, note: f.note), taskId: ti.map { s.items[$0].id }, source: .you, createdAt: now)
            let old = s.entries
            r.lines += TimeLog.start(e, at: at, now: now, entries: &s.entries, calendar: cal).lines
            snapAll(old, s.entries)
        }

        mutating func stop(_ f: BoxFields, _ s: inout BoxState, minimumDuration: TimeInterval = TimeLog.mistapSeconds) {
            guard TimeLog.running(s.entries) != nil else { return problem("Nothing is running") }
            let old = s.entries
            r.lines += TimeLog.stop(at: min(time(f.end, f) ?? now, now), entries: &s.entries,
                                    calendar: cal, minimumDuration: minimumDuration).lines
            snapAll(old, s.entries)
        }

        // MARK: Tasks

        mutating func addTask(_ f: BoxFields, _ s: inout BoxState) {
            guard let title = f.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
                  let due = dueDate(f.due, f) else { return problem("A task needs a title and a due time") }
            var item = WorkItem(title: String(title.prefix(120)), kind: f.kind.flatMap(TaskKind.init(rawValue:)) ?? .other,
                                due: due, estimateMinutes: f.minutes, importance: f.importance ?? 3,
                                difficulty: f.difficulty ?? 2, topics: f.topics ?? [], notes: f.note, source: .ai, createdAt: now)
            item.category = f.category.map { s.categories.purposeNode(for: category($0, fallback: CategoryTree.studying, &s), item: item) }
            item.maxMinutesPerDay = f.maxMinutesPerDay
            item.sessionMinutes = f.sessionMinutes.flatMap { $0 > 0 ? max(Planner.minChunk, $0) : nil }
            item.firstStep = f.firstStep
            item.notBefore = time(f.notBefore, f)
            // v1.6 B2: the same work due the same day (the calendar's test and "study for the test") is one task.
            if let j = TaskMatch.twin(of: item, in: s.items, calendar: cal) {
                snapTask(s.items[j].id, s)
                var t = s.items[j]
                if let m = f.minutes {
                    let total = t.source == .calendar ? max(5, m) : max(t.estimateMinutes, m)
                    if total != t.estimateMinutes { t.reviseEstimate(total) }
                }
                if t.category == nil { t.category = item.category }
                t.maxMinutesPerDay = item.maxMinutesPerDay ?? t.maxMinutesPerDay
                t.sessionMinutes = item.sessionMinutes ?? t.sessionMinutes
                t.firstStep = item.firstStep ?? t.firstStep
                t.notBefore = item.notBefore ?? t.notBefore
                s.items[j] = t
                setSubtasks(f, parent: t, &s)
                return r.lines.append("Added to \(t.title), \(minutesLabel(t.estimateMinutes))")
            }
            r.tasksBefore[item.id] = .some(nil)
            s.items.append(item)
            setSubtasks(f, parent: item, &s)
            r.lines.append("Task: \(item.title), \(minutesLabel(item.estimateMinutes)), due \(DateFormatter.local("EEE d MMM H:mm", cal).string(from: due))")
        }

        mutating func changeTask(_ op: BoxOp, _ s: inout BoxState) {
            guard let i = task(op.ref, s) else { return problem("Couldn't find task \(op.ref ?? "?")") }
            snapTask(s.items[i].id, s)
            let f = op.fields
            switch op.verb {
            case .done, .drop:
                if op.verb == .done, let running = TimeLog.running(s.entries), running.taskId == s.items[i].id,
                   now.timeIntervalSince(running.start) < TimeLog.taskDoneSeconds {
                    stop(BoxFields(), &s)
                    r.lines.append("Stopped \(s.items[i].title); the task is still open")
                    return
                }
                finishTask(i, done: op.verb == .done, why: f.note, &s)
                return
            default: break
            }
            var t = s.items[i]
            // v1.5: "it isn't actually done" puts a finished or cleared task back.
            if ["reopen", "open", "not done"].contains(f.text?.lowercased() ?? "") {
                guard !t.isOpen else { return }
                reopenTask(i, &s)
                if let parent = t.parentId, let j = s.items.firstIndex(where: { $0.id == parent && $0.isDone }) {
                    reopenTask(j, &s)
                }
                return r.lines.append("Reopened: \(t.title)")
            }
            if let v = f.title { t.title = String(v.prefix(120)) }
            if let v = dueDate(f.due, f) { t.due = v }
            if let v = f.minutes { t.reviseEstimate(v) }
            if let v = f.kind.flatMap(TaskKind.init(rawValue:)) { t.kind = v }
            if let v = f.difficulty { t.difficulty = max(1, min(3, v)) }
            if let v = f.importance { t.importance = max(1, min(5, v)) }
            if let v = f.maxMinutesPerDay { t.maxMinutesPerDay = v > 0 ? v : nil }
            if let v = f.sessionMinutes { t.sessionMinutes = v > 0 ? max(Planner.minChunk, v) : nil }
            if let v = f.firstStep { t.firstStep = v.isEmpty ? nil : v }
            if let v = f.notBefore { t.notBefore = v.isEmpty ? nil : time(v, f) }
            if let v = f.note { t.notes = v }
            if let v = f.topics { t.topics = v }
            if let c = f.category { t.category = s.categories.purposeNode(for: category(c, fallback: CategoryTree.studying, &s), item: t) }
            s.items[i] = t
            setSubtasks(f, parent: t, &s)
            r.lines.append("Changed task \(t.title)")
        }

        mutating func setSubtasks(_ fields: BoxFields, parent: WorkItem, _ s: inout BoxState) {
            guard fields.subtasks != nil || fields.subtaskMinutes != nil else { return }
            guard parent.parentId == nil, parent.isOpen else { return problem("Subtasks need an open parent task") }
            let each = fields.subtaskMinutes.map { max(5, $0) }
            if let each {
                for i in s.items.indices where s.items[i].parentId == parent.id && s.items[i].isOpen {
                    snapTask(s.items[i].id, s)
                    s.items[i].reviseEstimate(each)
                }
                if fields.subtasks == nil && !s.items.contains(where: { $0.parentId == parent.id && $0.isOpen }) {
                    problem("No open subtasks on \(parent.title)")
                }
            }
            let specs = (fields.subtasks ?? []).prefix(30)
            let share = max(5, parent.estimateMinutes / max(1, specs.count))
            for spec in specs {
                let title = String(spec.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                guard !title.plainKey.isEmpty else { continue }
                if let i = s.items.firstIndex(where: { $0.parentId == parent.id && $0.title.plainKey == title.plainKey }) {
                    guard s.items[i].isOpen, let minutes = spec.minutes else { continue }
                    snapTask(s.items[i].id, s)
                    s.items[i].reviseEstimate(minutes)
                } else {
                    var item = WorkItem(title: title, kind: parent.kind, subject: parent.subject, due: parent.due,
                                        estimateMinutes: spec.minutes ?? each ?? share, importance: parent.importance,
                                        difficulty: parent.difficulty, parentId: parent.id, topics: parent.topics,
                                        source: .ai, createdAt: now, color: parent.color)
                    item.category = parent.category
                    item.notBefore = parent.notBefore
                    snapTask(item.id, s)
                    s.items.append(item)
                    r.lines.append("Subtask: \(title), \(minutesLabel(item.estimateMinutes))")
                }
            }
        }

        mutating func finishTask(_ i: Int, done: Bool, why: String?, _ s: inout BoxState) {
            let target: TaskState = done ? .done : .dropped
            guard s.items[i].state != target else { return }
            let id = s.items[i].id
            snapTask(id, s)
            if TimeLog.running(s.entries)?.taskId == id { stop(BoxFields(), &s, minimumDuration: done ? TimeLog.taskDoneSeconds : TimeLog.mistapSeconds) }
            let old = s.entries
            r.plannedRemoved += s.planned.filter { $0.taskId == id && Sessions.isUnworkedPlan($0) }
            Sessions.clearPlanned(of: id, in: &s.entries)
            Sessions.clearPlanned(of: id, in: &s.planned)
            snapAll(old, s.entries)
            s.items[i].state = target
            s.items[i].doneAt = now
            let t = s.items[i]
            snapTaskRecord(id, s)
            let record = TaskHistory.record(t, why: why, entries: s.entries, now: now, calendar: cal)
            s.taskHistory.add(record)
            if done, let parent = t.parentId, !s.items.contains(where: { $0.parentId == parent && $0.isOpen }),
               let j = s.items.firstIndex(where: { $0.id == parent }) {
                finishTask(j, done: true, why: nil, &s)
            }
            r.lines.append("\(done ? "Done" : "Dropped"): \(t.title)")
        }

        mutating func snapTaskRecord(_ id: UUID, _ s: BoxState) {
            if r.taskRecordsBefore[id] == nil {
                r.taskRecordsBefore[id] = .some(s.taskHistory.records.first { $0.id == id })
            }
        }

        mutating func reopenTask(_ i: Int, _ s: inout BoxState) {
            let id = s.items[i].id
            snapTask(id, s)
            snapTaskRecord(id, s)
            s.items[i].state = .open
            s.items[i].doneAt = nil
            s.taskHistory.records.removeAll { $0.id == id }
        }

        /// A task and its steps; their unworked planned sessions go too (logged time stays in the log).
        mutating func removeTask(_ op: BoxOp, _ s: inout BoxState) {
            guard let i = task(op.ref, s) else { return problem("Couldn't find task \(op.ref ?? "?")") }
            let id = s.items[i].id
            r.lines.append("Deleted task \(s.items[i].title)")
            let ids = Set(s.items.filter { $0.id == id || $0.parentId == id }.map(\.id))
            for t in ids { snapTask(t, s) }
            let old = s.entries
            r.plannedRemoved += s.planned.filter { $0.taskId.map(ids.contains) == true && Sessions.isUnworkedPlan($0) }
            for t in ids {
                Sessions.clearPlanned(of: t, in: &s.entries)
                Sessions.clearPlanned(of: t, in: &s.planned)
            }
            snapAll(old, s.entries)
            s.items.removeAll { ids.contains($0.id) }
        }

        // MARK: Rules

        mutating func addRule(_ f: BoxFields, _ s: inout BoxState) {
            guard let text = f.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty, let limits = f.limits,
                  !limits.isEmpty else { return problem("A rule needs text and what it changes in the planner") }
            let rule = Rule(text: text, said: f.said, from: dayOnly(f.from), until: dayOnly(f.until), days: f.repeats,
                            limits: limits.clamped, createdAt: now)
            r.rulesBefore[rule.id] = .some(nil)
            s.rules.append(rule)
            r.lines.append("Rule: \(text)" + (rule.until.map { " (until \(DayKeys.key($0, cal)))" } ?? ""))
        }

        mutating func changeRule(_ op: BoxOp, _ s: inout BoxState) {
            guard let raw = op.ref, let p = EntryRef.parse(raw), p.kind == .rule,
                  let i = s.rules.indices.first(where: { EntryRef.matches(p, s.rules[$0].id) }) else {
                return problem("Couldn't find rule \(op.ref ?? "?")")
            }
            if r.rulesBefore[s.rules[i].id] == nil { r.rulesBefore[s.rules[i].id] = .some(s.rules[i]) }
            if op.verb == .remove {
                r.lines.append("Removed rule: \(s.rules[i].text)")
                s.rules.remove(at: i)
                return
            }
            let f = op.fields
            if let t = f.text { s.rules[i].text = t }
            if let u = f.until { s.rules[i].until = dayOnly(u) }
            if let fr = f.from { s.rules[i].from = dayOnly(fr) }
            if let d = f.repeats { s.rules[i].days = d }
            if let l = f.limits { s.rules[i].limits = l.clamped }
            r.lines.append("Rule changed: \(s.rules[i].text)")
        }

        // MARK: Goals (I2)

        mutating func goal(_ op: BoxOp, _ s: inout BoxState) {
            let f = op.fields
            if r.goalsBefore == nil { r.goalsBefore = s.goals }
            if op.verb != .add {
                guard let ref = op.ref, let i = s.goals.firstIndex(where: { Ref.matches(ref, prefix: "g", full: $0.id.uuidString) }) else {
                    return problem("Couldn't find goal \(op.ref ?? "?")")
                }
                if op.verb == .remove { r.lines.append("Removed goal: \(s.goals[i].title)"); s.goals.remove(at: i); return }
                if let t = f.target ?? f.minutes { s.goals[i].target = max(0, t) }
                if let p = f.period.flatMap(Goal.Period.init(rawValue:)) { s.goals[i].period = p }
                if let m = f.atMost { s.goals[i].direction = m ? .atMost : .atLeast }
                if let t = f.title { s.goals[i].title = t }
                s.goals[i].origin = .you
                return r.lines.append("Goal: \(describe(s.goals[i], s))")
            }
            guard let raw = f.category?.trimmingCharacters(in: .whitespaces), !raw.isEmpty, let target = f.target ?? f.minutes else {
                return problem("A goal needs what it counts (category) and a target")
            }
            let measure: Goal.Measure
            var title = f.title
            if raw.lowercased() == "tasks" { measure = .tasksDone; title = title ?? "Tasks done" }
            else if let g = CategoryGroup(rawValue: raw.lowercased()) { measure = .group(g); title = title ?? g.title }
            else {
                let c = category(raw, fallback: CategoryTree.other, &s)
                measure = .category(c)
                title = title ?? s.categories.node(c)?.name ?? raw
            }
            let g = Goal(title: title ?? raw, measure: measure, period: f.period.flatMap(Goal.Period.init(rawValue:)) ?? .day, target: target,
                         direction: f.atMost == true ? .atMost : .atLeast, origin: .you, createdAt: now)
            s.goals.removeAll { $0.measure == g.measure && $0.period == g.period && $0.direction == g.direction }
            s.goals.append(g)
            r.lines.append("Goal: \(describe(g, s))")
        }

        func describe(_ g: Goal, _ s: BoxState) -> String {
            let amount = g.isCount ? "\(g.target)" : minutesLabel(g.target)
            return "\(g.title) \(g.direction == .atMost ? "at most" : "at least") \(amount) a \(g.period.rawValue)"
        }

        // MARK: Places (E3)

        mutating func place(_ op: BoxOp, _ s: inout BoxState) {
            if r.placesBefore == nil { r.placesBefore = s.places }
            let name = op.fields.title?.trimmingCharacters(in: .whitespaces)
            switch op.verb {
            case .add:
                guard let name, !name.isEmpty else { return problem("A place needs a name") }
                guard let v = s.here else { return problem("I don't know where you are right now (location is off or hasn't settled)") }
                if s.places.place(for: v) == nil { s.places.cluster([PlaceVisit(latitude: v.latitude, longitude: v.longitude, arrival: v.arrival,
                                                                                departure: v.arrival.addingTimeInterval(PlaceBook.minStay))], now: now) }
                guard let p = s.places.place(for: v) else { return problem("Couldn't make a place here") }
                s.places.name(p.id, name)
                r.lines.append("Named this place \(name)")
            case .change, .remove:
                guard let ref = op.ref, let p = s.places.places.first(where: { Ref.matches(ref, prefix: "p", full: $0.id.uuidString) }) else {
                    return problem("Couldn't find place \(op.ref ?? "?")")
                }
                if op.verb == .remove {
                    let old = s.entries
                    s.places.forget(p.id, entries: &s.entries)
                    snapAll(old, s.entries)
                    return r.lines.append("Forgot \(p.title)")
                }
                guard let name, !name.isEmpty else { return problem("Rename \(p.title) to what?") }
                s.places.name(p.id, name)
                r.lines.append("Renamed \(p.title) to \(name)")
            default: problem("place \(op.verb.rawValue) isn't handled here")
            }
        }

        // MARK: Categories (C3): yours once you've said so

        mutating func categoryOp(_ op: BoxOp, _ s: inout BoxState) {
            let f = op.fields
            if r.categoriesBefore == nil { r.categoriesBefore = s.categories }
            switch op.verb {
            case .add:
                let path = [f.category, f.title].compactMap { $0 }.joined(separator: " › ")
                let id = category(path, fallback: CategoryTree.other, &s)
                if let i = s.categories.nodes.firstIndex(where: { $0.id == id }) { s.categories.nodes[i].yours = true }
            case .move:
                guard let raw = op.ref ?? f.title, let destination = f.category.flatMap(s.categories.resolve) else {
                    return problem("A category move needs a category or activity name and an existing destination")
                }
                let node = s.categories.resolve(raw)
                var trial = s.categories
                let title = node?.name ?? raw
                let id: CategoryID
                if let node, !TaxonomyPass.seedIds.contains(node.id) {
                    let descendants = trial.nodes.filter { trial.isUnder($0.id, node.id) }
                    let height = descendants.map { trial.depth($0.id) - trial.depth(node.id) }.max() ?? 0
                    guard !trial.isUnder(destination.id, node.id), trial.depth(destination.id) + 1 + height <= CategoryTree.maxDepth,
                          trial.find(node.name, under: destination.id).map({ $0.id == node.id }) != false,
                          let i = trial.nodes.firstIndex(where: { $0.id == node.id }) else {
                        return problem("Can't move \(node.name) there")
                    }
                    trial.nodes[i].parentId = destination.id
                    let ids = Set(descendants.map(\.id))
                    for j in trial.nodes.indices where ids.contains(trial.nodes[j].id) {
                        trial.nodes[j].group = destination.group
                    }
                    trial.nodes[i].yours = true
                    id = node.id
                } else if let made = trial.add(title, under: destination.id, yours: true),
                          node == nil {
                    id = made.id
                } else { return problem("Can't move \(title) there") }
                s.categories = trial
                let old = s.entries
                for i in s.entries.indices where s.entries[i].source == .you && s.entries[i].title.plainKey == title.plainKey {
                    s.entries[i].category = id
                    s.entries[i].filedByYou = true
                }
                if let button = s.quickStarts.button(for: title) {
                    if r.quickStartsBefore == nil { r.quickStartsBefore = s.quickStarts }
                    s.quickStarts.recategorise(button.id, to: id)
                }
                snapAll(old, s.entries)
                r.lines.append("Moved \(title) to \(s.categories.pathText(id))")
            case .change:
                guard let id = op.ref.flatMap({ s.categories.resolve($0)?.id }),
                      let i = s.categories.nodes.firstIndex(where: { $0.id == id }) else { return problem("Couldn't find category \(op.ref ?? "?")") }
                if let t = f.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty { s.categories.nodes[i].name = t }
                if let c = f.colour?.lowercased().trimmingCharacters(in: .whitespaces), !c.isEmpty { s.categories.nodes[i].colour = c }
                if let p = f.category {
                    let parent = category(p, fallback: CategoryTree.other, &s)
                    guard !s.categories.isUnder(parent, id), s.categories.depth(parent) + 1 <= CategoryTree.maxDepth else {
                        return problem("Can't put \(s.categories.nodes[i].name) there")
                    }
                    s.categories.nodes[i].parentId = parent
                    s.categories.nodes[i].group = s.categories.node(parent)?.group ?? s.categories.nodes[i].group
                }
                s.categories.nodes[i].yours = true
                r.lines.append("Category: \(s.categories.pathText(id))")
            case .remove:
                guard let id = op.ref.flatMap({ s.categories.resolve($0)?.id }) else {
                    return problem("Couldn't find category \(op.ref ?? "?")")
                }
                guard !TaxonomyPass.seedIds.contains(id) else { return problem("\(s.categories.pathText(id)) is one the app needs") }
                let into = category(f.category, fallback: s.categories.node(id)?.parentId ?? CategoryTree.other, &s)
                guard into != id, !s.categories.isUnder(into, id) else { return problem("Merge it into what?") }
                let old = s.entries
                for t in s.items where t.category == id { snapTask(t.id, s) }
                if r.quickStartsBefore == nil { r.quickStartsBefore = s.quickStarts }
                if r.goalsBefore == nil { r.goalsBefore = s.goals }
                let name = s.categories.pathText(id)
                s.categories.retire(id, into: into)
                CategoryRetire.remap([id: into], entries: &s.entries, items: &s.items, quickStarts: &s.quickStarts,
                                     goals: &s.goals, rules: &s.categoryRules)
                snapAll(old, s.entries)
                r.lines.append("Merged \(name) into \(s.categories.pathText(into))")
            default: problem("category \(op.verb.rawValue) isn't handled here")
            }
        }

        // MARK: Sleep floor (applied, with a warning)

        mutating func sleepCheck(_ e: Entry, _ s: BoxState) {
            guard s.categories.isUnder(e.category, CategoryTree.sleep), let end = e.end else { return }
            let m = Int(end.timeIntervalSince(e.start) / 60)
            if m < s.sleepFloorMinutes {
                r.warnings.append("That's \(minutesLabel(m)) of sleep, under your \(minutesLabel(s.sleepFloorMinutes)) floor")
            }
        }
    }
}
