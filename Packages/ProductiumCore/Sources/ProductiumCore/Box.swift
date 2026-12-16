import Foundation

// v1.2 O6: the box's request and answer. `BoxPrompt.system` (fixed, so the server's cache holds), `BoxContext.make`
// (the days themselves, with refs: what the model sees is what it can edit), `BoxSchema.result` (the forced tool's
// input) and `BoxResult.read` (lenient decoding: one bad op never loses the others). `BoxApplier` applies the ops.

public struct BoxResult: Hashable, Sendable {
    public var ops: [BoxOp]
    public var reply: String
    public var revisePrevious: Bool
    /// What the model couldn't do and why (Part T: goes to telemetry, v1.3's backlog).
    public var gap: String?
    public var facts: [AboutMeFact]
    public var queries: [TimeQuery]
    /// Ops that didn't decode, as text, for telemetry.
    public var unreadable: [String]

    public init(ops: [BoxOp], reply: String, gap: String? = nil, facts: [AboutMeFact] = [], queries: [TimeQuery] = [],
                unreadable: [String] = [], revisePrevious: Bool = false) {
        self.ops = ops
        self.reply = ModelText.clean(reply)
        self.revisePrevious = revisePrevious
        self.gap = gap
        self.facts = facts
        self.queries = queries
        self.unreadable = unreadable
    }

    /// `timeZone` is the app's: dates inside day rules ("on": ["2026-11-20"]) are local days.
    public static func read(_ res: AIResponse, timeZone: TimeZone = .current) -> BoxResult? {
        for c in res.candidates { if let r = read(c, timeZone: timeZone) { return r } }
        // No tool call means no changes: prose only stands when it asks the student something.
        let prose = ModelText.clean(res.text)
        guard res.candidates.isEmpty, prose.contains("?"), prose.filter(\.isLetter).count >= 3, !prose.contains("{") else { return nil }
        return BoxResult(ops: [], reply: String(prose.prefix(600)))
    }

    public static func read(_ v: JSONValue, timeZone: TimeZone = .current) -> BoxResult? {
        guard case .object(let o) = v else { return nil }
        let dec = decoder(timeZone)
        func decode<T: Decodable>(_ t: T.Type, _ j: JSONValue) -> T? {
            (try? JSONEncoder().encode(j)).flatMap { try? dec.decode(T.self, from: $0) }
        }
        var ops: [BoxOp] = [], bad: [String] = []
        if case .array(let raw)? = o["ops"] {
            for item in raw {
                let n = normalise(item)
                // "minutes": "90" and the like: fitted to the schema before the op is given up on.
                if let op = decode(BoxOp.self, n) ?? decode(BoxOp.self, StructuredRepair.coerce(n, to: BoxSchema.op)) {
                    ops.append(op)
                } else {
                    bad.append(item.compactText)
                }
            }
        }
        var reply = ""
        if case .string(let r)? = o["reply"] { reply = ModelText.clean(r) }
        var gap: String?
        if case .string(let g)? = o["gap"], !g.trimmingCharacters(in: .whitespaces).isEmpty { gap = g }
        var facts: [AboutMeFact] = [], queries: [TimeQuery] = []
        if case .array(let fs)? = o["facts"] { facts = fs.compactMap { try? $0.decode(AboutMeFact.self) }.filter { !$0.text.isEmpty } }
        if case .array(let qs)? = o["queries"] { queries = qs.compactMap { decode(TimeQuery.self, $0) } }
        let revise = o["revise_previous"] == .bool(true)
        guard revise || !reply.isEmpty || !ops.isEmpty || !queries.isEmpty else { return nil }
        return BoxResult(ops: ops, reply: reply, gap: gap, facts: facts, queries: queries, unreadable: bad, revisePrevious: revise)
    }

    /// Dates the model writes: "yyyy-MM-dd" (a local day), or a local / ISO date-time.
    public static func decoder(_ tz: TimeZone) -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            if let n = try? c.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: n) }
            let s = try c.decode(String.self)
            if s.count == 10 {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = tz
                if let day = DayKeys.date(s, cal) { return day }
            }
            if let date = AIMapper.parseDate(s, timeZone: tz) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unreadable date \(s)")
        }
        return d
    }

    /// Fields written beside `noun` / `verb` instead of under `fields` are moved under it; nulls are dropped.
    static func normalise(_ v: JSONValue) -> JSONValue {
        guard case .object(let raw) = v else { return v }
        var op: [String: JSONValue] = [:], fields: [String: JSONValue] = [:]
        for (k, val) in raw {
            if case .null = val { continue }
            switch k {
            case "fields": if case .object(let f) = val { for (fk, fv) in f { if case .null = fv { continue }; fields[fk] = fv } }
            case "noun", "verb", "ref": op[k] = val
            default: fields[k] = fields[k] ?? val
            }
        }
        op["fields"] = .object(fields)
        return .object(op)
    }
}

