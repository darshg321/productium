import Foundation

public struct Deferral: Hashable, Sendable {
    public var itemId: UUID
    public var title: String
    public var count: Int
    public var lastAt: Date?
    public var reasons: [String]
}

public enum InsightTrigger: String, Codable, Sendable { case deferrals, lowFollowThrough, weekly, asked }

public struct InsightInput {
    public var now: Date
    public var calendar: Calendar
    public var trigger: InsightTrigger
    public var question: String?
    public var aboutMe: AboutMe
    public var beliefs: Beliefs
    public var routines: [Routine]
    public var deferrals: [Deferral]
    public var days: [DayRecord]
    public var summary: PeriodSummary?
    public var policy: BehaviourPolicy
    public var feedback: [String]
    public var changes: String?
    public var conversations: [String]
    public var items: [WorkItem]
    public var plan: Plan
    public var moods: [MoodEntry]
    public var learned: LearnedModel
    public var dayRules: DayRuleBook
    /// `MetricsExport.summary` (G6).
    public var metrics: String?
    /// v1.2 P1: candidate patterns from the log, with their evidence (the pass picks ≤2 and words them).
    public var patterns: [Pattern] = []
    /// v1.2 H6: how tasks of each kind and hour ended (`TaskHistory.summary`).
    public var trackRecord: [String] = []
    /// v1.2 I5: goals with this week's progress.
    public var goals: [String] = []
    /// v1.2 N3: what the student answered when plan and reality disagreed ("No school today" Tue).
    public var answers: [String] = []
    /// v1.3 A4: the activity grid and what's typed with no tile (`GridTidy.summary`).
    /// v1.5: how focused rated work was (`TimeLog.FocusStats.line`).
    public var focus: String?
    /// The log, for the time logged on each task.
    public var entries: [Entry] = []
    /// v2.0 §5.7: what they wrote at Close the Day ("what got in the way?"), newest last.
    public var reflections: [String] = []
    public var goalList: [Goal] = []

    public init(now: Date, calendar: Calendar, trigger: InsightTrigger, question: String? = nil, aboutMe: AboutMe = .empty,
                beliefs: Beliefs = Beliefs(), routines: [Routine] = Routine.defaults, deferrals: [Deferral] = [], days: [DayRecord] = [],
                summary: PeriodSummary? = nil, policy: BehaviourPolicy = BehaviourPolicy(), feedback: [String] = [],
                changes: String? = nil, conversations: [String] = [], items: [WorkItem] = [], plan: Plan = .empty,
                moods: [MoodEntry] = [], learned: LearnedModel = LearnedModel(),
                dayRules: DayRuleBook = DayRuleBook(), metrics: String? = nil) {
        self.metrics = metrics
        self.dayRules = dayRules
        self.now = now
        self.calendar = calendar
        self.trigger = trigger
        self.question = question
        self.aboutMe = aboutMe
        self.beliefs = beliefs
        self.routines = routines
        self.deferrals = deferrals
        self.days = days
        self.summary = summary
        self.policy = policy
        self.feedback = feedback
        self.changes = changes
        self.conversations = conversations
        self.items = items
        self.plan = plan
        self.moods = moods
        self.learned = learned
    }
}

/// v1.1 D.2, reshaped in v2.0 §5.8: one call (`AIFeature.review.route`: Opus, medium effort) that reads the week and
/// returns at most three findings, each with one change to apply, and what it learned about the student (About You).
public enum InsightPass {
    public static func deferrals(items: [WorkItem], since: Date) -> [Deferral] {
        items.filter { $0.isOpen }.compactMap { item in
            let log = item.deferrals.filter { $0.at >= since }
            guard !log.isEmpty else { return nil }
            return Deferral(itemId: item.id, title: item.title, count: log.count, lastAt: log.map(\.at).max(),
                            reasons: Array(log.compactMap(\.reason).suffix(3)))
        }.sorted { $0.count > $1.count }
    }

