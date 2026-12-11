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
        let lockedMinutes = input.locked.filter { $0.itemId == item.id }
            .reduce(0) { $0 + Int(max(0, $1.end.timeIntervalSince(max($1.start, input.now))) / 60) } + placedMinutes(item.id)
        let conservative = input.conservativeThrough.map { item.due > input.now && item.due < $0 } ?? false
        return max(0, TaskProgress.remaining(item, entries: input.entries, now: input.now, conservative: conservative) - lockedMinutes)
    }

    mutating func buildDemands() -> [Planner.Demand] {
        let parents = Set(input.items.filter { $0.isOpen }.compactMap(\.parentId))
        var out: [Planner.Demand] = []
        for original in input.items where original.isOpen && !parents.contains(original.id) {
            var item = original
            let left = remainingMinutes(item)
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
                    if dayIndex(of: item.due) < input.horizonDays { shortfalls[item.id, default: 0] += left }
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
        let focus = Int(input.learned.focusMinutes.rounded())
        let chunks = fixed(item, minutes) ?? split(minutes, focus: max(Planner.minSession(item.kind), min(60, input.policy.maxBlockMinutes, focus)),
                                                  least: Planner.minSession(item.kind))
        let bufferDays = minutes > 240 ? 2 : (minutes > 90 ? 1 : 0)
        var target = cal.date(byAdding: .day, value: -bufferDays, to: item.due) ?? item.due
        let ordered = orderedSteps.contains(item.id)
        if ordered || target.timeIntervalSince(input.now) < Double(minutes) * 60 * 3 { target = item.due }
        let span = ordered ? 0 : max(0, dayIndex(of: target))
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
            let releaseDay = span >= 2 && chunks.count >= 2 ? (i * span) / chunks.count : 0
            guard releaseDay < input.horizonDays else { return nil }
            let earliest = releaseDay == 0 ? input.now
                : (cal.date(byAdding: .day, value: releaseDay, to: cal.startOfDay(for: input.now)) ?? input.now)
            // v1.7.4: each chunk aims for its share of the days left, so the work is spread evenly up to the
            // buffer, not piled into the first free evenings.
            let preferred = ordered ? 0 : span >= 1 && chunks.count >= 2 ? min(span, (i * (span + 1)) / chunks.count) : nil
            let title = item.title
            return Planner.Demand(item: item, minutes: len, earliest: earliest, latest: target,
                          preferredDay: preferred, isReview: false, title: title, hint: hint)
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
