import Foundation

public enum TimeCategory: String, Codable, CaseIterable, Sendable {
    case sleep, school, activities, study, commute, routine, screen, free

    public var label: String {
        switch self {
        case .sleep: return "Sleep"
        case .school: return "School"
        case .activities: return "Activities"
        case .study: return "Study"
        case .commute: return "Travel"
        case .routine: return "Routine"
        case .screen: return "Scrolling"
        case .free: return "Free"
        }
    }

    public static func from(_ kind: CommitmentKind) -> TimeCategory {
        switch kind {
        case .school: return .school
        case .extracurricular, .job: return .activities
        case .family, .other: return .free
        }
    }
}

public enum MarkerPhase: String, Codable, Sendable { case start, end, point }
public enum MarkerSource: String, Codable, Sendable { case manual, voice, geofence, notification, health, inferred }

public struct CheckIn: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var at: Date
    public var phrase: String
    public var activity: String
    public var category: TimeCategory
    public var phase: MarkerPhase
    public var source: MarkerSource

    public init(id: UUID = UUID(), at: Date, phrase: String, activity: String, category: TimeCategory,
                phase: MarkerPhase, source: MarkerSource = .manual) {
        self.id = id
        self.at = at
        self.phrase = phrase
        self.activity = activity
        self.category = category
        self.phase = phase
        self.source = source
    }
}