    /// Runs with the weekly note, or at most once a day when something needs a look (a task put off 3+ times,
    /// under half the plan done 3 days running), or when the student asks. `lastRun` is the last attempt: a weekly
    /// note that failed today waits for tomorrow unless `forced` (pull to refresh).
    public static func trigger(now: Date, lastRun: Date?, deferrals: [Deferral], days: [DayRecord], weeklyDue: Bool,
                               asked: Bool, forced: Bool = false, lastNote: Date? = nil, budgetAllows: Bool,
                               calendar cal: Calendar) -> InsightTrigger? {
        guard budgetAllows else { return nil }
        if asked { return .asked }
        let ranToday = lastRun.map { cal.isDate($0, inSameDayAs: now) } ?? false
        let failedToday = ranToday && lastNote.map { $0 < lastRun! } ?? true
        if weeklyDue && (forced || !failedToday) { return .weekly }
        if ranToday { return nil }
        if deferrals.contains(where: { $0.count >= 3 }) { return .deferrals }
        let last3 = days.sorted { $0.day < $1.day }.suffix(3)
        if last3.count == 3, last3.allSatisfy({ $0.planned > 0 && Double($0.done) < 0.5 * Double($0.planned) }) { return .lowFollowThrough }
        return nil
    }

    /// v2.0 §5.8: no note. At most three findings, each with its evidence and one change the app makes when they tap
    /// Apply, and the About You lines every later call starts from (§5.5).
    public static func system() -> String {
        Prompts.persona + """

        You read the student's week. You write no note and give no general advice.

        1. findings: at most 3 things their own numbers show that are worth acting on. Each has text (one plain \
        sentence, with their numbers exactly as given), evidence (2-4 short lines of the data it rests on) and \
        exactly one change the app makes only if they tap Apply:
        - knob: one of the listed behaviour knobs, value = the new number (the app limits each step).
        - starter_step: for a task put off often, a 5-20 min concrete first step: task (id), title, minutes.
        - belief_group: a pattern worth tracking: group_id, group_title.
        - goal: a weekly target for one of their goals: goal (id), target (minutes a week).
        No finding without a change. Nothing about sleep, phones or breaks unless their data shows it. None is a \
        fine answer. Don't redo anything under "Undone before". If they asked a question, the first finding answers it.
        alarm (optional): only proposed, they tap Allow first: alarm_kind clock (time HH:mm, scope days, label) or \
        before_due (task, minutes before); reason in one sentence.
        \(DayRuleText.grammar)
        2. about_me: what a later reader needs to know to help this student: how they work, what gets in the way, \
        what they care about. Up to 3 lines whenever there is evidence, section Inferred ("text — evidence: …, \
        confidence: low|med|high, since YYYY-MM-DD") or Patterns ("puts off university essays: deferred 3× this \
        week"). Their own words under "What got in the way" come first.
        """
    }

    public static let schema: JSONValue = {
        let s = Schemas.str, i = Schemas.int, n: JSONValue = .object(["type": .string("number")])
        let change = Schemas.obj([
            "type": Schemas.strEnum(["knob", "starter_step", "belief_group", "goal"]),
            "knob": s, "value": n, "task": s, "title": s, "minutes": i, "group_id": s, "group_title": s, "goal": s, "target": i,
        ], required: ["type"])
        let alarm = Schemas.obj(["alarm_kind": s, "label": s, "scope": s, "time": s, "task": s, "minutes": i, "reason": s],
                                required: ["alarm_kind", "reason"])
        return Schemas.obj(["findings": Schemas.arr(Schemas.obj(["text": s, "evidence": Schemas.arr(s), "change": change],
                                                                required: ["text", "evidence", "change"])),
                            "alarm": alarm,
                            "about_me": Schemas.arr(Schemas.obj(["section": s, "text": s], required: ["section", "text"]))],
                           required: ["findings", "about_me"])
    }()

