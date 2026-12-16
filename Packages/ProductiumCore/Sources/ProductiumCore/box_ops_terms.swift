import Foundation

// v2.1 §11.4, §13 Q4: no school account; terms come from a calendar you upload or paste (PDF, screenshot, text).
extension BoxApplier.Ctx {
    mutating func term(_ op: BoxOp, _ s: inout BoxState) {
        let f = op.fields
        if r.termsBefore == nil { r.termsBefore = s.terms }
        let first = dayOnly(f.start ?? f.from), last = dayOnly(f.end ?? f.until).flatMap { cal.date(byAdding: .day, value: 1, to: $0) }
        let name = f.title?.trimmingCharacters(in: .whitespaces) ?? ""
        if op.verb != .add {
            let ref = op.ref?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            guard let i = s.terms.firstIndex(where: { $0.name.lowercased() == ref }) else { return problem("Couldn't find term \(op.ref ?? "?")") }
            if op.verb == .remove { r.lines.append("Removed term: \(s.terms[i].name)"); s.terms.remove(at: i); return }
            var t = s.terms[i]
            if !name.isEmpty { t.name = name }
            if let first { t.start = first }
            if let last { t.end = last }
            guard t.end > t.start else { return problem("\(t.name) would end before it starts") }
            s.terms[i] = t
            return r.lines.append("Term: \(describe(t))")
        }
        guard !name.isEmpty, let first, let last, last > first else { return problem("A term needs a name, its first day and its last day") }
        let t = Term(name: name, start: first, end: last)
        let replaced = s.terms.filter { $0.name.lowercased() == name.lowercased() || ($0.start < t.end && t.start < $0.end) }
        s.terms.removeAll { old in replaced.contains { $0.id == old.id } }
        s.terms.append(t)
        s.terms.sort { $0.start < $1.start }
        r.lines.append("Term: \(describe(t))" + (replaced.isEmpty ? "" : " (replaces \(replaced.map(\.name).joined(separator: ", ")))"))
    }

    func describe(_ t: Term) -> String {
        let last = cal.date(byAdding: .day, value: -1, to: t.end) ?? t.end
        return "\(t.name), \(DayKeys.key(t.start, cal)) to \(DayKeys.key(last, cal))"
    }
}
