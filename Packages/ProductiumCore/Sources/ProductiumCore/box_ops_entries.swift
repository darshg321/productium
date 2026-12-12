import Foundation

extension BoxApplier.Ctx {
    // MARK: Entries

    mutating func addEntry(_ f: BoxFields, _ s: inout BoxState) {
        guard let title = f.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
              let start = time(f.start, f) else { return problem("An entry needs a title and a start") }
        let end = end(f.end, after: start, f)
        // end == start is a moment (an alarm, a reminder): it shows on the day but counts no time.
        if let end, end < start { return problem("“\(title)” ends before it starts") }
        let matched = f.task == nil && f.repeats == nil ? TaskLink.exact(title, in: s.items) : nil
        let ti = task(f.task, s) ?? matched.flatMap { item in s.items.firstIndex { $0.id == item.id } }
        let button = ti == nil && f.repeats == nil ? TaskMatch.button(for: title, in: s.quickStarts.live) : nil
        let fallback = ti.map { taskCategory($0, s) } ?? button?.category ?? CategoryTree.unlabelled
        let running = end == nil && f.repeats == nil && start <= now
        var cat = category(f.category, fallback: fallback, &s)
        if let ti { cat = s.categories.purposeNode(for: cat, item: s.items[ti]) }
        let canonical = ti.map { s.items[$0].title }
            ?? button.flatMap { f.category == nil || $0.category == cat ? $0.title : nil } ?? title
        var e = Entry(title: String(canonical.prefix(120)), start: start,
                      end: running ? nil : (end ?? start.addingTimeInterval(1800)),
                      category: cat, topics: f.topics ?? [], note: originalNote(for: title, canonical: canonical, note: f.note),
                      taskId: ti.map { s.items[$0].id }, open: f.open ?? false, source: .you, createdAt: now)
        if let rep = f.repeats { e.repeats = Repeat(rep, from: dayOnly(f.from), until: dayOnly(f.until)) }
        if case .some(let a) = alert(f.alert) { e.alert = a }
        let old = s.entries
        e = TimeLog.endingSleepBeforeNextLog(e, entries: old, now: now, calendar: cal)
        if running {
            r.lines += TimeLog.start(e, at: start, now: now, entries: &s.entries, calendar: cal).lines
        } else {
            let lr = TimeLog.insert(e, now: now, entries: &s.entries, calendar: cal)
            r.lines.append((start < now && e.repeats == nil ? "Logged " : "Added ") + "\(e.title) \(span(e))"
                           + (e.repeats.map { ", \($0.days.text(cal))" } ?? "") + " · \(s.categories.pathText(e.category))")
            r.lines += lr.lines
        }
        snapAll(old, s.entries)
        suggestTask(e, s)
        sleepCheck(e, s)
    }

    /// A name that only looks like an open task is asked about ("Count toward …?"), not linked.
    mutating func suggestTask(_ e: Entry, _ s: BoxState) {
        guard e.start <= now, let stored = s.entries.first(where: { $0.id == e.id }),
              let link = TaskLink.suggestion(for: stored, items: s.items) else { return }
        r.links.append(link)
    }

    func find(_ ref: String?, _ s: BoxState) -> (Int, DayKey?)? {
        guard let ref, let hit = EntryRef.resolve(ref, in: s.entries) else { return nil }
        return (hit.index, hit.occurrence)
    }

    /// A ref, adopting a planned entry first if that's what it names (it's yours from now on).
    mutating func find(_ ref: String?, _ s: inout BoxState) -> (Int, DayKey?)? {
        if let hit = find(ref, s) { return hit }
        guard let ref, let p = EntryRef.parse(ref), p.kind == .entry else { return nil }
        let hits = s.planned.indices.filter { EntryRef.matches(p, s.planned[$0].id) }
        guard hits.count == 1 else { return nil }
        var e = s.planned.remove(at: hits[0])
        r.plannedRemoved.append(e)
        e.source = .you
        e.createdAt = now
        r.before[e.id] = .some(nil)
        s.entries.append(e)
        return (s.entries.count - 1, p.occurrence)
    }

