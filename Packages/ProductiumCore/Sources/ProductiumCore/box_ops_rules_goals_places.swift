import Foundation

extension BoxApplier.Ctx {
    // MARK: Rules

    mutating func addRule(_ f: BoxFields, _ s: inout BoxState) {
        guard let text = f.text?.trimmingCharacters(in: .whitespaces), !text.isEmpty, let limits = f.limits,
              !limits.isEmpty else { return problem("A rule needs text and what it changes in the planner") }
        let rule = Rule(text: text, said: f.said, from: dayOnly(f.from), until: dayOnly(f.until), days: f.repeats,
                        limits: limits.clamped, createdAt: now)
        r.rulesBefore[rule.id] = .some(nil)
        s.rules.append(rule)
        r.lines.append("Rule: \(text)" + (rule.until.map { " (until \(DayKeys.key($0, cal)))" } ?? ""))
    }

    mutating func changeRule(_ op: BoxOp, _ s: inout BoxState) {
        guard let raw = op.ref, let p = EntryRef.parse(raw), p.kind == .rule,
              let i = s.rules.indices.first(where: { EntryRef.matches(p, s.rules[$0].id) }) else {
            return problem("Couldn't find rule \(op.ref ?? "?")")
        }
        if r.rulesBefore[s.rules[i].id] == nil { r.rulesBefore[s.rules[i].id] = .some(s.rules[i]) }
        if op.verb == .remove {
            r.lines.append("Removed rule: \(s.rules[i].text)")
            s.rules.remove(at: i)
            return
        }
        let f = op.fields
        if let t = f.text { s.rules[i].text = t }
        if let u = f.until { s.rules[i].until = dayOnly(u) }
        if let fr = f.from { s.rules[i].from = dayOnly(fr) }
        if let d = f.repeats { s.rules[i].days = d }
        if let l = f.limits { s.rules[i].limits = l.clamped }
        r.lines.append("Rule changed: \(s.rules[i].text)")
    }

    // MARK: Goals (I2)

    mutating func goal(_ op: BoxOp, _ s: inout BoxState) {
        let f = op.fields
        if r.goalsBefore == nil { r.goalsBefore = s.goals }
        if op.verb != .add {
            guard let ref = op.ref, let i = s.goals.firstIndex(where: { Ref.matches(ref, prefix: "g", full: $0.id.uuidString) }) else {
                return problem("Couldn't find goal \(op.ref ?? "?")")
            }
            if op.verb == .remove { r.lines.append("Removed goal: \(s.goals[i].title)"); s.goals.remove(at: i); return }
            if let t = f.target ?? f.minutes { s.goals[i].target = max(0, t) }
            if let p = f.period.flatMap(Goal.Period.init(rawValue:)) { s.goals[i].period = p }
            if let m = f.atMost { s.goals[i].direction = m ? .atMost : .atLeast }
            if let t = f.title { s.goals[i].title = t }
            s.goals[i].origin = .you
            return r.lines.append("Goal: \(describe(s.goals[i], s))")
        }
        guard let raw = f.category?.trimmingCharacters(in: .whitespaces), !raw.isEmpty, let target = f.target ?? f.minutes else {
            return problem("A goal needs what it counts (category) and a target")
        }
        let measure: Goal.Measure
        var title = f.title
        if raw.lowercased() == "tasks" { measure = .tasksDone; title = title ?? "Tasks done" }
        else if let g = CategoryGroup(rawValue: raw.lowercased()) { measure = .group(g); title = title ?? g.title }
        else {
            let c = category(raw, fallback: CategoryTree.unlabelled, &s)
            measure = .category(c)
            title = title ?? s.categories.node(c)?.name ?? raw
        }
        let g = Goal(title: title ?? raw, measure: measure, period: f.period.flatMap(Goal.Period.init(rawValue:)) ?? .day, target: target,
                     direction: f.atMost == true ? .atMost : .atLeast, origin: .you, createdAt: now)
        s.goals.removeAll { $0.measure == g.measure && $0.period == g.period && $0.direction == g.direction }
        s.goals.append(g)
        r.lines.append("Goal: \(describe(g, s))")
    }

    func describe(_ g: Goal, _ s: BoxState) -> String {
        let amount = g.isCount ? "\(g.target)" : minutesLabel(g.target)
        return "\(g.title) \(g.direction == .atMost ? "at most" : "at least") \(amount) a \(g.period.rawValue)"
    }

    // MARK: Places (E3)

    mutating func place(_ op: BoxOp, _ s: inout BoxState) {
        if r.placesBefore == nil { r.placesBefore = s.places }
        let name = op.fields.title?.trimmingCharacters(in: .whitespaces)
        switch op.verb {
        case .add:
            guard let name, !name.isEmpty else { return problem("A place needs a name") }
            guard let v = s.here else { return problem("I don't know where you are right now (location is off or hasn't settled)") }
            if s.places.place(for: v) == nil { s.places.cluster([PlaceVisit(latitude: v.latitude, longitude: v.longitude, arrival: v.arrival,
                                                                            departure: v.arrival.addingTimeInterval(PlaceBook.minStay))], now: now) }
            guard let p = s.places.place(for: v) else { return problem("Couldn't make a place here") }
            s.places.name(p.id, name)
            r.lines.append("Named this place \(name)")
        case .change, .remove:
            guard let ref = op.ref, let p = s.places.places.first(where: { Ref.matches(ref, prefix: "p", full: $0.id.uuidString) }) else {
                return problem("Couldn't find place \(op.ref ?? "?")")
            }
            if op.verb == .remove {
                let old = s.entries
                s.places.forget(p.id, entries: &s.entries)
                snapAll(old, s.entries)
                return r.lines.append("Forgot \(p.title)")
            }
            guard let name, !name.isEmpty else { return problem("Rename \(p.title) to what?") }
            s.places.name(p.id, name)
            r.lines.append("Renamed \(p.title) to \(name)")
        default: problem("place \(op.verb.rawValue) isn't handled here")
        }
    }
}