    public struct Output: Codable, Hashable, Sendable {
        public struct Change: Codable, Hashable, Sendable {
            public var type: String
            public var knob: String?
            public var value: Double?
            public var task: String?
            public var title: String?
            public var minutes: Int?
            public var group_id: String?
            public var group_title: String?
            public var goal: String?
            public var target: Int?
        }
        public struct Finding: Codable, Hashable, Sendable {
            public var text: String
            public var evidence: [String]?
            public var change: Change
        }
        public struct Alarm: Codable, Hashable, Sendable {
            public var alarm_kind: String?
            public var label: String?
            public var scope: String?
            public var time: String?
            public var task: String?
            public var minutes: Int?
            public var reason: String
        }
        public struct Line: Codable, Hashable, Sendable { public var section: String; public var text: String }
        public var findings: [Finding]
        public var alarm: Alarm?
        public var about_me: [Line]?
    }

    public static func request(_ x: InsightInput) -> String {
        let cal = x.calendar
        let df = DateFormatter.local("EEE yyyy-MM-dd HH:mm", cal), short = DateFormatter.local("EEE MM-dd", cal)
        var l = [Prompts.context(now: x.now, items: x.items, plan: x.plan, summary: x.summary, moods: x.moods,
                                 learned: x.learned, calendar: cal, aboutMe: x.aboutMe,
                                 beliefs: x.beliefs.summary(routines: x.routines), changes: x.changes, entries: x.entries)]
        l.append("Why now: \(x.trigger.rawValue)" + (x.question.map { ". They asked: \($0)" } ?? "") + " (\(df.string(from: x.now)))")
        l.append("Put off: " + (x.deferrals.isEmpty ? "nothing" : x.deferrals.prefix(8).map { d in
            "\(Ref.task(d.itemId)) \"\(d.title)\" \(d.count)×" + (d.lastAt.map { " (last \(short.string(from: $0)))" } ?? "")
                + (d.reasons.isEmpty ? "" : ": " + d.reasons.joined(separator: "; "))
        }.joined(separator: "; ")))
        let open = x.items.filter { $0.isOpen && $0.parentId == nil }.sorted { $0.due < $1.due }.prefix(10)
        if !open.isEmpty {
            l.append("Task ids: " + open.map { "\(Ref.task($0.id)) \"\($0.title)\"" }.joined(separator: "; "))
        }
        let days = x.days.sorted { $0.day < $1.day }.suffix(14)
        if !days.isEmpty {
            l.append("Last 14 days planned/done (min): " + days.map { "\(short.string(from: $0.day)) \($0.planned)/\($0.done)" }
                .joined(separator: ", "))
        }
        let knobs = Registry.knobs.filter { $0.tier == .behaviour && !$0.reflectionForbidden }.map { k in
            "\(k.key) \(Knobs.value(k.key, in: x.policy).map(Knobs.format) ?? "?") (\(k.format), \(k.note))"
        }
        l.append("Behaviour knobs now: " + knobs.joined(separator: "; "))
        if !x.goals.isEmpty { l.append("Goals this week: " + x.goals.joined(separator: "; ")) }
        if !x.goalList.isEmpty { l.append("Goal ids: " + x.goalList.map { "\($0.ref) \($0.title) \(minutesLabel($0.target))/\($0.period.rawValue)" }.joined(separator: "; ")) }
        if !x.reflections.isEmpty { l.append("What got in the way (their words at Close the Day): " + x.reflections.suffix(7).joined(separator: " | ")) }
        if let m = x.metrics { l.append(m) }
        if !x.trackRecord.isEmpty { l.append("How tasks ended (track record): " + x.trackRecord.joined(separator: "; ")) }
        if let f = x.focus { l.append(f) }
        if !x.answers.isEmpty { l.append("When plan and reality disagreed, they said: " + x.answers.joined(separator: "; ")) }
        if !x.patterns.isEmpty {
            l.append("Patterns code found (text · evidence):")
            for p in x.patterns.prefix(6) { l.append("- \(p.text) · " + p.evidence.prefix(4).joined(separator: ", ")) }
        }
        if !x.dayRules.sequences.isEmpty { l.append("Day sequences: " + x.dayRules.sequences.map(\.name).joined(separator: ", ")) }
        if !x.feedback.isEmpty { l.append("Undone before (don't redo): " + x.feedback.joined(separator: " | ")) }
        if !x.conversations.isEmpty { l.append("Recent conversations: " + x.conversations.suffix(6).joined(separator: " | ")) }
        return l.joined(separator: "\n")
    }

