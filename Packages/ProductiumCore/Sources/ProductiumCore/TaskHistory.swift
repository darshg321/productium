import Foundation

// v1.2 Part H: every task ends as done, dropped (cleared, or past due never started) or partly (some time, then
// dropped). The record outlives the task. A new task that's like ones you usually drop gets a one-line warning with
// the facts and extra attention in the plan; a kind you usually finish gets nothing extra.

public struct TaskRecord: Codable, Hashable, Identifiable, Sendable {
    public enum Outcome: String, Codable, Sendable { case done, dropped, partly }
    public var id: UUID
    public var title: String
    public var kind: TaskKind
    public var category: CategoryID?
    public var subject: String?
    public var topics: [String]
    public var estimate: Int
    public var estimateBounds: EstimateBounds? = nil
    public var originalEstimate: Int? = nil
    /// Minutes logged on it (entries with its `taskId`, plus progress).
    public var actual: Int
    public var putOff: Int
    /// Days from created to due.
    public var leadDays: Int
    public var createdAt: Date
    public var due: Date
    public var closedAt: Date
    public var outcome: Outcome
    /// Clear's optional "why": no time / not needed / didn't want to.
    public var why: String?
    /// The hour most of its time was logged in (nil: none logged).
    public var hour: Int?
    /// v2.1 §4.3: its details' kind and how many units, so estimates learn per unit.
    public var detailKind: TaskDetails.Kind? = nil
    public var units: Int? = nil

    public var key: String { CategoryRules.key(title) }
}

public struct TaskHistory: Codable, Hashable, Sendable {
    public var records: [TaskRecord] = []
    public init() {}

    static let keep = 300

    /// The record for a task as it ends. Done = done; cleared or expired with no time = dropped; with time = partly.
    public static func record(_ t: WorkItem, why: String? = nil, entries: [Entry], now: Date,
                              calendar cal: Calendar) -> TaskRecord {
        let mine = TaskProgress.sessions(t.id, entries: entries, now: now).filter { !$0.isRunning }
        let logged = TaskProgress.minutes(in: mine, now: now)
        let actual = logged
        var byHour: [Int: Int] = [:]
        for e in mine { byHour[cal.component(.hour, from: e.start), default: 0] += e.minutes(now: now) }
        let outcome: TaskRecord.Outcome = t.isDone ? .done : (actual >= 5 ? .partly : .dropped)
        let lead = max(0, cal.dateComponents([.day], from: cal.startOfDay(for: t.createdAt), to: cal.startOfDay(for: t.due)).day ?? 0)
        var r = TaskRecord(id: t.id, title: t.title, kind: t.kind, category: t.category, subject: t.subject, topics: t.topics,
                           estimate: t.estimateMinutes, estimateBounds: t.estimateBounds, originalEstimate: t.originalEstimate,
                           actual: actual, putOff: t.deferralCount, leadDays: lead, createdAt: t.createdAt,
                           due: t.due, closedAt: now, outcome: outcome, why: why,
                           hour: byHour.max { $0.value < $1.value }?.key)
        r.detailKind = t.details?.kind
        r.units = t.details?.units
        return r
    }

    public mutating func add(_ r: TaskRecord) {
        records.removeAll { $0.id == r.id }
        records.append(r)
        if records.count > Self.keep { records.removeFirst(records.count - Self.keep) }
    }

    /// Tasks past their due by a day that were never finished: they end as dropped (or partly), once.
    public mutating func expire(_ items: [WorkItem], entries: [Entry], now: Date, calendar cal: Calendar) -> [UUID] {
        var out: [UUID] = []
        for t in items where t.isOpen && t.parentId == nil && t.due < now.addingTimeInterval(-86400) && !records.contains(where: { $0.id == t.id }) {
            add(Self.record(t, entries: entries, now: now, calendar: cal))
            out.append(t.id)
        }
        return out
    }

    /// Records like this task: same category or a shared topic, a shared title word, or the same kind.
    public func similar(to t: WorkItem) -> [TaskRecord] {
        let words = Set(CategoryRules.key(t.title).split(separator: " ").map(String.init).filter { $0.count >= 4 })
        let topics = Set((t.topics + [t.subject].compactMap { $0 }).map { $0.lowercased() })
        return records.filter { r in
            guard r.id != t.id else { return false }
            let rw = Set(r.key.split(separator: " ").map(String.init))
            let sameWord = !words.isDisjoint(with: rw)
            let sameTopic = !topics.isEmpty && !topics.isDisjoint(with: Set((r.topics + [r.subject].compactMap { $0 }).map { $0.lowercased() }))
            let sameCat = t.category != nil && r.category == t.category && t.category != CategoryTree.studying
            return (r.kind == t.kind && (sameWord || sameTopic || t.kind != .other)) || sameWord || sameCat
        }.sorted { $0.closedAt < $1.closedAt }
    }