    mutating func changeEntry(_ op: BoxOp, _ s: inout BoxState) {
        // A failed change leaves a planned block planned: `find` may adopt it, so snapshot before.
        let old = s.entries, oldPlanned = s.planned, oldRemoved = r.plannedRemoved, oldBefore = r.before
        func fail(_ p: String, _ s: inout BoxState) {
            s.entries = old
            s.planned = oldPlanned
            r.plannedRemoved = oldRemoved
            r.before = oldBefore
            problem(p)
        }
        guard var (i, occ) = find(op.ref, &s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
        var f = op.fields
        // A bare "09:53" in a change means that time on the entry's own day (or the occurrence's), not today.
        if f.day == nil { f.day = occ ?? DayKeys.key(s.entries[i].start, cal) }
        // One occurrence of a series, or a calendar event: it becomes your own entry, the original is skipped.
        if s.entries[i].source == .calendar && occ == nil { occ = DayKeys.key(s.entries[i].start, cal) }
        if let key = occ {
            if s.entries[i].repeats != nil {
                guard let one = Days.detach(&s.entries[i], occurrence: key, calendar: cal, now: now) else {
                    return fail("“\(s.entries[i].title)” doesn't happen on \(key)", &s)
                }
                s.entries.append(one)
                i = s.entries.count - 1
            } else if s.entries[i].source == .calendar {
                var one = s.entries[i]
                s.entries[i].marks[key] = .skipped
                one.id = UUID()
                one.source = .you
                one.marks = [:]
                s.entries.append(one)
                i = s.entries.count - 1
            } else {
                occ = nil
            }
        }
        var e = s.entries[i]
        if let t = f.title { e.title = String(t.prefix(120)) }
        if let st = time(f.start, f) {
            // Moving keeps the length unless an end is given. Something that already happened keeps its end:
            // "actually it started at 3:30" corrects the start, it doesn't move the whole stretch.
            let len = (e.end ?? st).timeIntervalSince(e.start)
            let happened = (e.end ?? .distantFuture) <= now && e.repeats == nil && occ == nil
            e.moveStart(to: st)
            if e.end != nil && !happened { e.end = st.addingTimeInterval(len) }
        }
        if let en = end(f.end, after: e.start, f) { e.end = en }
        if let end = e.end, end <= e.start { return fail("“\(e.title)” would end before it starts", &s) }
        if f.category != nil { e.category = category(f.category, fallback: e.category, &s) }
        if let t = f.topics { e.topics = t }
        if let n = f.note { e.note = n }
        if let rep = f.repeats { e.repeats = Repeat(rep, from: dayOnly(f.from) ?? e.repeats?.from, until: dayOnly(f.until)) }
        else if let u = f.until, e.repeats != nil { e.repeats?.until = dayOnly(u) }
        if let o = f.open { e.open = o }
        if case .some(let a) = alert(f.alert) { e.alert = a }
        if f.task != nil { e.taskId = task(f.task, s).map { s.items[$0].id } }
        // Moving a planned block makes it yours: the planner works around it from now on. A sensor or Health
        // entry you re-time is yours too, so the next read doesn't put the old times back.
        if e.source == .plan || ((e.source == .sensor || e.source == .health) && (f.start != nil || f.end != nil)) {
            e.source = .you
            e.createdAt = now
        }
        e = TimeLog.endingSleepBeforeNextLog(e, entries: s.entries, now: now, calendar: cal)
        s.entries[i] = e
        if e.source == .you && e.repeats == nil {
            s.entries.remove(at: i)
            r.lines += TimeLog.insert(e, now: now, entries: &s.entries, calendar: cal).lines
        }
        snapAll(old, s.entries)
        r.lines.append("Changed \(e.title)" + (occ.map { " on \($0)" } ?? "") + " to \(span(e))")
        sleepCheck(e, s)
    }

    mutating func removeEntry(_ op: BoxOp, _ s: inout BoxState) {
        guard let (i, occ) = find(op.ref, &s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
        let e = s.entries[i]
        let old = s.entries
        if e.source == .calendar || (occ != nil && e.repeats != nil) {
            let key = occ ?? DayKeys.key(e.start, cal)
            s.entries[i].marks[key] = .skipped
            r.lines.append(e.source == .calendar ? "Hid \(e.title) on \(key) (it's still in Calendar)" : "Skipped \(e.title) on \(key)")
        } else if e.source == .sensor || e.source == .health {
            // v1.8: an automatic log you delete stays deleted: the next read of the same signal finds it rejected.
            s.entries[i].marks[DayKeys.key(e.start, cal)] = .skipped
            r.lines.append("Removed \(e.title) \(span(e))")
        } else {
            s.entries.remove(at: i)
            r.lines.append("Removed \(e.title)" + (e.repeats == nil ? " \(span(e))" : " (every time)"))
        }
        snapAll(old, s.entries)
    }

    /// `skip` by ref (one occurrence: it didn't / won't happen) or by category and day ("no school Friday").
    mutating func skip(_ op: BoxOp, _ s: inout BoxState) {
        let f = op.fields
        let old = s.entries
        if let ref = op.ref {
            guard let (i, occ) = find(ref, &s) else { return problem("Couldn't find entry \(ref)") }
            let key = occ ?? Days.key(s.entries[i], on: dayDate(f), cal)
            s.entries[i].marks[key] = .skipped
            snapAll(old, s.entries)
            return r.lines.append("Skipped \(s.entries[i].title) on \(key)")
        }
        guard let raw = f.category, let cat = s.categories.resolve(raw)?.id else {
            return problem("Skip needs an entry, or a category and a day")
        }
        if r.dayRulesBefore == nil { r.dayRulesBefore = s.dayRules }
        let refs = Days.skip(category: cat, on: dayDate(f), entries: &s.entries, tree: s.categories,
                             book: &s.dayRules, now: now, calendar: cal)
        snapAll(old, s.entries)
        let day = DayKeys.key(dayDate(f), cal)
        r.lines.append(refs.isEmpty ? "Nothing in \(s.categories.pathText(cat)) on \(day) to skip"
                                    : "\(s.categories.pathText(cat)) skipped on \(day) (\(refs.count))")
    }

    /// Yes to assumed time.
    mutating func confirm(_ op: BoxOp, _ s: inout BoxState) {
        if let ref = op.ref, find(ref, s) == nil, let hit = EntryRef.resolve(ref, in: s.planned) {
            let key = hit.occurrence ?? DayKeys.key(s.planned[hit.index].start, cal)
            s.planned[hit.index].marks[key] = .confirmed
            return r.lines.append("Confirmed \(s.planned[hit.index].title) on \(key)")
        }
        guard let (i, occ) = find(op.ref, s) else { return problem("Couldn't find entry \(op.ref ?? "?")") }
        let old = s.entries
        let key = occ ?? DayKeys.key(s.entries[i].start, cal)
        s.entries[i].marks[key] = .confirmed
        snapAll(old, s.entries)
        r.lines.append("Confirmed \(s.entries[i].title) on \(key)")
    }

    func originalNote(for title: String, canonical: String, note: String?) -> String? {
        guard title.plainKey != canonical.plainKey else { return note }
        return [note, title].compactMap { $0 }.joined(separator: " · ")
    }

    mutating func start(_ op: BoxOp, _ s: inout BoxState) {
        let original = op.fields.title
        var f = op.fields
        if op.noun == .task, f.task == nil { f.task = op.ref }
        var ti = task(f.task, s)
        if let t = f.task, ti == nil { return problem("Couldn't find task \(t)") }
        // Starting something named exactly like an open task starts that task (v2.0: a look-alike is only asked about).
        if ti == nil, let t = f.title, TaskMatch.button(for: t, in: s.quickStarts.live)?.edited != true,
           let hit = TaskLink.exact(t, in: s.items) {
            ti = s.items.firstIndex { $0.id == hit.id }
            f.title = hit.title
            if hit.category != nil { f.category = nil }
        }
        guard let title = f.title ?? ti.map({ s.items[$0].title }), !title.isEmpty else { return problem("Start what?") }
        let at = min(time(f.start, f) ?? now, now)
        let button = ti == nil ? TaskMatch.button(for: title, in: s.quickStarts.live) : nil
        let fallback = ti.map { taskCategory($0, s) } ?? button?.category ?? CategoryTree.unlabelled
        var cat = category(f.category, fallback: fallback, &s)
        if let ti { cat = s.categories.purposeNode(for: cat, item: s.items[ti]) }
        let canonical = button.flatMap { f.category == nil || $0.category == cat ? $0.title : nil } ?? title
        let e = Entry(title: canonical, start: at, end: nil, category: cat,
                      topics: f.topics ?? [], note: originalNote(for: original ?? title, canonical: canonical, note: f.note), taskId: ti.map { s.items[$0].id }, source: .you, createdAt: now)
        let old = s.entries
        r.lines += TimeLog.start(e, at: at, now: now, entries: &s.entries, calendar: cal).lines
        snapAll(old, s.entries)
        suggestTask(e, s)
    }

    func taskCategory(_ i: Int, _ s: BoxState) -> CategoryID {
        s.categories.taskCategory(s.items[i], parent: s.items[i].parentId.flatMap { id in s.items.first { $0.id == id } })
    }

    mutating func stop(_ f: BoxFields, _ s: inout BoxState, minimumDuration: TimeInterval = TimeLog.mistapSeconds) {
        guard TimeLog.running(s.entries) != nil else { return problem("Nothing is running") }
        let old = s.entries
        r.lines += TimeLog.stop(at: min(time(f.end, f) ?? now, now), entries: &s.entries,
                                calendar: cal, minimumDuration: minimumDuration).lines
        snapAll(old, s.entries)
    }

    mutating func tidy(_ fields: BoxFields, _ s: inout BoxState) {
        let day = dayDate(fields)
        let range = Days.dayInterval(day, cal)
        let old = s.entries
        let all = old + s.planned.filter { p in !old.contains { $0.id == p.id } }
        let visible = Days.expand(all, in: range, now: now, book: s.dayRules, calendar: cal, keepWorkedPlans: true)
        let shown = Dictionary(grouping: visible, by: { $0.entry.id })
        let routines = [CategoryTree.sleep, CategoryTree.windDown, CategoryTree.gettingReady]
        func duplicate(_ e: Entry) -> Bool {
            e.source == .plan && e.repeats == nil && routines.contains(e.category)
                && e.start < range.end && (e.end ?? e.start) > range.start && shown[e.id] == nil
        }
        r.plannedRemoved += s.planned.filter(duplicate)
        s.planned.removeAll(where: duplicate)
        s.entries = old.flatMap { e -> [Entry] in
            if duplicate(e) { return [] }
            guard e.repeats == nil, let end = e.end, e.start < range.end, end > range.start,
                  e.source == .sensor, e.marks.isEmpty, !e.filedByYou,
                  s.categories.isUnder(e.category, CategoryTree.scrolling) else { return [e] }
            return (shown[e.id] ?? []).enumerated().map { i, part in
                var updated = e
                updated.start = part.start
                updated.end = part.end
                if i > 0 { updated.id = Entry.sensorId("trim|\(e.id)|\(part.start.timeIntervalSince1970)") }
                return updated
            }
        }
        snapAll(old, s.entries)
        if r.before.isEmpty && r.plannedRemoved.isEmpty { r.lines.append("No plan or sensor duplicates left on that day") }
        else { r.lines.append("Tidied plan and sensor overlaps on \(DayKeys.key(day, cal))") }
    }

    // MARK: Sleep floor (applied, with a warning)

    mutating func sleepCheck(_ e: Entry, _ s: BoxState) {
        guard s.categories.isUnder(e.category, CategoryTree.sleep), let end = e.end else { return }
        let m = Int(end.timeIntervalSince(e.start) / 60)
        if m < s.sleepFloorMinutes {
            r.warnings.append("That's \(minutesLabel(m)) of sleep, under your \(minutesLabel(s.sleepFloorMinutes)) floor")
        }
    }
}