public enum MarkerParser {
    public static func normalise(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: " class", with: "").replacingOccurrences(of: " practice", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

public struct Segment: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var category: TimeCategory
    public var label: String
    public var inferred: Bool
    public var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

public struct DayInputs: Sendable {
    /// Getting home, from location (`AppState.homeArrivals`), for Mixed Home Time.
    public var homeArrivals: [Date] = []
    public var day: Date
    /// Your timetable and everything else timed (v1.2): the days' fixed time comes from here.
    public var entries: [Entry]
    public var categories: CategoryTree
    public var routines: [Routine]
    public var itemsById: [UUID: WorkItem]
    public var health: HealthDay?
    public var nextHealth: HealthDay?
    public var screen: ScreenDay?
    public var prefs: Preferences
    public var motion: [MotionSpan]
    public var scrollSessions: [ScrollSession]
    public var scrollingApps: [String: Bool]
    public var progress: [ProgressEntry]
    public var dayRules: DayRuleBook

    public init(day: Date, entries: [Entry] = [], categories: CategoryTree = CategoryTree(),
                routines: [Routine], itemsById: [UUID: WorkItem] = [:],
                health: HealthDay?, nextHealth: HealthDay? = nil, screen: ScreenDay?, prefs: Preferences,
                motion: [MotionSpan] = [], scrollSessions: [ScrollSession] = [],
                scrollingApps: [String: Bool] = [:], progress: [ProgressEntry] = [],
                dayRules: DayRuleBook = DayRuleBook()) {
        self.dayRules = dayRules
        self.progress = progress
        self.scrollSessions = scrollSessions
        self.scrollingApps = scrollingApps
        self.motion = motion
        self.day = day
        self.entries = entries
        self.categories = categories
        self.routines = routines
        self.itemsById = itemsById
        self.health = health
        self.nextHealth = nextHealth
        self.screen = screen
        self.prefs = prefs
    }
}

public enum TimelineBuilder {
    /// A day's minutes, each with what it was spent on (nil is free).
    struct Canvas {
        let dayStart: Date
        let dayEnd: Date
        let total: Int
        var cat: [TimeCategory?]
        var label: [String]
        var inferred: [Bool]

        init(dayStart: Date, dayEnd: Date) {
            self.dayStart = dayStart
            self.dayEnd = dayEnd
            total = Int(dayEnd.timeIntervalSince(dayStart) / 60)
            cat = Array(repeating: nil, count: total)
            label = Array(repeating: "", count: total)
            inferred = Array(repeating: true, count: total)
        }

        func idx(_ t: Date) -> Int { max(0, min(total, Int(t.timeIntervalSince(dayStart) / 60))) }

        mutating func paint(_ a: Date, _ b: Date, _ c: TimeCategory, _ l: String, observed: Bool) {
            let i = idx(a), j = idx(b)
            guard j > i else { return }
            for m in i..<j { cat[m] = c; label[m] = l; inferred[m] = !observed }
        }

        /// Runs of the same category, label and inferred flag, up to minute `limit`.
        func segments(upTo limit: Int) -> [Segment] {
            var out: [Segment] = []
            var m = 0
            while m < limit {
                let c = cat[m] ?? .free
                let l = cat[m] == nil ? "Free" : label[m]
                let inf = cat[m] == nil ? true : inferred[m]
                var n = m + 1
                while n < limit && (cat[n] ?? .free) == c && (cat[n] == nil ? "Free" : label[n]) == l
                        && (cat[n] == nil ? true : inferred[n]) == inf { n += 1 }
                out.append(Segment(start: dayStart.addingTimeInterval(Double(m) * 60),
                                   end: dayStart.addingTimeInterval(Double(n) * 60), category: c, label: l, inferred: inf))
                m = n
            }
            return out
        }
    }

    struct Fixed { var title: String; var start: Date; var end: Date; var kind: CommitmentKind; var category: TimeCategory; var assumed: Bool }

    public static func segments(_ d: DayInputs, calendar cal: Calendar, now: Date? = nil) -> [Segment] {
        let dayStart = cal.startOfDay(for: d.day)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        var canvas = Canvas(dayStart: dayStart, dayEnd: dayEnd)
        let occ: [Fixed] = Days.on(dayStart, d.entries.filter { $0.source != .plan }, now: now ?? dayEnd, book: d.dayRules, calendar: cal)
            .filter { cal.isDate($0.start, inSameDayAs: dayStart) && $0.taskId == nil && !$0.running }
            .map { Fixed(title: $0.title, start: $0.start, end: $0.end, kind: Timetable.kind(of: $0.category, tree: d.categories),
                         category: d.categories.legacy($0.category), assumed: $0.assumed) }
            .sorted { $0.start < $1.start }
        // What the log says happened (resolved by rank, up to now); planned and assumed time shows ahead of that.
        let nowOrEnd = min(now ?? dayEnd, dayEnd)
        let slices = TimeLog.past(.init(entries: d.entries, book: d.dayRules, homeArrivals: d.homeArrivals),
                                  in: DateInterval(start: dayStart, end: dayEnd), now: nowOrEnd, calendar: cal)
        for o in occ where o.end > nowOrEnd { canvas.paint(max(o.start, nowOrEnd), o.end, o.category, o.title, observed: false) }
        for sl in slices { if let e = sl.entry, e.assumed { canvas.paint(sl.start, sl.end, d.categories.legacy(e.category), e.title, observed: false) } }
        paintRoutines(&canvas, d, occ: occ, checkedIn: Set(slices.compactMap(\.entry).flatMap { $0.entry.topics }), calendar: cal)
        for m in d.motion where m.end > dayStart && m.start < dayEnd {
            guard let (c, l) = MotionTimeline.segment(m) else { continue }
            canvas.paint(max(m.start, dayStart), min(m.end, dayEnd), c, l, observed: false)
        }
        paintSleep(&canvas, d, occ: occ, calendar: cal)
        paintScrolling(&canvas, d, now: now, calendar: cal)
        paintScreenshotMinutes(&canvas, d, now: now, calendar: cal)
        // Tracked time wins over everything else painted: it's what you said happened.
        for sl in slices { if let e = sl.entry, !e.assumed { canvas.paint(sl.start, sl.end, d.categories.legacy(e.category), e.title, observed: true) } }
        return canvas.segments(upTo: now.map { cal.isDate($0, inSameDayAs: dayStart) ? canvas.idx($0) : canvas.total } ?? canvas.total)
    }

    /// Routines you didn't check in, at their anchors.
    static func paintRoutines(_ canvas: inout Canvas, _ d: DayInputs, occ: [Fixed], checkedIn: Set<String>, calendar cal: Calendar) {
        for r in d.routines where r.enabled && !checkedIn.contains(r.id) {
            let anchored = occ.filter { r.anchorKind == nil || $0.kind == r.anchorKind }
            switch r.anchor {
            case .beforeFirstCommitment:
                if let f = anchored.first {
                    canvas.paint(f.start.addingTimeInterval(-Double(r.minutes) * 60), f.start, r.category, r.name, observed: false)
                }
            case .afterLastCommitment:
                if let l = anchored.max(by: { $0.end < $1.end }) {
                    canvas.paint(l.end, l.end.addingTimeInterval(Double(r.minutes) * 60), r.category, r.name, observed: false)
                }
            case .afterWake:
                if let w = d.health?.wake, cal.isDate(w, inSameDayAs: canvas.dayStart) {
                    canvas.paint(w, w.addingTimeInterval(Double(r.minutes) * 60), r.category, r.name, observed: false)
                }
            }
        }
    }

    /// Last night from Health (or the planned wake), and tonight's bedtime when known.
    static func paintSleep(_ canvas: inout Canvas, _ d: DayInputs, occ: [Fixed], calendar cal: Calendar) {
        let dayStart = canvas.dayStart
        if let h = d.health, let wake = h.wake {
            let bed = h.bedtime ?? wake.addingTimeInterval(-Double(h.sleepMinutes ?? d.prefs.sleepNeedMinutes) * 60)
            canvas.paint(max(bed, dayStart), wake, .sleep, "Sleep", observed: h.sleepSource != .motion && h.sleepSource != .plan)
        } else {
            let fromEntries = occ.map { FixedEvent(id: "entry", title: $0.title, start: $0.start, end: $0.end, kind: $0.kind) }
            let w = WakePlanner.plan(for: dayStart, events: fromEntries, routines: d.routines,
                                     prefs: d.prefs, calendar: cal,
                                     isSchoolDay: Days.isSchoolDay(dayStart, entries: d.entries, tree: d.categories, prefs: d.prefs,
                                                                   book: d.dayRules, calendar: cal)).wake
            canvas.paint(dayStart, w, .sleep, "Sleep", observed: false)
        }
        if let next = d.nextHealth, let bed = next.bedtime, cal.isDate(bed, inSameDayAs: dayStart) {
            canvas.paint(bed, canvas.dayEnd, .sleep, "Sleep", observed: true)
        }
    }

    /// Timed scrolling is exact where nothing else is known; school and sleep keep their time.
    static func paintScrolling(_ canvas: inout Canvas, _ d: DayInputs, now: Date?, calendar cal: Calendar) {
        for sess in d.scrollSessions where sess.app.isEmpty == false && cal.isDate(sess.openedAt, inSameDayAs: canvas.dayStart) {
            guard ScrollingApps.isScrolling(sess.app, d.scrollingApps) else { continue }
            let end = sess.endedAt ?? min(now ?? canvas.dayEnd, sess.openedAt.addingTimeInterval(Double(ScrollLog.estimateCap) * 60))
            let i = canvas.idx(sess.openedAt), j = canvas.idx(end)
            guard j > i else { continue }
            for m in i..<j where canvas.cat[m] == nil || canvas.cat[m] == .routine || canvas.cat[m] == .commute {
                canvas.cat[m] = .screen; canvas.label[m] = sess.app; canvas.inferred[m] = sess.isEstimated || sess.isOpen
            }
        }
    }

    /// Screenshot minutes have no timestamps. Whatever the timed sessions don't cover is placed in free time
    /// (evening first, then the afternoon) and marked inferred, so Review shows it. Real study or check-ins
    /// painted after this still win. (v1.1 C9)
    static func paintScreenshotMinutes(_ canvas: inout Canvas, _ d: DayInputs, now: Date?, calendar cal: Calendar) {
        guard let scr = d.screen?.distractingMinutes, scr > 0 else { return }
        let total = canvas.total
        var need = scr - canvas.cat.reduce(0) { $0 + ($1 == .screen ? 1 : 0) }
        let upto = now.map { cal.isDate($0, inSameDayAs: canvas.dayStart) ? canvas.idx($0) : total } ?? total
        let evening = 19 * 60, afternoon = 15 * 60
        let order = Array(evening..<min(total, 23 * 60)) + Array((afternoon..<evening).reversed())
        for m in order where need > 0 && m < upto && canvas.cat[m] == nil {
            canvas.cat[m] = .screen; canvas.label[m] = "Scrolling"; canvas.inferred[m] = true
            need -= 1
        }
    }

    public static func totals(_ segments: [Segment], screen: ScreenDay?) -> [TimeCategory: Int] {
        var t: [TimeCategory: Int] = [:]
        for s in segments { t[s.category, default: 0] += s.minutes }
        // Timed sessions are already in the strip; screenshot minutes beyond them have no timestamps,
        // so they're carved out of free time as an estimate.
        if let scr = screen?.distractingMinutes, scr > 0 {
            let extra = max(0, scr - (t[.screen] ?? 0))
            let carved = min(extra, t[.free] ?? 0)
            t[.free, default: 0] -= carved
            t[.screen, default: 0] += carved
        }
        return t
    }
}

extension TimeCategory: CodingKeyRepresentable {}