    /// J4: the insight pass can't add alarms; an `alarm` change becomes one Approve / Decline row in the Weekly Note.
    public static func proposals(_ o: Output, items: [WorkItem], now: Date, calendar cal: Calendar) -> [Approval] {
        func task(_ ref: String?) -> WorkItem? { ref.flatMap { r in items.first { Ref.matches(r, prefix: "t", full: $0.id.uuidString) } } }
        let hm = DateFormatter.local("yyyy-MM-dd HH:mm", cal)
        var out: [Approval] = []
        for p in [o.alarm].compactMap({ $0 }) {
            let kind = (p.alarm_kind ?? "clock").lowercased().filter(\.isLetter)
            var f = BoxFields(category: CategoryTree.unlabelled, alert: "alarm")
            if kind == "beforedue", let t = task(p.task), t.isOpen {
                let at = t.due.addingTimeInterval(-Double(max(0, p.minutes ?? 30)) * 60)
                guard at > now else { continue }
                f.title = p.label?.isEmpty == false ? p.label : "\(t.title) is due soon"
                f.start = hm.string(from: at)
                f.end = f.start
            } else if let tod = ClockText.timeOfDay(p.time) {
                var day = cal.startOfDay(for: now)
                if let t = cal.date(bySettingHour: tod.hour, minute: tod.minute, second: 0, of: day), t <= now {
                    day = cal.date(byAdding: .day, value: 1, to: day)!
                }
                f.title = p.label?.isEmpty == false ? p.label : "Alarm"
                f.start = "\(DayKeys.key(day, cal)) \(tod.label.count == 4 ? "0" + tod.label : tod.label)"
                f.end = f.start
                f.repeats = DayRuleText.rule(p.scope, tz: cal.timeZone, items: items)
            } else { continue }
            out.append(Approval(ops: [BoxOp(.entry, .add, f)], why: p.reason, source: .insight, at: now))
            break
        }
        return out
    }

    /// The findings to keep: at most three, each with a change the app can really make.
    public static func findings(_ o: Output, items: [WorkItem], goals: [Goal], now: Date) -> [ReviewFinding] {
        func task(_ ref: String?) -> WorkItem? { ref.flatMap { r in items.first { Ref.matches(r, prefix: "t", full: $0.id.uuidString) } } }
        return Array(o.findings.compactMap { f -> ReviewFinding? in
            let text = ModelText.clean(f.text), c = f.change
            let evidence = ModelText.bullets(f.evidence ?? []).prefix(4).map { String($0.prefix(160)) }
            guard !text.isEmpty else { return nil }
            let change: FindingChange
            switch c.type.lowercased().filter(\.isLetter) {
            case "knob":
                guard let k = c.knob, let v = c.value, Registry.knobs.contains(where: { $0.key == k && $0.tier == .behaviour && !$0.reflectionForbidden })
                else { return nil }
                change = .insight(.knob(key: k, to: v))
            case "starterstep":
                guard let t = task(c.task), t.isOpen, let title = c.title, !title.isEmpty else { return nil }
                change = .insight(.starterStep(parent: t.id, title: String(title.prefix(120)), minutes: min(20, max(5, c.minutes ?? 15))))
            case "beliefgroup":
                guard let id = c.group_id ?? c.group_title, let title = c.group_title ?? c.group_id, evidence.count >= 3 else { return nil }
                let slug = id.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }
                change = .insight(.beliefGroup(BeliefGroup(id: slug, title: title), evidence: evidence))
            case "goal":
                guard let g = goals.first(where: { Ref.matches(c.goal ?? "", prefix: "g", full: $0.id.uuidString) }), let target = c.target,
                      (15...6000).contains(target), target != g.target * (g.period == .day ? 7 : 1) else { return nil }
                change = .goal(id: g.id, weeklyMinutes: target)
            default: return nil
            }
            return ReviewFinding(at: now, text: String(text.prefix(240)), evidence: evidence, change: change)
        }.prefix(3))
    }

    /// The About You lines, applied at once (the pass is what writes About You).
    public static func aboutMe(_ o: Output, runId: UUID, now: Date, model: String) -> [LoggedChange] {
        (o.about_me ?? []).prefix(3).compactMap { line in
            guard let s = AboutMeSection(loose: line.section) else { return nil }
            return LoggedChange(runId: runId, change: .aboutMe(section: s, text: line.text), reason: "Noticed this week", model: model, at: now)
        }
    }
}

