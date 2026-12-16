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
    public enum Noun: String, Codable, CaseIterable, Sendable { case entry, task, rule, setting, mood, screen_time, query, goal, place, category, quick_start, schedule, term }
    public enum Verb: String, Codable, CaseIterable, Sendable {
        case add, change, remove, start, stop, skip, confirm, done, drop, move, tidy
    }

    public var noun: Noun
    public var verb: Verb
    /// `e…` (`@yyyy-MM-dd` for one day), `t…`, `u…`, `g…`, `p…`, or a category or start button by name.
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
    /// Entries this turn made that look like an open task: one chip each ("Count toward …?").
    public var links: [TaskLinkSuggestion] = []
    /// Entries as they were before this turn (nil = didn't exist). Undo restores these.
    public var before: [UUID: Entry?] = [:]
    public var rulesBefore: [UUID: Rule?] = [:]
    public var tasksBefore: [UUID: WorkItem?] = [:]
    public var categoriesBefore: CategoryTree?
    var quickStartsBefore: QuickStarts?
    public var dayRulesBefore: DayRuleBook?
    public var goalsBefore: [Goal]?
    public var placesBefore: PlaceBook?
    public var termsBefore: [Term]?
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
    /// v2.1 §13 Q4: school terms (seasons), read from a calendar you uploaded or pasted.
    public var terms: [Term] = []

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
        if let t = r.termsBefore { s.terms = t }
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
            case (.term, .add), (.term, .change), (.term, .remove): term(op, &s)
            default: problem("\(op.noun.rawValue) \(op.verb.rawValue) isn't handled here")
            }
        }
    }
}
