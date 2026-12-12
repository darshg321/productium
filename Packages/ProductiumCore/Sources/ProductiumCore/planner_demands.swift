import Foundation

// What each task still needs, cut into sessions with the window each may go in.
extension Planner.Context {
    /// Minutes a situation has already placed for a task (they count toward it, so it isn't scheduled twice).
    func placedMinutes(_ item: UUID) -> Int {
        var total = 0
        for list in entryDays.values {
            for de in list where de.taskId == item && de.source == .you && !de.running && de.end > input.now {
                total += Int(de.end.timeIntervalSince(max(de.start, input.now)) / 60)
            }
        }
        return total
    }

    func remainingMinutes(_ item: WorkItem) -> Int {
        let conservative = input.conservativeThrough.map { item.due > input.now && item.due < $0 } ?? false
        return max(0, TaskProgress.remaining(item, entries: input.entries, now: input.now, conservative: conservative) - placedMinutes(item.id))
    }

    /// The picked task, or its first open step when it has steps.
    var pickedFirst: UUID? {
        guard let id = input.first else { return nil }
        return input.items.filter { $0.parentId == id && $0.isOpen }.min(by: WorkItem.stepOrder)?.id ?? id
    }

    func loggedToday(_ item: WorkItem) -> Int {
        TaskProgress.loggedToday(item.id, entries: input.entries, now: input.now, calendar: cal)
    }

    /// What an open-ended task takes a day: what you set, else its recent pace on the days you worked on it.
    func dailyShare(_ item: WorkItem) -> Int {
        if let m = item.dailyMinutes, m > 0 { return m }
        let from = cal.date(byAdding: .day, value: -14, to: cal.startOfDay(for: input.now)) ?? input.now
        let sessions = TaskProgress.sessions(item.id, entries: input.entries, now: cal.startOfDay(for: input.now)).filter { $0.start >= from }
        let days = Set(sessions.map { cal.startOfDay(for: $0.start) }).count
        guard days > 0 else { return 60 }
        let pace = TaskProgress.minutes(in: sessions, now: input.now) / days
        return max(Planner.minSession(item.kind), min(180, (pace + 2) / 5 * 5))
    }

    /// An open-ended task with a deadline: its daily share on each day up to it.
    func dailyDemands(_ item: WorkItem, asOfDayStart: Bool) -> [Planner.Demand] {
        let share = dailyShare(item)
        let first = max(0, dayIndex(of: max(input.now, item.notBefore ?? input.now)))
        let last = min(days.count - 1, dayIndex(of: item.due))
        guard first <= last else { return [] }
        return (first...last).compactMap { di in
            let minutes = di == 0 && !asOfDayStart ? max(0, share - loggedToday(item)) : share
            guard minutes > 0 else { return nil }
            let day = Days.dayInterval(days[di].start, cal)
            var d = Planner.Demand(item: item, minutes: minutes, earliest: max(day.start, input.now), latest: min(day.end.addingTimeInterval(-1), item.due),
                                   preferredDay: di, isReview: false, title: item.title,
                                   hint: "No finish line on this one: put in about \(minutesLabel(share, .long)) and stop.")
            d.daily = true
            return d
        }
    }