/// v2.0 §5.8 #3: one thing the weekly review found: the sentence, the data it rests on, and the one change Apply
/// makes. An applied change is listed in What Productium Thinks and can be reverted there.
public struct ReviewFinding: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var at: Date
    public var text: String
    public var evidence: [String]
    public var change: FindingChange
    public var appliedAt: Date?
    /// The logged change it became.
    public var changeId: UUID?
    public var dismissed: Bool?

    public init(id: UUID = UUID(), at: Date, text: String, evidence: [String], change: FindingChange) {
        self.id = id
        self.at = at
        self.text = text
        self.evidence = evidence
        self.change = change
    }

    public var isOpen: Bool { appliedAt == nil && dismissed != true }
}

public enum FindingChange: Codable, Hashable, Sendable {
    case insight(InsightChange)
    case goal(id: UUID, weeklyMinutes: Int)
}

public enum ReviewFindings {
    /// What the Apply button says: the named setting and its new value.
    public static func applyTitle(_ f: ReviewFinding, goals: [Goal], items: [WorkItem]) -> String {
        switch f.change {
        case .goal(let id, let minutes):
            return "Set \(goals.first { $0.id == id }?.title ?? "the goal") to \(minutesLabel(minutes, .long)) a week"
        case .insight(.knob(let key, let to)): return "Set \(Registry.knobs.first { $0.key == key }?.note ?? key) to \(Knobs.format(to))"
        case .insight(.starterStep(let parent, let title, let minutes)):
            return "First step for \(items.first { $0.id == parent }?.title ?? "it"): \(title) (\(minutes) min)"
        case .insight(.beliefGroup(let g, _)): return "Track \(g.title)"
        case .insight: return "Apply"
        }
    }

    /// Apply: makes the change and records it. Returns why not, when it can't.
    @discardableResult
    public static func apply(_ id: UUID, in state: inout AppState, now: Date) -> String? {
        guard let i = state.findings.firstIndex(where: { $0.id == id }), state.findings[i].isOpen else { return "Already handled" }
        let f = state.findings[i]
        switch f.change {
        case .goal(let goal, let minutes):
            guard let g = state.goals.firstIndex(where: { $0.id == goal }) else { return "That goal is gone" }
            state.goals[g].period = .week
            state.goals[g].target = minutes
        case .insight(let change):
            let run = InsightRun(at: now, note: f.text, model: AIFeature.review.route.model)
            let draft = LoggedChange(runId: run.id, change: change, reason: f.text, evidence: f.evidence, model: run.model, at: now)
            var ds = state.dumpState
            if let why = state.changes.apply(run, [draft], to: &ds, now: now).first { return why }
            state.dumpState = ds
            state.findings[i].changeId = state.changes.changes.last?.id
        }
        state.findings[i].appliedAt = now
        return nil
    }
}
