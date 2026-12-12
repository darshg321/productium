import Foundation

public struct LearnedModel: Codable, Hashable, Sendable {
    public var adherence: Double
    public var adherenceSamples: Int
    public var hourSuccess: [Double]
    public var hourFail: [Double]
    public var focusMinutes: Double
    public var inferredChronotype: Chronotype?
    /// The last finished day `AdherenceLearner` has read ("yyyy-MM-dd"), so each day is learned once.
    public var learnedThrough: String?

    public init() {
        adherence = 0.75
        adherenceSamples = 0
        hourSuccess = Array(repeating: 2, count: 24)
        hourFail = Array(repeating: 1, count: 24)
        focusMinutes = 40
        inferredChronotype = nil
    }

    /// One finished day: the share of the work it asked for that got done, on any task and in any order.
    public mutating func recordDay(score: Double) {
        let alpha = adherenceSamples < 10 ? 0.25 : 0.12
        adherence = (1 - alpha) * adherence + alpha * max(0, min(1, score))
        adherenceSamples += 1
    }

    /// What a day asked of a task teaches the focus length; follow-through is judged by the day (`recordDay`), and
    /// the hours by when work happened (`recordWork`). Only a session with its own hour (`onTimeScore`) marks one.
    public mutating func record(session outcome: SessionResult, calendar: Calendar) {
        if let onTime = outcome.onTimeScore {
            let hour = calendar.component(.hour, from: outcome.plannedStart)
            hourSuccess[hour] += onTime
            hourFail[hour] += 1 - onTime
            capHour(hour)
        }

        switch outcome.status {
        case .done where outcome.actualMinutes >= outcome.plannedMinutes:
            focusMinutes = min(55, focusMinutes + 0.5)
        case .partial:
            focusMinutes = max(20, focusMinutes - 1.5)
        case .skipped, .done:
            break
        }
    }

    /// Work you did at an hour nothing was planned for: evidence the hour works for you (success only, half weight
    /// per 30 minutes, so planned sessions still count most).
    public mutating func recordWork(hour: Int, minutes: Int) {
        guard (0..<24).contains(hour), minutes >= 10 else { return }
        hourSuccess[hour] += 0.5 * min(1, Double(minutes) / 30)
        capHour(hour)
    }

    private mutating func capHour(_ hour: Int) {
        let total = hourSuccess[hour] + hourFail[hour]
        if total > 30 { hourSuccess[hour] *= 30 / total; hourFail[hour] *= 30 / total }
    }

    /// Hours with enough evidence that usually work (≥60%), most reliable first: Review and the weekly note.
    public func goodHours(limit: Int = 3) -> [Int] {
        Array((0..<24).filter { hourSuccess[$0] + hourFail[$0] > 6 && hourReliability($0) >= 0.6 }
            .sorted { hourReliability($0) > hourReliability($1) }.prefix(limit))
    }

    public func hourReliability(_ hour: Int) -> Double {
        let h = max(0, min(23, hour))
        return hourSuccess[h] / (hourSuccess[h] + hourFail[h])
    }

    public var loadFactor: Double {
        let confidence = min(1, Double(adherenceSamples) / 14)
        let raw = 0.55 + 0.5 * adherence
        return 1 + (min(1.05, max(0.6, raw)) - 1) * confidence
    }

    public static func chronotype(fromFreeDaySleepMidpointsHours midpoints: [Double]) -> Chronotype? {
        guard midpoints.count >= 3 else { return nil }
        guard let median = midpoints.median else { return nil }
        if median < 3.75 { return .early }
        if median > 5.25 { return .late }
        return .intermediate
    }
}

public enum EnergyModel {
    static func baseCurve(_ hour: Double) -> Double {
        let morningPeak = exp(-pow((hour - 10.5) / 2.2, 2))
        let eveningPeak = 0.9 * exp(-pow((hour - 17.5) / 2.5, 2))
        let dip = 0.25 * exp(-pow((hour - 14.0) / 1.2, 2))
        let night = hour >= 22 || hour < 6 ? 0.35 : 0
        return max(0.05, min(1, 0.25 + 0.75 * max(morningPeak, eveningPeak) - dip - night))
    }

    public static func alertness(hour: Int, chronotype: Chronotype, learned: LearnedModel?) -> Double {
        let shifted = Double(hour) - chronotype.shiftHours
        let circadian = baseCurve(shifted)
        guard let learned else { return circadian }
        let n = learned.hourSuccess[hour] + learned.hourFail[hour] - 3
        let w = min(0.6, max(0, n / 20))
        return (1 - w) * circadian + w * learned.hourReliability(hour)
    }
}