    /// What every required task still needs. `asOfDayStart`: as today began (what's been done today added back, tasks
    /// finished today included), which is what today's share is measured from.
    mutating func buildDemands(asOfDayStart: Bool = false) -> [Planner.Demand] {
        let parents = Set(input.items.filter { $0.isOpen }.compactMap(\.parentId))
        let today = cal.startOfDay(for: input.now)
        var out: [Planner.Demand] = []
        for original in input.items where original.isRequired && !parents.contains(original.id) {
            var item = original
            let doneToday = asOfDayStart ? loggedToday(item) : 0
            if !item.isOpen {
                // Finished today: its minutes were part of today's share.
                guard asOfDayStart, doneToday > 0, (item.doneAt ?? .distantPast) >= today else { continue }
                var d = Planner.Demand(item: item, minutes: doneToday, earliest: input.now, latest: Days.dayInterval(today, cal).end.addingTimeInterval(-1),
                                       preferredDay: 0, isReview: false, title: item.title, hint: "")
                d.daily = true
                out.append(d)
                continue
            }
            if item.isOpenEnded {
                if item.due > input.now { out += dailyDemands(item, asOfDayStart: asOfDayStart) }
                continue
            }
            let left = remainingMinutes(item) + doneToday
            guard left > 0 else { continue }
            let overdue = item.due <= input.now
            if overdue {
                guard item.parentId != nil else { continue }
                item.due = Days.dayInterval(max(input.now, item.notBefore ?? input.now), cal).end
            }
            var ds = item.kind.isMemoryBased && !overdue ? spacedSessions(item, minutes: left) : pacedChunks(item, minutes: left)
            // "Not today" / "start Thursday" (A2): nothing before notBefore.
            if let nb = item.notBefore, nb > input.now {
                if nb >= item.due {
                    if dayIndex(of: item.due) < input.horizonDays, !asOfDayStart { shortfalls[item.id, default: 0] += left }
                    continue
                }
                for k in ds.indices {
                    ds[k].earliest = max(ds[k].earliest, nb)
                    if ds[k].latest <= ds[k].earliest { ds[k].latest = item.due }
                    if ds[k].preferredDay.map({ $0 < dayIndex(of: nb) }) == true { ds[k].preferredDay = dayIndex(of: nb) }
                }
            }
            // H3: a kind you usually drop gets a short starter as soon as possible (the first step named), and
            // the rest of it weighs more when slots are handed out.
            if input.atRisk.contains(item.id), !item.kind.isMemoryBased, !ds.isEmpty {
                var boosted = item
                boosted.importance = min(5, item.importance + 1)
                for k in ds.indices { ds[k].item = boosted }
                if ds[0].minutes >= Planner.minChunk * 2 { ds[0].minutes -= Planner.minChunk } else { ds.removeFirst() }
                let from = max(input.now, item.notBefore ?? input.now)
                let endOfTomorrow = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: from)) ?? item.due
                let starter = Planner.Demand(item: boosted, minutes: Planner.minChunk, earliest: from, latest: min(item.due, endOfTomorrow),
                                     preferredDay: dayIndex(of: from), isReview: false, title: item.title,
                                     hint: "Starter: " + (item.firstStep ?? "just open it and do the first small part"))
                ds.insert(starter, at: 0)
            }
            let floor = max(input.now, item.notBefore ?? input.now)
            for k in ds.indices { ds[k].floor = floor }
            // A pick for today: its first session is today's, whatever its deadline.
            if item.id == pickedFirst, !ds.isEmpty, floor < Days.dayInterval(today, cal).end {
                ds[0].latest = min(ds[0].latest, Days.dayInterval(today, cal).end.addingTimeInterval(-1))
                ds[0].preferredDay = 0
                ds[0].picked = true
            }
            if overdue, let last = days.last {
                for k in ds.indices {
                    ds[k].latest = Days.dayInterval(last.start, cal).end
                    ds[k].preferredDay = dayIndex(of: ds[k].earliest)
                }
            }
            out += ds
        }
        return out
    }

    func spacedSessions(_ item: WorkItem, minutes: Int) -> [Planner.Demand] {
        let dueDay = dayIndex(of: item.due)
        let latest = item.due.addingTimeInterval(-30 * 60)
        let session = item.kind == .quiz ? 30 : 45
        var n = Int((Double(minutes) / Double(session)).rounded(.up))
        let offsets = [1, 2, 3, 5, 7, 10, 14, 21].filter { $0 <= dueDay }
        if offsets.isEmpty {
            return (fixed(item, minutes) ?? split(minutes, focus: 45)).map { chunk in
                Planner.Demand(item: item, minutes: chunk, earliest: input.now, latest: item.due,
                       preferredDay: 0, isReview: true, title: item.title,
                       hint: "Quick self-test: answer practice questions from memory, then check only the ones you missed.")
            }
        }
        n = max(1, n)
        var picked: [Int] = []
        if n >= offsets.count {
            picked = offsets
        } else {
            for k in 0..<n {
                let idx = n == 1 ? 0 : Int((Double(k) * Double(offsets.count - 1) / Double(n - 1)).rounded())
                picked.append(offsets[idx])
            }
        }
        picked = Array(Set(picked)).sorted(by: >)
        let sessionsMinutes = distribute(minutes, over: picked.count)
        var out: [Planner.Demand] = []
        for (k, off) in picked.enumerated() {
            let target = dueDay - off
            guard target < input.horizonDays else { continue }
            guard let dayDate = cal.date(byAdding: .day, value: target, to: cal.startOfDay(for: input.now)) else { continue }
            let windowStart = cal.date(byAdding: .day, value: -1, to: dayDate) ?? dayDate
            let windowEnd = min(latest, cal.date(byAdding: .day, value: 2, to: dayDate) ?? latest)
            let first = k == 0, last = k == picked.count - 1
            let hint: String
            if first && picked.count > 1 {
                hint = "Organise the material, then close your notes and write down everything you remember. The gaps tell you what to study."
            } else if last {
                hint = "Do a timed practice test, mark it, and fix only what you missed. Then sleep: it's when today's studying gets stored."
            } else {
                hint = "Retrieval practice: answer questions from memory first, notes only to check."
            }
            for chunk in fixed(item, sessionsMinutes[k]) ?? split(sessionsMinutes[k], focus: min(50, input.policy.maxBlockMinutes)) {
                out.append(Planner.Demand(item: item, minutes: chunk, earliest: max(input.now, windowStart),
                                  latest: windowEnd, preferredDay: target,
                                  isReview: true, title: item.title, hint: hint))
            }
        }
        return out
    }

    func pacedChunks(_ item: WorkItem, minutes: Int) -> [Planner.Demand] {
        let focus = max(Planner.minSession(item.kind), min(60, input.policy.maxBlockMinutes, Int(input.learned.focusMinutes.rounded())))
        var chunks = fixed(item, minutes) ?? split(minutes, focus: focus, least: Planner.minSession(item.kind))
        let bufferDays = minutes > 240 ? 2 : (minutes > 90 ? 1 : 0)
        var target = cal.date(byAdding: .day, value: -bufferDays, to: item.due) ?? item.due
        let ordered = orderedSteps.contains(item.id)
        if ordered || target.timeIntervalSince(input.now) < Double(minutes) * 60 * 3 { target = item.due }
        let from = max(input.now, item.notBefore ?? input.now)
        let first = max(0, dayIndex(of: from))
        let span = ordered ? 0 : max(0, dayIndex(of: target) - first)
        // Remaining ÷ usable days: one session a day when that's a session's length.
        if item.sessionMinutes == nil, !ordered, chunks.count > span + 1, (minutes + span) / (span + 1) <= focus + 15 {
            chunks = distribute(minutes, over: span + 1)
        }
        let hint: String
        switch item.kind {
        case .essay, .application:
            hint = "Write first, edit later. Don't polish this draft."
        case .project:
            hint = "Pick one concrete deliverable for this block before you start."
        default:
            hint = "Phone in another room. Start with the easiest part to get going."
        }
        return chunks.enumerated().compactMap { i, len in
            // Each session's own day among the days left (remaining ÷ usable days): where it goes when the days are
            // equally loaded. One past the horizon isn't asked for yet.
            let ideal = ordered || span < 1 || chunks.count < 2 ? nil : first + min(span, (i * (span + 1)) / chunks.count)
            if let ideal, ideal >= input.horizonDays { return nil }
            return Planner.Demand(item: item, minutes: len, earliest: from, latest: target,
                                  preferredDay: ideal, isReview: false, title: item.title, hint: hint)
        }
    }

    /// B5: a task with a set session length is planned in sessions of exactly that length.
    func fixed(_ item: WorkItem, _ minutes: Int) -> [Int]? {
        guard let len = item.sessionMinutes, len >= Planner.minChunk, minutes > 0 else { return nil }
        return Array(repeating: len, count: max(1, Int((Double(minutes) / Double(len)).rounded())))
    }

    func split(_ minutes: Int, focus: Int, least: Int = Planner.minChunk) -> [Int] {
        guard minutes > 0 else { return [] }
        let longest = max(least, min(focus + 15, input.policy.maxBlockMinutes))
        var n = max(1, Int((Double(minutes) / Double(longest)).rounded(.up)))
        while n > 1 && minutes / n < least { n -= 1 }
        let base = minutes / n
        return (0..<n).map { i in
            let m = base + (i < minutes - base * n ? 1 : 0)
            return m
        }
    }

    func distribute(_ minutes: Int, over n: Int) -> [Int] {
        guard n > 0 else { return [] }
        let base = minutes / n
        var arr = Array(repeating: base, count: n)
        arr[n - 1] += minutes - base * n
        return arr
    }
}