    public struct Rate: Hashable, Sendable {
        public var dropped: Int
        public var of: Int
        public var usualPutOff: Double
        /// The hour they usually got worked on, when it's late (21:00 or after).
        public var lateHour: Int?
        public var share: Double { of == 0 ? 0 : Double(dropped) / Double(of) }
    }

    public func rate(_ rs: [TaskRecord]) -> Rate {
        let recent = Array(rs.suffix(8))
        let dropped = recent.filter { $0.outcome != .done }.count
        let putOff = recent.isEmpty ? 0 : Double(recent.reduce(0) { $0 + $1.putOff }) / Double(recent.count)
        let median = recent.compactMap(\.hour).median
        return Rate(dropped: dropped, of: recent.count, usualPutOff: putOff, lateHour: median.flatMap { $0 >= 21 ? $0 : nil })
    }

    /// A kind you usually drop (≥3 similar, ≥50% dropped): it gets attention in the plan (H3) and a warning (H2).
    public func atRisk(_ t: WorkItem) -> Bool {
        let r = rate(similar(to: t))
        return r.of >= 3 && r.share >= 0.5
    }

    /// Time and estimates, not a drop count: "The last 5 reading tasks got about 8 min each, against 45 min
    /// estimated; most of it after 9 pm".
    public func warning(for t: WorkItem) -> String? {
        let s = similar(to: t)
        let r = rate(s)
        guard r.of >= 3, r.share >= 0.5 else { return nil }
        let recent = s.suffix(8)
        let noun = t.kind == .other ? "tasks like this" : "\(t.kind.rawValue) tasks"
        let actual = recent.reduce(0) { $0 + $1.actual } / recent.count
        let estimate = recent.reduce(0) { $0 + ($1.originalEstimate ?? $1.estimate) } / recent.count
        var line = actual >= 5
            ? "The last \(r.of) \(noun) got about \(minutesLabel(actual, .long)) each, against \(minutesLabel(estimate, .long)) estimated"
            : "The last \(r.of) \(noun) got little time before they were due (\(minutesLabel(estimate, .long)) estimated each)"
        if let h = r.lateHour { line += "; most of it after \(h % 12 == 0 ? 12 : h % 12) pm" }
        else if r.usualPutOff >= 2 { line += "; they usually moved \(Int(r.usualPutOff.rounded())) times before starting" }
        return line
    }

    /// H2: the facts for new tasks of a kind you usually drop, unless the reply already gives them (code writes the
    /// numbers; the model only says it). nil when there's nothing to add.
    public func note(for newItems: [WorkItem], reply: String) -> String? {
        let lines = newItems.compactMap { warning(for: $0) }.filter { w in
            let nums = w.split(whereSeparator: { !$0.isNumber }).map(String.init)
            return !nums.allSatisfy { reply.contains($0) }
        }
        return lines.isEmpty ? nil : lines.joined(separator: ". ") + "."
    }

    /// One line per kind and category with enough history, for the box's context (H2) and the insight pass (H6):
    /// "reading: dropped 4 of 5, put off 2× on average, worked on after 21:00".
    public func summary(limit: Int = 6) -> [String] {
        var out: [(Int, String)] = []
        for (kind, rs) in Dictionary(grouping: records, by: \.kind) where rs.count >= 3 {
            let r = rate(rs)
            var l = "\(kind.rawValue): dropped \(r.dropped) of \(r.of)"
            if r.usualPutOff >= 1 { l += ", put off \(String(format: "%.0f", r.usualPutOff))× on average" }
            if let h = r.lateHour { l += ", worked on after \(h):00" }
            out.append((r.dropped, l))
        }
        var byHour: [Int: (Int, Int)] = [:]
        for r in records { if let h = r.hour { byHour[h / 3 * 3, default: (0, 0)].1 += 1; if r.outcome != .done { byHour[h / 3 * 3]!.0 += 1 } } }
        for (h, v) in byHour.sorted(by: { $0.key < $1.key }) where v.1 >= 4 && Double(v.0) / Double(v.1) >= 0.5 {
            out.append((v.0, "started \(h):00–\(h + 3):00: dropped \(v.0) of \(v.1)"))
        }
        return out.sorted { $0.0 > $1.0 }.prefix(limit).map(\.1)
    }
}