extension JSONValue {
    var compactText: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

public enum BoxSchema {
    static let str = Schemas.str, int = Schemas.int
    static let bool: JSONValue = .object(["type": .string("boolean")])
    static let anyObject: JSONValue = .object(["type": .string("object")])
    static func arr(_ of: JSONValue) -> JSONValue { Schemas.arr(of) }
    /// Every property optional, nothing else allowed.
    static func open(_ props: [String: JSONValue]) -> JSONValue { Schemas.obj(props, required: []) }

    public static let fields: JSONValue = open([
        "title": str, "start": str, "end": str, "day": str, "category": str, "topics": arr(str), "note": str,
        "repeats": anyObject, "from": str, "until": str, "open": bool, "alert": str, "task": str,
        "due": str, "minutes": int, "kind": Schemas.strEnum(TaskKind.allCases.map(\.rawValue)), "difficulty": int,
        "importance": int, "maxMinutesPerDay": int, "sessionMinutes": int, "firstStep": str, "notBefore": str,
        "subtasks": arr(Schemas.obj(["title": str, "minutes": int], required: ["title"])), "subtaskMinutes": int,
        "text": str, "said": str, "limits": anyObject, "mood": int, "energy": int, "target": int, "period": str, "atMost": bool, "colour": str,
    ])

    public static let op: JSONValue = Schemas.obj([
        "noun": Schemas.strEnum(BoxOp.Noun.allCases.filter { $0 != .screen_time }.map(\.rawValue)),
        "verb": Schemas.strEnum(BoxOp.Verb.allCases.map(\.rawValue)),
        "ref": str,
        "fields": fields,
    ], required: ["noun", "verb"])

    public static let fact: JSONValue = Schemas.obj(["section": str, "text": str, "replaces": str], required: ["text"])

    public static let query: JSONValue = Schemas.obj([
        "id": str,
        "range": open(["last": str, "preset": str, "from": str, "to": str]),
        "filter": open(["categories": arr(str), "groups": arr(str), "topics": arr(str), "tasks": arr(str), "titles": arr(str),
                        "weekdays": arr(int), "hours": arr(int), "confirmedOnly": bool]),
        "groupBy": Schemas.strEnum(TimeQueryEngine.groupings.sorted()),
        "measure": Schemas.strEnum(TimeQueryEngine.measures.sorted()),
        "compare": Schemas.strEnum(["previous", "none"]),
        "chart": Schemas.strEnum(["ring", "bar", "stackedBar", "line", "heatmap", "number", "table"]),
    ], required: ["id", "range"])

    public static let result: JSONValue = Schemas.obj([
        "ops": arr(op), "reply": str, "revise_previous": bool, "gap": str, "queries": arr(query), "facts": arr(fact),
    ], required: ["ops", "reply"])
}

// MARK: - Context

public struct BoxContextInput: Sendable {
    public var now: Date
    public var calendar: Calendar
    /// Its `planned` (the planner's future entries, `PlanEntries.from`) show as planned.
    public var state: BoxState
    public var aboutMe: String
    public var settings: String
    /// H2: how tasks of each kind usually end (`TaskHistory.summary`).
    public var trackRecord: [String] = []
    /// v2.0 §5.5: what the app knows, so the Box can answer "why is Thursday heavy?" and change the plan: each
    /// day's budget and queue, what's short, today's mood, and why Next is next.
    public var plan: Plan?
    public var mood: MoodEntry?
    public var next: NextAction?
    public var standing: String?

    public init(now: Date, calendar: Calendar, state: BoxState, aboutMe: String = "", settings: String = "") {
        self.now = now
        self.calendar = calendar
        self.state = state
        self.aboutMe = aboutMe
        self.settings = settings
    }
}

public enum BoxContext {
    /// Yesterday, today and the next 7 days.
    public static let daysBack = 1, daysAhead = 7

