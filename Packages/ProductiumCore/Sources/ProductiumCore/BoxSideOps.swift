import Foundation

/// A Screen Time reading the box read off a screenshot (`screen_time add`).
public struct BoxScreen: Codable, Hashable, Sendable {
    public struct App: Codable, Hashable, Sendable {
        public var name: String
        public var minutes: Int
        public var category: String?
        public var pickups: Int?
        public var notifications: Int?
        public init(name: String, minutes: Int, category: String? = nil, pickups: Int? = nil, notifications: Int? = nil) {
            self.name = name; self.minutes = minutes; self.category = category; self.pickups = pickups; self.notifications = notifications
        }
    }
    /// Total screen minutes for the day (a week view: the daily average).
    public var minutes: Int?
    /// A week view's "Total Screen Time": its apps are totals for the period, scaled to a day with it.
    public var totalMinutes: Int?
    /// "day" (default) or "week" / "average" (the daily average).
    public var period: String?
    /// The date label shown on the screenshot ("Today", "Wed, Nov 19").
    public var dateLabelShown: String?
    public var date: String?
    public var partial: Bool?
    public var pickups: Int?
    public var firstPickup: String?
    public var notifications: Int?
    public var apps: [App]?
    public init() {}
}

/// The box's ops that touch `AppState` outside `BoxState`: `setting`, `mood`, `screen_time`, `quick_start`.
/// The App splits them off with `split`, applies the rest with `BoxApplier` and these with `apply`.
public enum BoxSideOps {
    public static func isSide(_ op: BoxOp) -> Bool { op.noun == .setting || op.noun == .mood || op.noun == .screen_time || op.noun == .quick_start }

    public static func routineSetting(_ op: BoxOp) -> Bool {
        op.noun == .setting && op.verb == .change && ["assumeroutines", "plansleep"].contains(op.fields.title?.plainKey ?? "")
    }

    public static func split(_ ops: [BoxOp]) -> (box: [BoxOp], side: [BoxOp]) {
        (ops.filter { !isSide($0) }, ops.filter(isSide))
    }

    public struct Result: Hashable, Sendable {
        public var lines: [String] = []
        public var problems: [String] = []
    }

    public static func apply(_ ops: [BoxOp], to s: inout AppState, aboutMe: inout AboutMe, now: Date,
                             calendar cal: Calendar, writer: Writer = .box, approved: Bool = false) -> Result {
        var r = Result()
        for op in ops {
            switch op.noun {
            case .setting where routineSetting(op):
                guard approved || writer == .student else { r.problems.append("Changing routine settings needs approval"); continue }
                let value = op.fields.text?.plainKey
                guard value == "true" || value == "false" else { r.problems.append("Use true or false for routine settings"); continue }
                let on = value == "true"
                if op.fields.title?.plainKey == "plansleep" {
                    s.prefs.planSleep = on
                    r.lines.append(on ? "Plan sleep" : "Don't plan sleep")
                } else {
                    s.prefs.assumeRoutines = on
                    r.lines.append(on ? "Assume daily routines" : "Don't assume daily routines")
                }
            case .setting: setting(op.fields, &s, &aboutMe, writer, now, cal, &r)
            case .mood: mood(op.fields, &s, now, &r)
            case .screen_time: screenTime(op.fields.screen, &s, now, cal, &r)
            case .quick_start: quickStart(op, &s, now, &r)
            default: break
            }
        }
        return r
    }

    static func quickStart(_ op: BoxOp, _ s: inout AppState, _ now: Date, _ r: inout Result) {
        let node = op.fields.category.flatMap(s.categories.resolve)
        let title = op.fields.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? (op.verb == .add ? node?.name : nil) ?? ""
        switch op.verb {
        case .add:
            guard !title.isEmpty, !QuickParse.endsInTimeWord(title) else { r.problems.append("A start button needs a name"); return }
            if let existing = s.quickStarts.button(for: title) {
                s.quickStarts.unhide(existing.id)
                if let node { s.quickStarts.recategorise(existing.id, to: node.id) }
            } else {
                let category = node?.id
                    ?? s.categoryRules.category(for: title, tree: s.categories, scrollingApps: s.scrollingApps)
                s.quickStarts.buttons.append(QuickStart(title: title, category: category, topics: op.fields.topics ?? [],
                                                        createdAt: now, edited: true))
            }
            r.lines.append("Start button: \(title)")
        case .change, .remove:
            guard let ref = op.ref, let button = s.quickStarts.button(for: ref) else {
                r.problems.append("Couldn't find that start button")
                return
            }
            if op.verb == .remove {
                s.quickStarts.remove(button.id)
                r.lines.append("Hid start button \(button.title)")
            } else if !title.isEmpty {
                s.quickStarts.rename(button.id, to: title)
                r.lines.append("Renamed start button to \(title)")
            } else {
                r.problems.append("A start button needs a name")
            }
        default: r.problems.append("Start buttons can be added, renamed or hidden")
        }
    }