/// Follow-through and good hours from the log (v1.2: there is no "how did it go?" button; the log is the answer).
/// Each finished day is read once: its planned work sessions (`planHistory`, as they stood when the day ended) against
/// the time you logged on each task (any time that day), plus the hours the work actually happened in.
public enum AdherenceLearner {
    public struct Day: Sendable {
        public var sessions: [SessionResult]
        /// hour → minutes of work done in it.
        public var offPlan: [Int: Int]
        /// Work minutes the day asked for and work minutes done, on any task.
        public var asked = 0, did = 0
        public var score: Double? { asked > 0 ? min(1, Double(did) / Double(asked)) : nil }
    }

    /// Work time actually done (not planned, not typed in ahead without a yes), clipped to `day`.
    static func work(_ entries: [Entry], day: DateInterval, tree: CategoryTree, now: Date) -> [(task: UUID?, start: Date, end: Date)] {
        entries.compactMap { e in
            guard e.source != .plan, e.repeats == nil,
                  e.taskId != nil || tree.isUnder(e.category, CategoryTree.work),
                  !(e.source == .you && e.createdAt < e.start.addingTimeInterval(-60) && !e.marks.values.contains(.confirmed))
            else { return nil }
            let s = max(e.start, day.start), t = min(e.end ?? now, day.end, now)
            return t > s ? (e.taskId, s, t) : nil
        }
    }

    /// v2.0 §5.4 #6: a day is judged by minutes, not blocks: what it asked of each task against what was put into
    /// that task that day, at any hour and in any order. `blocks` only stand in for `asked` on days saved before
    /// budgets. The hours the work happened in teach the good hours; an hour is never marked down for a forecast.
    public static func judge(day: Date, blocks: [PlannedBlock] = [], asked: [UUID: Int]? = nil, entries: [Entry], items: [WorkItem],
                             tree: CategoryTree, now: Date, calendar cal: Calendar) -> Day {
        let start = cal.startOfDay(for: day)
        let range = DateInterval(start: start, end: cal.date(byAdding: .day, value: 1, to: start)!)
        let done = work(entries, day: range, tree: tree, now: now)
        let ask = asked ?? blocks.filter { $0.isStudy && $0.minutes > 0 && range.contains($0.start) }
            .reduce(into: [UUID: Int]()) { if let id = $1.itemId { $0[id, default: 0] += $1.minutes } }
        var did: [UUID: Int] = [:], first: [UUID: Date] = [:]
        for w in done {
            guard let t = w.task else { continue }
            did[t, default: 0] += Int(w.end.timeIntervalSince(w.start) / 60)
            first[t] = min(first[t] ?? w.start, w.start)
        }
        let kinds = Dictionary(items.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let sessions = ask.filter { $0.value > 0 }.sorted { $0.key.uuidString < $1.key.uuidString }.map { task, minutes -> SessionResult in
            let actual = min(minutes, did[task] ?? 0)
            let status: OutcomeStatus = Double(actual) >= 0.8 * Double(minutes) ? .done
                : actual >= max(10, minutes / 4) ? .partial : .skipped
            return SessionResult(itemId: task, kind: kinds[task], plannedStart: first[task] ?? start, plannedMinutes: minutes,
                                 actualMinutes: actual, status: status)
        }
        var worked: [Int: Int] = [:]
        for w in done {
            var t = w.start
            while t < w.end {
                let hourEnd = min(w.end, cal.dateInterval(of: .hour, for: t)?.end ?? w.end)
                worked[cal.component(.hour, from: t), default: 0] += Int(hourEnd.timeIntervalSince(t) / 60)
                t = hourEnd
            }
        }
        // More done than asked, on anything, is still a full day.
        return Day(sessions: sessions, offPlan: worked.filter { $0.value > 0 }, asked: ask.values.reduce(0, +),
                   did: done.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) })
    }

    /// Reads every finished day since the last run (at most `maxDays` back) into `learned`. Returns the sessions read.
    @discardableResult
    public static func learn(_ learned: inout LearnedModel, history: [String: [PlannedBlock]], asked: [DayKey: [UUID: Int]] = [:],
                             entries: [Entry], items: [WorkItem], tree: CategoryTree, now: Date, calendar cal: Calendar,
                             maxDays: Int = 14) -> [SessionResult] {
        let today = cal.startOfDay(for: now)
        var out: [SessionResult] = []
        for back in stride(from: maxDays, through: 1, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            let key = DayKeys.key(day, cal)
            if let through = learned.learnedThrough, key <= through { continue }
            let d = judge(day: day, blocks: history[key] ?? [], asked: asked[key], entries: entries, items: items, tree: tree,
                          now: now, calendar: cal)
            if let score = d.score { learned.recordDay(score: score) }
            for s in d.sessions { learned.record(session: s, calendar: cal) }
            for (h, m) in d.offPlan { learned.recordWork(hour: h, minutes: m) }
            learned.learnedThrough = key
            out += d.sessions
        }
        return out
    }
}