    public static func make(_ c: BoxContextInput) -> String {
        let w = Sections(c)
        return (w.header() + w.series() + w.days() + w.plan() + w.tasks() + w.goals() + w.terms() + w.places() + w.rules() + w.categories())
            .joined(separator: "\n")
    }

    /// The context's sections, in the order `make` writes them.
    struct Sections {
        let c: BoxContextInput
        let cal: Calendar, now: Date, s: BoxState
        let hm: DateFormatter, dayF: DateFormatter, dt: DateFormatter

        init(_ c: BoxContextInput) {
            self.c = c
            cal = c.calendar
            now = c.now
            s = c.state
            hm = DateFormatter.local("HH:mm", c.calendar)
            dayF = DateFormatter.local("EEE yyyy-MM-dd", c.calendar)
            dt = DateFormatter.local("EEE MM-dd HH:mm", c.calendar)
        }

        func f(_ p: String) -> DateFormatter { DateFormatter.local(p, cal) }
        func parity(_ d: Date) -> String {
            let rotation = Rotation.day(d, entries: s.entries, tree: s.categories, book: s.dayRules, calendar: cal).map { ", Day \($0)" } ?? ""
            return (cal.component(.day, from: d) % 2 == 1 ? "odd date" : "even date") + rotation
        }
        func path(_ id: CategoryID) -> String { s.categories.pathText(id) }
        func task(_ id: UUID?) -> String { id.map { " task " + Ref.task($0) } ?? "" }

        func header() -> [String] {
            var l: [String] = []
            l.append("Now: \(f("EEE yyyy-MM-dd HH:mm").string(from: now)) (\(cal.timeZone.identifier), \(parity(now)))")
            if !c.settings.isEmpty { l.append("Settings: \(c.settings)") }
            l.append("About the student: \(c.aboutMe.isEmpty ? "nothing yet" : c.aboutMe)")
            if let r = TimeLog.running(s.entries) {
                l.append("Running now: \(EntryRef.entry(r.id)) \"\(r.title)\" since \(hm.string(from: r.start)) · \(path(r.category))\(task(r.taskId))")
            } else {
                l.append("Running now: nothing")
            }
            if let m = c.mood {
                l.append("Mood today: \(m.mood)/5\(m.energy.map { ", energy \($0)/5" } ?? "") at \(hm.string(from: m.at))\(m.note.map { " (\($0.prefix(80)))" } ?? "")")
            }
            return l
        }

        /// v2.0: the plan as it is: minutes per day and an order, no clock times for work.
        func plan() -> [String] {
            guard let p = c.plan, let days = p.days, !days.isEmpty else { return [] }
            var l = ["Plan (required work is a budget of minutes per day and an order to take it in, with no clock times; "
                     + "today's budget is its share less what's done; changing a task's due, minutes, notBefore or maxMinutesPerDay re-levels it):"]
            for (i, d) in days.enumerated() where i == 0 || d.share > 0 {
                guard i <= BoxContext.daysAhead else { break }
                let queue = d.queue.map { "\(Ref.task($0.itemId)) \"\($0.title)\" \($0.minutes)m\($0.isReview ? " review" : "")" }.joined(separator: "; ")
                let head = i == 0 ? "today: share \(d.share)m, done \(d.done)m, left \(d.left)m"
                    + (d.moved > 0 ? ", \(d.moved)m moved to later days (the day took free time)" : "") : "\(dayF.string(from: d.day)): \(d.share)m"
                l.append("  \(head) of a usual \(d.cap)m\(d.isStretched ? " (over: unmet work spread here)" : "")\(queue.isEmpty ? "" : " · \(queue)")")
            }
            for d in FitDecisions.make(plan: p, items: s.items, now: now) {
                l.append("  Short: \(Ref.task(d.id)) \"\(d.title)\" \(d.minutes)m before \(dt.string(from: d.deadline)) (needs a decision: trim, more time, or drop)")
            }
            if let open = p.open, !open.isEmpty {
                l.append("  When ahead (no deadline, outside the budget): " + open.prefix(5).map { "\(Ref.task($0.itemId)) \"\($0.title)\"" }.joined(separator: "; "))
            }
            if let standing = c.standing { l.append("  Standing: \(standing)") }
            if let n = c.next { l.append("  Next: \"\(n.title)\" \(n.minutes)m, because: \(n.reason)") }
            if !p.warnings.isEmpty { l.append("  Notes: " + p.warnings.map(\.message).joined(separator: " | ")) }
            return l
        }

