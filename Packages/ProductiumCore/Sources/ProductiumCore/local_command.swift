import Foundation

/// v1.8 §5, widened in v2.0 §5.5: what the Box does without a model. Start, switch and stop; a stretch by its
/// times ("8:57-9:30 asic"), by how long ago it began ("asic 10 min ago") or by how long it has been ("past 30 min
/// shower"); "done X"; a mood. It acts only on a name that is exactly one existing tile's name or alias, or one open
/// task's title. It never creates anything and never guesses at a typo: anything else goes to the model.
public enum LocalCommand: Equatable, Sendable {
    case start(QuickStart)
    case stop
    case startTask(WorkItem)
    case startedAt(LocalName, Date)
    case logged(LocalName, DateInterval)
    case done(WorkItem)
    case mood(Int)

    public static func parse(_ text: String, grid: QuickStarts, items: [WorkItem] = [], running: Entry?, now: Date = Date(),
                             calendar cal: Calendar = .current) -> LocalCommand? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = CategoryRules.key(raw)
        guard !key.isEmpty, raw.count <= 60 else { return nil }
        if ["stop", "stopped", "stop it", "stop timer", "stop tracking"].contains(key) { return running == nil ? nil : .stop }
        func name(_ s: String) -> LocalName? { LocalName.exact(s, grid: grid, items: items) }

        if let m = match(raw, #"^mood[\s:]*([1-5])(\s*/\s*5)?$"#), let n = Int(m[1]) { return .mood(n) }
        for p in [#"^(done|finished|completed)\s+(with\s+)?(.+)$"#, #"^(.+)\s+(is\s+)?(done|finished)$"#] {
            guard let m = match(raw, p) else { continue }
            let title = p.hasPrefix("^(d") ? m[3] : m[1]
            return TaskLink.exact(title, in: items).map { .done($0) }
        }
        let clock = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#, sep = #"\s*(?:-|–|—|to|until|till)\s*"#
        for (p, nameAt, timeAt) in [("^\(clock)\(sep)\(clock)\\s+(.+)$", 7, 1), ("^(.+?)\\s+\(clock)\(sep)\(clock)$", 1, 2)] {
            guard let m = match(raw, p), let n = name(m[nameAt]),
                  let r = range(Array(m[timeAt..<(timeAt + 6)]), now: now, cal) else { continue }
            return .logged(n, r)
        }
        let span = #"(\d{1,3})\s*(m|min|mins|minute|minutes|h|hr|hrs|hour|hours)"#
        for (p, nameAt, spanAt) in [("^(?:started\\s+)?(.+?)\\s+\(span)\\s+ago$", 1, 2), ("^\(span)\\s+ago\\s+(.+)$", 3, 1)] {
            guard let m = match(raw, p), let n = name(m[nameAt]), let secs = seconds(m[spanAt], m[spanAt + 1]) else { continue }
            return .startedAt(n, now.addingTimeInterval(-secs))
        }
        for (p, nameAt, spanAt) in [("^(?:past|last|the past|the last)\\s+\(span)\\s+(.+)$", 3, 1),
                                    ("^(.+?)\\s+(?:for the |the )?(?:past|last)\\s+\(span)$", 1, 2)] {
            guard let m = match(raw, p), let n = name(m[nameAt]), let secs = seconds(m[spanAt], m[spanAt + 1]) else { continue }
            return .logged(n, DateInterval(start: now.addingTimeInterval(-secs), end: now))
        }
        for verb in ["switch to ", "starting ", "start ", "begin ", "now "] where key.hasPrefix(verb) {
            let wanted = String(key.dropFirst(verb.count))
            if let b = grid.live.first(where: { $0.keys.contains(wanted) }) { return .start(b) }
            return TaskLink.exact(wanted, in: items).map { .startTask($0) }
        }
        return nil
    }

    static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    static func seconds(_ n: String, _ unit: String) -> Double? {
        guard let v = Double(n), v > 0 else { return nil }
        let s = v * (unit.hasPrefix("h") ? 3600 : 60)
        return s <= 12 * 3600 ? s : nil
    }

