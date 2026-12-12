import Foundation

extension BoxApplier.Ctx {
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
        let names = CategoryTree.pathNames(raw)
        for (k, n) in names.enumerated() {
            if let hit = s.categories.resolve(names[...k].joined(separator: " › ")) { parent = hit.id; continue }
            if r.categoriesBefore == nil { r.categoriesBefore = s.categories }
            guard let made = s.categories.add(n, under: parent) else { break }
            r.lines.append("New category \(s.categories.pathText(made.id))")
            parent = made.id
        }
        return parent ?? fallback
    }

    mutating func problem(_ p: String) { r.problems.append(p) }

    func span(_ e: Entry) -> String { TimeLog.span(e, cal) }
}