        func series() -> [String] {
            var l: [String] = []
            func clock(_ d: Date) -> TimeInterval { d.timeIntervalSince(cal.startOfDay(for: d)) }
            let series = s.entries.filter { $0.repeats != nil }.sorted { (clock($0.start), $0.title) < (clock($1.start), $1.title) }
            if !series.isEmpty {
                l.append("Repeating (change the series by its ref; one day of it by ref@yyyy-MM-dd):")
                for e in series {
                    let r = e.repeats!
                    var line = "- \(EntryRef.entry(e.id)) \(hm.string(from: e.start))–\((e.end).map { hm.string(from: $0) } ?? "?") \"\(e.title)\" \(r.days.text(cal))"
                    if let u = r.until { line += " until \(DayKeys.key(u, cal))" }
                    line += " · \(path(e.category))\(e.open ? " [open time]" : "")\(task(e.taskId))\(BoxContext.alert(e.alert))"
                    l.append(line)
                }
            }
            return l
        }

        func days() -> [String] {
            var l: [String] = []
            let today = cal.startOfDay(for: now)
            l.append("Days (past entries are assumed unless confirmed; planned = the planner's, moving one makes it yours; "
                     + "a repeating entry is listed on a day only when that day differs from its series; planned ones are shown through tomorrow):")
            for i in -BoxContext.daysBack...BoxContext.daysAhead {
                let day = cal.date(byAdding: .day, value: i, to: today)!
                // v2.0 §5.5: each series is sent once (above), not once a day; routines planned further out add nothing.
                let occ = Days.on(day, s.entries + s.planned, now: now, book: s.dayRules, calendar: cal, includeSkipped: true)
                    .filter { cal.isDate($0.start, inSameDayAs: day) }
                    .filter { o in
                        if o.entry.repeats != nil { return o.mark != nil || o.running }
                        return o.source != .plan || i <= 1
                    }
                let label = i == 0 ? " (today)" : i == 1 ? " (tomorrow)" : i == -1 ? " (yesterday)" : ""
                l.append("\(dayF.string(from: day)), \(parity(day))\(label):\(occ.isEmpty ? " nothing" : "")")
                for o in occ {
                    var flags: [String] = []
                    if o.mark == .skipped { flags.append("skipped") }
                    if o.running { flags.append("running") }
                    if o.source == .plan { flags.append("planned") }
                    if o.source == .calendar { flags.append("calendar") }
                    if o.source == .sensor { flags.append("sensor") }
                    if o.entry.open { flags.append("open") }
                    if o.end <= now && o.mark != .skipped && !o.running {
                        if o.isPlannedSession { flags.append("not started") }
                        else if o.assumed { flags.append("assumed") }
                        else if o.mark == .confirmed { flags.append("confirmed") }
                    }
                    let cat = o.entry.repeats == nil ? " · \(path(o.category))" : ""
                    l.append("  \(o.ref) \(hm.string(from: o.start))–\(o.running ? "now" : hm.string(from: o.end)) \(o.title)\(cat)\(task(o.taskId))\(flags.isEmpty ? "" : " [" + flags.joined(separator: ", ") + "]")")
                }
            }
            return l
        }

        func tasks() -> [String] {
            var l: [String] = []
            let open = s.items.filter(\.isOpen).sorted { $0.due < $1.due }
            l.append("Open tasks:\(open.isEmpty ? " none" : "")")
            for t in open {
                var line = "- \(Ref.task(t.id)) \"\(t.title)\" due \(dt.string(from: t.due)) · \(minutesLabel(t.estimateMinutes))"
                let left = TaskProgress.remaining(t, entries: s.entries, now: now)
                if left < t.estimateMinutes { line += " (about \(minutesLabel(left)) left)" }
                line += " · \(t.kind.rawValue), difficulty \(t.difficulty), importance \(t.importance)"
                if let m = t.maxMinutesPerDay { line += ", max \(minutesLabel(m))/day" }
                if let m = t.sessionMinutes { line += ", sessions \(minutesLabel(m))" }
                if let nb = t.notBefore { line += ", not before \(dt.string(from: nb))" }
                if let c = t.category { line += " · \(path(c))" }
                if let fs = t.firstStep { line += " · first step: \(fs)" }
                if let parent = t.parentId { line += " · subtask of \(Ref.task(parent))" }
                if t.source == .calendar { line += " · from Calendar" }
                l.append(line)
            }
            let recent = s.items.filter { !$0.isOpen && ($0.doneAt ?? .distantPast) > now.addingTimeInterval(-3 * 86400) }
            if !recent.isEmpty {
                l.append("Recently closed: " + recent.map { "\(Ref.task($0.id)) \"\($0.title)\" \($0.state.rawValue)" }.joined(separator: "; "))
            }
            if !c.trackRecord.isEmpty { l.append("Track record: " + c.trackRecord.joined(separator: "; ")) }
            return l
        }