    /// Two clock times as the latest stretch that has already ended today (no am/pm: whichever half of the day fits).
    static func range(_ g: [String], now: Date, _ cal: Calendar) -> DateInterval? {
        func times(_ h: String, _ m: String, _ half: String) -> [Date] {
            guard let hour = Int(h), (0...23).contains(hour), let minute = m.isEmpty ? 0 : Int(m), (0...59).contains(minute) else { return [] }
            var hours: [Int]
            switch half {
            case "am": hours = hour <= 12 ? [hour % 12] : []
            case "pm": hours = hour <= 12 ? [hour % 12 + 12] : []
            default: hours = hour > 12 || hour == 0 ? [hour] : [hour % 12, hour % 12 + 12]
            }
            if half.isEmpty, hour == 12 { hours = [12, 0] }
            return hours.compactMap { cal.date(bySettingHour: $0, minute: minute, second: 0, of: now) }
        }
        let ends = times(g[3], g[4], g[5]).filter { $0 <= now.addingTimeInterval(60) }
        var best: DateInterval?
        for end in ends {
            for start in times(g[0], g[1], g[2]) where start < end && end.timeIntervalSince(start) <= 12 * 3600 {
                let r = DateInterval(start: start, end: min(end, now))
                if best == nil || r.end > best!.end || (r.end == best!.end && r.start > best!.start) { best = r }
            }
        }
        return best
    }

    public func ops(calendar cal: Calendar) -> [BoxOp] {
        switch self {
        case .start(let b):
            return [BoxOp(.entry, .start, BoxFields(title: b.title, category: b.category, topics: b.topics.isEmpty ? nil : b.topics))]
        case .stop: return [BoxOp(.entry, .stop)]
        case .startTask(let t): return [BoxOp(.task, .start, ref: Ref.task(t.id))]
        case .startedAt(let n, let at):
            var f = n.fields
            f.start = QuickParse.stamp(at, cal)
            return [BoxOp(.entry, .start, f)]
        case .logged(let n, let r):
            var f = n.fields
            f.start = QuickParse.stamp(r.start, cal)
            f.end = QuickParse.stamp(r.end, cal)
            return [BoxOp(.entry, .add, f)]
        case .done(let t): return [BoxOp(.task, .done, ref: Ref.task(t.id))]
        case .mood(let n): return [BoxOp(.mood, .add, BoxFields(mood: n))]
        }
    }

    /// The chip: what was done, in a few words.
    public func chip(calendar cal: Calendar) -> String {
        func clock(_ d: Date) -> String { TimeText.clock12(d, cal, compact: true) }
        switch self {
        case .start(let b): return "Started \(b.title)"
        case .stop: return "Stopped"
        case .startTask(let t): return "Started \(t.title)"
        case .startedAt(let n, let at): return "Started \(n.title) at \(clock(at))"
        case .logged(let n, let r): return "Logged \(n.title) \(clock(r.start))–\(clock(r.end))"
        case .done(let t): return "Done: \(t.title)"
        case .mood(let n): return "Mood \(n)/5"
        }
    }
}

/// The one thing a local command names: a tile (by its name or an alias) or an open task (by its exact title).
public struct LocalName: Equatable, Sendable {
    public var title: String
    public var category: CategoryID?
    public var topics: [String] = []
    public var taskId: UUID?

    static func exact(_ text: String, grid: QuickStarts, items: [WorkItem]) -> LocalName? {
        let key = CategoryRules.key(text)
        guard !key.isEmpty else { return nil }
        let tiles = grid.live.filter { $0.keys.contains(key) }
        if tiles.count == 1 { return LocalName(title: tiles[0].title, category: tiles[0].category, topics: tiles[0].topics) }
        guard tiles.isEmpty, let t = TaskLink.exact(text, in: items) else { return nil }
        return LocalName(title: t.title, taskId: t.id)
    }

    var fields: BoxFields {
        var f = BoxFields(title: title, category: category, topics: topics.isEmpty ? nil : topics)
        f.task = taskId.map(Ref.task)
        return f
    }
}