    /// `title` = the knob, `text` = the value ("nudgeLevel" / "gentle").
    static func setting(_ f: BoxFields, _ s: inout AppState, _ me: inout AboutMe, _ writer: Writer, _ now: Date, _ cal: Calendar,
                        _ r: inout Result) {
        guard let key = f.title?.trimmingCharacters(in: .whitespaces), !key.isEmpty,
              let value = f.text?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            r.problems.append("A setting needs a name (title) and a value (text)"); return
        }
        var ds = s.dumpState
        ds.aboutMe = me
        switch Knobs.set(key, value, by: writer, in: &ds, now: now, calendar: cal) {
        case .changed(let line): r.lines.append("Setting: \(line)")
        case .refused(let why): r.problems.append(why)
        }
        s.dumpState = ds
        me = ds.aboutMe
    }

    static func mood(_ f: BoxFields, _ s: inout AppState, _ now: Date, _ r: inout Result) {
        guard let m = f.mood, (1...5).contains(m) else { r.problems.append("A mood needs a number 1-5"); return }
        let energy = f.energy.flatMap { (1...5).contains($0) ? $0 : nil }
        s.moods.append(MoodEntry(at: now, mood: m, energy: energy, note: f.note))
        r.lines.append("Mood \(m)/5" + (energy.map { ", energy \($0)/5" } ?? ""))
    }

    static func screenTime(_ sc: BoxScreen?, _ s: inout AppState, _ now: Date, _ cal: Calendar, _ r: inout Result) {
        guard let sc else { r.problems.append("A screen_time op needs a screen reading"); return }
        var rawApps = (sc.apps ?? []).filter { ScreenOCR.isAppName($0.name) }
        let period = (sc.period ?? "day").lowercased()
        let isAverage = period.contains("week") || period.contains("average") || period.contains("avg")
        if isAverage, let perDay = ScreenDay.dailyFactor(average: sc.minutes, total: sc.totalMinutes, appsTotal: rawApps.reduce(0) { $0 + $1.minutes }) {
            for i in rawApps.indices { rawApps[i].minutes = Int((Double(rawApps[i].minutes) * perDay).rounded()) }
        }
        // E3: one day (or a day's average) can't hold more than 24 hours: it's a week's totals read as a day.
        let appsTotal = rawApps.reduce(0) { $0 + $1.minutes }
        if appsTotal > 24 * 60 {
            r.problems.append("Those apps add up to \(appsTotal / 60) hr, more than a day, so that looks like a week's totals. "
                              + "Send the Day view (Screen Time → See All Activity → Day), or the Week view with its daily average showing.")
            return
        }
        ScrollingApps.register(rawApps.map { ($0.name, $0.category) }, into: &s.scrollingApps)
        let apps = rawApps.map {
            AppUsage(name: $0.name, minutes: max(0, $0.minutes), distracting: false,
                     pickups: $0.pickups.map { max(0, $0) }, notifications: $0.notifications.map { max(0, $0) })
        }
        var entry = ScreenDay(day: .distantPast, distractingMinutes: 0, totalMinutes: sc.minutes.map { max(0, $0) },
                              apps: apps.isEmpty ? nil : apps, source: "screenshot", partial: sc.partial == true ? true : nil,
                              pickups: sc.pickups.map { max(0, $0) }, firstPickup: ScreenReceipt.parseClock(sc.firstPickup),
                              notifications: sc.notifications.map { max(0, $0) })
        entry = entry.recomputed(s.scrollingApps)
        if apps.isEmpty { r.problems.append("That screenshot shows no apps, so I can't tell how much of it was scrolling") }
        if isAverage {
            entry.day = ScreenDates.resolve(label: sc.dateLabelShown, date: nil, now: now, calendar: cal)
            entry.source = "screenshot-average"
            s.screenAverages.removeAll { cal.isDate($0.day, inSameDayAs: entry.day) }
            s.screenAverages.append(entry)
            s.screenAverages = Array(s.screenAverages.sorted { $0.day < $1.day }.suffix(12))
            r.lines.append(ScreenReceipt.line(entry, label: "Daily average"))
            if let m = entry.mismatch { r.problems.append("Daily average doesn't add up: \(m). Which is right?") }
            return
        }
        let d = ScreenDates.resolve(label: sc.dateLabelShown, date: sc.date.flatMap { AIMapper.parseDate($0, timeZone: cal.timeZone) },
                                    now: now, calendar: cal)
        entry.day = d
        if let existing = s.screen.first(where: { cal.isDate($0.day, inSameDayAs: d) }), existing.source == "screenshot" {
            entry = existing.merged(with: entry, s.scrollingApps)
        }
        s.screen.removeAll { cal.isDate($0.day, inSameDayAs: d) }
        s.screen.append(entry)
        s.screen.sort { $0.day < $1.day }
        let label = DateFormatter.local("EEE d MMM", cal).string(from: d)
        r.lines.append(ScreenReceipt.line(entry, label: label))
        if let m = entry.mismatch { r.problems.append("Screen Time for \(label) doesn't add up: \(m). Tell me which number is right.") }
    }
}