        func goals() -> [String] {
            guard !s.goals.isEmpty else { return [] }
            return ["Goals: " + s.goals.map { g in
                let p = Goals.progress(g, entries: s.entries, tree: s.categories, items: s.items, now: now, book: s.dayRules,
                                       calendar: cal)
                return "\(g.ref) \(p.line) (\(g.period.rawValue))"
            }.joined(separator: "; ")]
        }

        func terms() -> [String] {
            guard !s.terms.isEmpty else { return [] }
            return ["Terms: " + s.terms.map { t in
                "\(t.name) \(dayF.string(from: t.start))–\(dayF.string(from: cal.date(byAdding: .day, value: -1, to: t.end) ?? t.end))"
            }.joined(separator: "; ")]
        }

        func places() -> [String] {
            let here = s.here.flatMap { s.places.place(for: $0) }
            let named = s.places.places.filter { $0.name != nil || $0.id == here?.id }
            guard !named.isEmpty || s.here != nil else { return [] }
            return ["Places: " + (named.map { "\($0.ref) \($0.title)\($0.id == here?.id ? " (here)" : "")" }
                + (s.here != nil && here == nil ? ["(here: an unnamed spot)"] : [])).joined(separator: "; ")]
        }

        func rules() -> [String] {
            let rules = Rules.active(s.rules, at: now, calendar: cal)
            guard !rules.isEmpty else { return [] }
            return ["Rules:"] + rules.map { r in
                "- \(r.ref) \(r.text)\(r.days.map { " (\($0.text(cal)))" } ?? "")\(r.until.map { " until \(DayKeys.key($0, cal))" } ?? "")"
            }
        }

        func categories() -> [String] {
            var l = ["Categories (id name):"]
            func walk(_ parent: CategoryID?, _ depth: Int) {
                for n in s.categories.children(parent).sorted(by: { $0.name < $1.name }) {
                    l.append(String(repeating: "  ", count: depth) + "\(n.id) \(n.name)")
                    walk(n.id, depth + 1)
                }
            }
            walk(nil, 0)
            return l
        }
    }

    static func alert(_ a: Alert?) -> String {
        guard let a else { return "" }
        return " [\(a.kind.rawValue)\(a.minutesBefore > 0 ? " \(a.minutesBefore)m before" : "")\(a.edge == .end ? " the end" : "")]"
    }
}

// MARK: - Prompt

public enum BoxPrompt {
    /// Fixed text: the server's cache and session depend on it staying byte-identical.
    public static func system() -> String {
        """
        Productium tracks time and plans around deadlines. Read the context; always call the tool with ordered ops \
        and a brief, concrete reply. Entries can be past, running (one at a time), planned or repeating. \
        e1a2b3c names an entry or series; e1a2b3c@2026-11-20 names one occurrence. Past classes, calendar entries \
        and planned routines are assumed unless confirmed; "not started" study never counts as done. Tasks (t…) \
        have a due and minutes; the planner respects maxMinutesPerDay, notBefore, difficulty and open time (light \
        work only). Rules (u…) set temporary wake, windDownMinutes, capacityFactor, maxBlockMinutes, noStudyAfter, \
        mute or muteAll. The app asks for approval before big removals or new alarms; send the op.

        Ops: {noun, verb, ref?, fields}:
        - entry add: title, start, end (no end + start now or earlier = running), category, topics, note, repeats, \
        from, until, open, alert, task. entry change (ref, or ref@date for one day only): any of those. entry remove \
        (a series ref removes all of it; ref@date or a calendar event just that day). entry skip (ref or ref@date: \
        didn't / won't happen; or fields category + day to skip everything in it that day). entry confirm (ref@date: \
        yes, it happened). entry start (title, category) / entry stop (end?).
        - task add: title, due, minutes, kind, difficulty 1-3, importance 1-5, category, maxMinutesPerDay, \
        sessionMinutes, notBefore, firstStep, topics, note, subtasks [{title,minutes?}]. task change (ref): same fields; subtaskMinutes sets each open subtask's time; text "reopen" undoes done. task start / done / drop / remove (ref).
        - rule add: text, said, from, until, repeats (which days), limits. rule change / remove (ref).
        - schedule tidy (day defaults to today): clear overlapping planned routines and sensor duplicates, never logged time.
        - quick_start add: title or category, optional topics. For a start button, never create a task.
        - quick_start change/remove: ref = the existing button's title; change includes the new title.
        - setting change: title = the setting (lasting wake "7:30"/"9:00 free days", sleep "9h", dinner "19:30", assumeRoutines and planSleep "false" to stop assuming wind-down and sleep (approval), \
        nudgeLevel…), text = value. \
        mood add: mood 1-5, energy, note.
        - goal add: category (or "tasks"), target (min or count), period day|week, atMost; change/remove. place add: title \
        (names where they are); change title / remove. category add (title, category=parent) / change (ref=id; title, \
        category=parent, colour) / move (ref=category or activity name; category=destination, also files past logs) / remove (ref; category=merge into).
        Formats: start / end / due "HH:mm" with day "yyyy-MM-dd" (or "yyyy-MM-dd HH:mm", or "now"); dates \
        "yyyy-MM-dd". category: an id from the list, or a path "Work › Extracurricular › Volleyball" (missing levels \
        are created, at most 3 deep). repeats is a day rule: {"weekdays":[2,3,4,5,6]} (1=Sun..7=Sat), \
        {"dateParity":"odd"}, {"all":[rule, rule]}, {"not":rule}, {"on":["2026-11-20"]}, \
        {"weekParity":{"anchor":"2026-11-16","odd":false}}, {"nthOf":{"sequence":"school","mod":2,"eq":0}}. \
        alert: "notify", "notify:10" (minutes before), "alarm:30", "alarm@end", "none".

        How to say things:
        - Use the school weekdays in Settings when given; if none, don't assume weekdays for a timetable.
        - Timetable: one repeating entry per period under School › subject, with period numbers and spares/lunch open. \
        Separate series for A/B or odd/even days. Fill the day; keep period lengths when swapping.
        - "X is due in class / at my data period": use the start of that day's occurrence from the context.
        - Pushing a task to another day: notBefore that day (it keeps its due date). If its due is before then, \
        change due instead. "Only N minutes a day" is maxMinutesPerDay on the one task; never split a task into copies.
        - "Each is 2 hours" after adding subtasks means subtaskMinutes:120 on the parent. Time for a task ("2 hours total, tonight and tomorrow", "each session 1.5 h"): change the task (minutes, \
        notBefore, due, sessionMinutes) and the planner places it. Add an entry with task only for a time they name.
        - A routine every day ("dinners at 7:30 now") is one setting change, never an entry change per day.
        - Start a bare activity name ("cs club") now, using the known title, capitalization and category. \
        Match obvious typos to known titles ("meida" → Media). Use task start for an open task.
        - "Past N minutes were X": entry add from now minus N minutes to now, not entry start.
        - "Done X": finish an open task or stop X if it's running. Otherwise log completed X from the most recent \
        finished log's end to now; if there's no gap, ask. Never move another logged entry's start or end to fit X.
        - An immediate correction ("no", "don't trim sleep", "undo that") to the preceding turn sets revise_previous:true \
        if the preceding turn can be undone. The app first undoes it, then applies your replacement ops (only refs \
        that existed before that turn). Re-send any changes to keep; for a pure reversal send no ops. Never save corrections as facts or settings.
        - "Didn't do X" / "no X tomorrow": skip that entry (or that day of it). Changing one day of a series: change \
        ref@date. A calendar event is never edited in Calendar: skip it here, or change it (it becomes the student's own).
        - Logging the past: entry add with start and end, filed in the closest category. Use the context: "end of \
        school" is when today's last class ends; "my usual walk" is how long the last ones took.
        - "From X to now/current" with a new activity starts it at X; leave it running (no end).
        - "Got home, ate, showered, then math at 6": entry add per thing in order, rough ranges from the last commute's \
        end to the next start.
        - What happens on the side (music, babysitting) goes in note; one active entry at a time. \
        Scrolling is Unproductive › Scrolling whatever the app.
        - School calendar or syllabus: term add (title, start, end = last day) per term, task add per assignment.
        - For "X should be under Y", use category move. A standing preference ("spares are for easy work") becomes fields (open time, task difficulty), not a rule.
        - A task like ones the track record says they drop: say so with its numbers; set a small firstStep.

        queries (optional), when asked about their time: {id "q1", range {last "28d" | preset "this week" | from, to}, \
        filter {categories, groups, topics, tasks, titles, weekdays, hours, confirmedOnly}, groupBy, measure, compare \
        "previous", chart}. Never write numbers about their time yourself: write {q1.total}, {q1.avgPerDay}, \
        {q1.top}, {q1.rows}, {q1.days}, {q1.previous}, {q1.change} in the reply and the app fills them in. "Math \
        class" is the category School › Math; "math" overall is topics ["math"].
        facts (optional): what they said about themselves or their life (section Stated).
        gap (optional): only if you couldn't do part of it: what and why.
        reply: 1–3 short sentences about what the ops do or one clarifying question. Disclose guesses. Write reply \
        first; it shows while ops arrive.
        """
    }
}

// MARK: - One turn

public enum BoxTurn {
    public static func completedActivity(_ op: BoxOp, text: String, entries: [Entry], now: Date) -> BoxOp? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1)
        guard words.count == 2, words[0].lowercased() == "done",
              words[1].allSatisfy({ $0.isLetter || $0.isNumber || " -'’.!&".contains($0) }),
              op.noun == .entry else { return op }
        if let active = TimeLog.running(entries) {
            guard active.title.plainKey == String(words[1]).plainKey, op.verb == .stop else { return nil }
            return BoxOp(.entry, .stop)
        }
        guard [.add, .start].contains(op.verb),
              let end = entries.filter({ ($0.source == .you || $0.source == .health) && $0.repeats == nil })
                .compactMap(\.end).filter({ $0 <= now }).max(),
              end.timeIntervalSince(now) <= -TimeLog.mistapSeconds,
              !entries.contains(where: { $0.source == .you && $0.repeats == nil && $0.start < now && ($0.end ?? now) > now })
        else { return nil }
        var fields = op.fields
        fields.start = Exporter.iso(Date(timeIntervalSince1970: end.timeIntervalSince1970.rounded(.up)))
        fields.end = "now"
        fields.repeats = nil
        return BoxOp(.entry, .add, fields)
    }

    /// The request for one message, continuing the conversation (the server keeps the session and cache).
    public static func request(_ convo: Conversation, context: String, text: String, images: [AIImage] = [],
                               maxTokens: Int = 3000, model: String = AIModel.sonnet, effort: String? = nil,
                               canRevise: Bool = false, now: Date = Date()) -> (AIRequest, JSONValue) {
        let message = canRevise ? "(The preceding box turn can be undone.)\n" + text : text
        let content = ConversationPolicy.userContent(for: convo, text: message, images: images, fullContext: context,
                                                     live: !convo.cacheExpired(now: now))
        let req = convo.request(system: BoxPrompt.system(), tool: ConversationPolicy.tool(schema: BoxSchema.result),
                                userContent: content, maxTokens: maxTokens, model: model, effort: effort, now: now)
        return (req, content)
    }

    /// Records the turn so the next message starts with what was applied.
    public static func record(_ convo: inout Conversation, at: Date, text: String, content: JSONValue, response res: AIResponse,
                              result: BoxResult, receipt: BoxReceipt, context: String, turnId: UUID = UUID(), callId: UUID? = nil,
                              reply: String? = nil) {
        let changes = receipt.lines + receipt.held.map { "Waiting for the student's Approve: \($0.why)" }
        convo.add(ConversationTurn(id: turnId, at: at, text: text, userContent: content, assistantContent: res.rawContent,
                                   reply: ModelText.clean(reply ?? result.reply),
                                   applied: AppliedReport(changes: changes.map(ModelText.clean).filter { !$0.isEmpty },
                                                          problems: (receipt.problems + receipt.warnings).map(ModelText.clean).filter { !$0.isEmpty }),
                                   callId: callId, tokens: res.tokens, context: context, queries: result.queries))
    }
}
