import Foundation

// v2.0 §5.4: the plan is a budget and an ordered queue for each day. What every required task still needs is
// leveled over the days before its buffer, the least loaded day first, under each day's cap. Nothing is searched
// for a clock time: the queue is then poured into the day's free time, in order, as a forecast.
extension Planner.Context {
    struct Leveling {
        var load: [Int]
        var itemLoad: [[UUID: Int]]
        var assigned: [[(demand: Planner.Demand, minutes: Int)]]
        var short: [UUID: Int] = [:]

        init(days: Int) {
            load = Array(repeating: 0, count: days)
            itemLoad = Array(repeating: [:], count: days)
            assigned = Array(repeating: [], count: days)
        }
    }

    /// How far a day may rise past its cap to take unmet work before a decision is asked for.
    static var stretch: Double { 1.2 }

    /// A day's room for work: its cap, and never into the free time it keeps.
    func dayCap(_ di: Int) -> Int { max(0, min(days[di].studyCap, days[di].freeTotal - days[di].freeFloor)) }

    /// Free time the day took that you didn't choose to spend (§13 Q5: the plan not matching the day) below this
    /// is noise and doesn't move work.
    static var takenMinimum: Int { 30 }

    /// Today's cap as the day began: its free time measured from the morning, around what was fixed ahead (the
    /// timetable, events, sessions pinned for later), so today's share doesn't shrink as the clock runs (§2.1 #3).
    /// `planned` is that cap; `now` also takes off the free time the day has since taken.
    func wholeDayCaps() -> (planned: Int, now: Int) {
        let today = cal.startOfDay(for: input.now)
        var morning = input
        morning.now = today
        morning.horizonDays = 1
        morning.entries = input.entries.filter { $0.repeats != nil || $0.source == .calendar || $0.start >= input.now || $0.start < today }
        var c = Planner.Context(input: morning)
        c.buildDays()
        guard let day = c.days.first, let mine = days.first else { return (0, 0) }
        func cap(_ free: Int) -> Int { max(0, min(mine.studyCap, free - mine.freeFloor)) }
        return (cap(day.freeTotal), cap(day.freeTotal - timeTaken(from: day.free)))
    }

    /// Minutes of the morning's free time that went, before now, to things that weren't work or rest: an
    /// appointment, practice running long, travel, chores. Scrolling or resting there doesn't count (you chose it), nor
    /// sleep, meals and routines (the morning already planned them).
    func timeTaken(from free: [Interval]) -> Int {
        let today = Days.dayInterval(input.now, cal), tree = input.categories
        let planned = [CategoryTree.sleep, CategoryTree.meals, CategoryTree.gettingReady, CategoryTree.windDown]
        let taken = input.entries.compactMap { e -> DateInterval? in
            guard e.taskId == nil, e.repeats == nil, e.source != .calendar, e.source != .plan, e.start >= today.start, e.start < input.now,
                  tree.group(e.category) == .essential || tree.isUnder(e.category, CategoryTree.school)
                    || tree.isUnder(e.category, CategoryTree.extracurricular),
                  !planned.contains(where: { tree.isUnder(e.category, $0) }) else { return nil }
            let end = min(e.end ?? input.now, input.now)
            return end > e.start ? DateInterval(start: e.start, end: end) : nil
        }
        var seconds = 0.0
        for f in free where f.end > f.start {
            for t in taken { seconds += DateInterval(start: f.start, end: f.end).intersection(with: t)?.duration ?? 0 }
        }
        let minutes = Int(seconds / 60)
        return minutes >= Self.takenMinimum ? minutes : 0
    }

    /// Required work done today, whatever it was on: it all counts toward today's budget.
    func requiredDoneToday() -> Int {
        input.items.filter(\.isRequired).reduce(0) { $0 + loggedToday($1) }
    }

    mutating func level() {
        guard !days.isEmpty else { return }
        var caps = days.indices.map { dayCap($0) }
        let done = requiredDoneToday()
        var whole = caps
        let wholeCaps = wholeDayCaps()
        whole[0] = wholeCaps.now
        func over(_ c: [Int]) -> [Int] { c.map { Int(Double($0) * Self.stretch) / 5 * 5 } }
        let demands = buildDemands()
        let start = best(buildDemands(asOfDayStart: true), caps: whole, stretched: over(whole))
        let share = start.load[0]
        var moved = 0
        if wholeCaps.planned > wholeCaps.now {
            var planned = whole
            planned[0] = wholeCaps.planned
            moved = max(0, best(buildDemands(asOfDayStart: true), caps: planned, stretched: over(planned)).load[0] - share)
        }
        let timeLeft = days[0].free.reduce(0) { $0 + $1.minutes }
        caps[0] = min(max(0, share - done), timeLeft)
        // What today still owes, task by task: its share as the day began less what's been put into it. Work past a
        // task's share, or on something that wasn't in today's, comes off the end of the queue.
        var owed: [(demand: Planner.Demand, minutes: Int)] = []
        var room = caps[0]
        for u in ordered(start.assigned[0], on: 0) where u.demand.item.isOpen {
            let left = min(room, max(0, u.minutes - loggedToday(u.demand.item)))
            guard left > 0 else { continue }
            owed.append((u.demand, left))
            room -= left
        }
        var stretched = over(caps)
        stretched[0] = caps[0]
        let lv = best(demands, caps: caps, stretched: stretched, today: owed)
        for (id, m) in lv.short { shortfalls[id, default: 0] += m }
        for di in days.indices {
            let units = ordered(lv.assigned[di], on: di)
            let queue = units.map { u in
                QueueItem(id: Planner.stableUUID("q|\(u.demand.item.id)|\(u.demand.isReview)|\(Int(days[di].start.timeIntervalSince1970))"),
                          itemId: u.demand.item.id, title: u.demand.title, minutes: u.minutes, isReview: u.demand.isReview,
                          hint: u.demand.hint.isEmpty ? nil : u.demand.hint)
            }
            var asks: [UUID: Int] = [:]
            for p in di == 0 ? start.assigned[0] : lv.assigned[di] { asks[p.demand.item.id, default: 0] += p.minutes }
            budgets.append(DayBudget(day: days[di].start, share: di == 0 ? max(share, done + lv.load[0]) : lv.load[di],
                                     done: di == 0 ? done : 0, cap: di == 0 ? whole[0] : caps[di], queue: queue, asks: asks,
                                     moved: di == 0 ? moved : 0))
            pour(units, into: di)
        }
        openWork = openQueue()
    }

    /// The leveling, and when not everything fits, the one where what matters most keeps its time and the shortfall
    /// lands on what matters least.
    func best(_ demands: [Planner.Demand], caps: [Int], stretched: [Int],
              today: [(demand: Planner.Demand, minutes: Int)] = []) -> Leveling {
        let lv = leveled(demands, caps: caps, stretched: stretched, today: today)
        guard !lv.short.isEmpty else { return lv }
        func cost(_ l: Leveling) -> Int {
            l.short.reduce(0) { sum, s in sum + s.value * (input.items.first { $0.id == s.key }.map { $0.importance * $0.importance } ?? 9) }
        }
        let triaged = leveled(demands, caps: caps, stretched: stretched, today: today, triage: true)
        return cost(triaged) < cost(lv) ? triaged : lv
    }

    /// Levels the demands under `caps`, the earliest deadline first: each goes before its buffer if there's room,
    /// else up to its deadline. What still can't fit may use the `stretched` caps; the rest is short. `today` is
    /// what today already owes (it goes on today first).
    func leveled(_ all: [Planner.Demand], caps: [Int], stretched: [Int]? = nil,
                 today: [(demand: Planner.Demand, minutes: Int)] = [], triage: Bool = false) -> Leveling {
        var lv = Leveling(days: days.count)
        var demands = all
        for owed in today {
            var left = owed.minutes
            for i in demands.indices where left > 0 && demands[i].item.id == owed.demand.item.id && demands[i].isReview == owed.demand.isReview {
                let take = min(left, demands[i].minutes)
                var piece = demands[i]
                piece.minutes = take
                lv.assigned[0].append((piece, take))
                lv.load[0] += take
                lv.itemLoad[0][piece.item.id, default: 0] += take
                demands[i].minutes -= take
                left -= take
            }
        }
        demands.removeAll { $0.minutes <= 0 }
        let steps = Dictionary(grouping: input.items.filter { $0.isOpen && $0.parentId != nil && $0.isRequired }, by: \.parentId)
        let byItem = Dictionary(grouping: demands, by: { $0.item.id })
        var chains = steps.values.map { $0.sorted(by: WorkItem.stepOrder) }.sorted { $0[0].id.uuidString < $1[0].id.uuidString }
        let inChain = Set(chains.flatMap { $0.map(\.id) })
        var eligible = demands.filter { !inChain.contains($0.item.id) }
        var after: [UUID: Int] = [:]
        let horizonEnd = days.last.flatMap { cal.date(byAdding: .day, value: 1, to: $0.start) } ?? input.now
        while !eligible.isEmpty || !chains.isEmpty {
            for chain in chains {
                let step = chain[0]
                let work = byItem[step.id] ?? []
                if let prior = step.prerequisiteStep, (lv.short[prior] ?? 0) + (shortfalls[prior] ?? 0) > 0 {
                    lv.short[step.id, default: 0] += work.reduce(0) { $0 + $1.minutes }
                    continue
                }
                let from = after[step.id].map { days[$0].start } ?? input.now
                eligible += work.map { demand in
                    var d = demand
                    d.earliest = max(d.earliest, from)
                    d.floor = max(d.floor ?? input.now, from)
                    return d
                }
            }
            var pending = eligible.sorted {
                // A daily share can't move to another day, so it takes its place first; then a pick for today.
                if $0.daily != $1.daily { return $0.daily }
                if $0.picked != $1.picked { return $0.picked }
                if triage, ($0.item.importance >= 4) != ($1.item.importance >= 4) { return $0.item.importance >= 4 }
                if $0.item.due != $1.item.due { return $0.item.due < $1.item.due }
                if $0.latest != $1.latest { return $0.latest < $1.latest }
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.item.id.uuidString < $1.item.id.uuidString
            }
            eligible.removeAll()
            pending = pending.compactMap { d in
                fit(d, into: &lv, caps: caps, wide: false).flatMap { fit($0, into: &lv, caps: caps, wide: true) }
            }
            if let stretched { pending = pending.compactMap { fit($0, into: &lv, caps: stretched, wide: true) } }
            pending.removeAll(where: \.daily)
            for d in pending where !(d.latest >= horizonEnd && d.item.parentId == nil) {
                lv.short[d.item.id, default: 0] += d.minutes
            }
            chains = chains.compactMap { chain in
                guard chain.count > 1 else { return nil }
                let last = lv.itemLoad.indices.last { lv.itemLoad[$0][chain[0].id, default: 0] > 0 }
                after[chain[1].id] = max(last ?? 0, after[chain[0].id] ?? 0)
                return Array(chain.dropFirst())
            }
        }
        return lv
    }

    /// The free minutes of a day before a time (all of it when the time is later).
    func freeBefore(_ di: Int, _ limit: Date, light: Bool) -> Int {
        days[di].free.reduce(0) { sum, iv in
            guard light || !iv.light else { return sum }
            return sum + max(0, Int(min(iv.end, limit).timeIntervalSince(iv.start) / 60))
        }
    }

    /// Puts a session on the least loaded day of its window that has room for it, nearest its own day on a tie;
    /// a session no day can hold whole is cut to the roomiest day. Returns what's left of it.
    func fit(_ demand: Planner.Demand, into lv: inout Leveling, caps: [Int], wide: Bool) -> Planner.Demand? {
        var d = demand
        let id = d.item.id
        let wide = wide && !d.daily
        let limit = d.isReview ? min(d.latest, d.item.due) : d.item.due
        let from = wide ? (d.floor ?? d.earliest) : d.earliest
        let first = max(0, dayIndex(of: from)), last = min(days.count - 1, dayIndex(of: wide ? limit : d.latest))
        guard first <= last else { return d }
        let limitDay = dayIndex(of: limit)
        func room(_ di: Int) -> Int {
            var r = caps[di] - lv.load[di]
            if let most = d.item.maxMinutesPerDay { r = min(r, most - lv.itemLoad[di][id, default: 0]) }
            r = min(r, days[di].maxBlock == Int.max ? r : days[di].maxBlock * 4)
            if di == limitDay { r = min(r, freeBefore(di, limit, light: d.item.isLight) - lv.itemLoad[di][id, default: 0]) }
            return r
        }
        func put(_ minutes: Int, _ di: Int) {
            lv.load[di] += minutes
            lv.itemLoad[di][id, default: 0] += minutes
            var piece = d
            piece.minutes = minutes
            lv.assigned[di].append((piece, minutes))
            d.minutes -= minutes
        }
        while d.minutes > 0 {
            let rooms = (first...last).map { ($0, room($0)) }
            let ideal = d.preferredDay ?? first
            let whole = rooms.filter { $0.1 >= d.minutes }.map(\.0)
            if let di = whole.min(by: { a, b in
                if d.isReview, abs(a - ideal) != abs(b - ideal) { return abs(a - ideal) < abs(b - ideal) }
                let (ha, hb) = (lv.itemLoad[a][id, default: 0] > 0, lv.itemLoad[b][id, default: 0] > 0)
                if !d.isReview, ha != hb { return !ha }
                if lv.load[a] != lv.load[b] { return lv.load[a] < lv.load[b] }
                if abs(a - ideal) != abs(b - ideal) { return abs(a - ideal) < abs(b - ideal) }
                return a < b
            }) {
                put(d.minutes, di)
                break
            }
            guard d.item.sessionMinutes == nil,
                  let part = rooms.filter({ $0.1 >= Planner.minChunk }).max(by: { ($0.1, -$0.0) < ($1.1, -$1.0) }) else { break }
            put(part.1 / 5 * 5 >= Planner.minChunk ? part.1 / 5 * 5 : part.1, part.0)
        }
        return d.minutes > 0 ? d : nil
    }

    // MARK: The queue

    /// The goal a task's hours go to: its own (or its parent's), else a weekly target that counts its category, else
    /// the root it is filed under.
    func goalKey(_ item: WorkItem) -> (key: String, weight: Int?) {
        let parent = item.parentId.flatMap { id in input.items.first { $0.id == id } }
        let category = input.categories.taskCategory(item, parent: parent)
        let goals = input.goals.filter { $0.active && $0.direction == .atLeast && !$0.isCount }
        let goal = (item.goalId ?? parent?.goalId).flatMap { id in goals.first { $0.id == id } }
            ?? goals.first { $0.counts(category, tree: input.categories) }
        if let goal { return (goal.id.uuidString, goal.target * (goal.period == .day ? 7 : 1)) }
        return (input.categories.path(category).first?.id ?? category, nil)
    }

    /// v2.1 §9: today's latest mood said low energy, so light items go first.
    var lowEnergyToday: Bool {
        input.moods.filter { cal.isDate($0.at, inSameDayAs: input.now) }.max { $0.at < $1.at }.map { ($0.energy ?? 3) <= 2 } ?? false
    }

    /// A day's sessions as one row per task, in the order to take them: what's due by tomorrow first, then the goals
    /// in turn, each by its weekly target, so a day of one subject needs a reason (§5.4 #8).
    func ordered(_ pieces: [(demand: Planner.Demand, minutes: Int)], on di: Int) -> [(demand: Planner.Demand, minutes: Int)] {
        var rows: [(demand: Planner.Demand, minutes: Int)] = []
        for p in pieces {
            if let i = rows.firstIndex(where: { $0.demand.item.id == p.demand.item.id && $0.demand.isReview == p.demand.isReview }) {
                rows[i].minutes += p.minutes
            } else {
                rows.append(p)
            }
        }
        rows.sort { a, b in
            let (x, y) = (a.demand.item, b.demand.item)
            if x.due != y.due { return x.due < y.due }
            if x.parentId != nil, x.parentId == y.parentId, x.id != y.id { return WorkItem.stepOrder(x, y) }
            if a.demand.value != b.demand.value { return a.demand.value > b.demand.value }
            return x.id.uuidString < y.id.uuidString
        }
        let soon = cal.date(byAdding: .day, value: 2, to: days[di].start) ?? days[di].start
        let picked = di == 0 ? pickedFirst : nil
        var out = rows.filter { $0.demand.item.id == picked } + rows.filter { $0.demand.item.due < soon && $0.demand.item.id != picked }
        let rest = rows.filter { $0.demand.item.due >= soon && $0.demand.item.id != picked }
        var groups: [(key: String, weight: Double, rows: [(demand: Planner.Demand, minutes: Int)], placed: Double)] = []
        for r in rest {
            let g = goalKey(r.demand.item)
            if let i = groups.firstIndex(where: { $0.key == g.key }) { groups[i].rows.append(r) }
            else { groups.append((g.key, Double(g.weight ?? 0), [r], 0)) }
        }
        for i in groups.indices where groups[i].weight <= 0 { groups[i].weight = Double(groups[i].rows.reduce(0) { $0 + $1.minutes }) }
        while let i = groups.indices.filter({ !groups[$0].rows.isEmpty })
            .min(by: { groups[$0].placed / groups[$0].weight < groups[$1].placed / groups[$1].weight }) {
            let next = groups[i].rows.removeFirst()
            groups[i].placed += Double(next.minutes)
            out.append(next)
        }
        if di == 0, lowEnergyToday {
            let first = out.prefix { $0.demand.item.id == picked }, rest = out.drop { $0.demand.item.id == picked }
            out = Array(first) + rest.filter { $0.demand.item.isLight } + rest.filter { !$0.demand.item.isLight }
        }
        return out
    }

    /// The forecast: the queue, in order, in the day's free time from now, in sessions of your focus length.
    mutating func pour(_ units: [(demand: Planner.Demand, minutes: Int)], into di: Int) {
        let focus = Int(input.learned.focusMinutes.rounded())
        for u in units {
            let d = u.demand
            var left = u.minutes
            let longest = d.item.sessionMinutes
                ?? max(Planner.minSession(d.item.kind), min(focus + 15, input.policy.maxBlockMinutes, days[di].maxBlock))
            let from = max(d.floor ?? input.now, nowRounded)
            let until = d.isReview ? min(d.latest, d.item.due) : d.item.due
            while left > 0 {
                let want = min(left, longest)
                var slot: (index: Int, start: Date, take: Int)?
                for (ii, iv) in days[di].free.enumerated() where !iv.light || d.item.isLight {
                    let start = max(iv.start, from)
                    let take = min(want, Int(min(iv.end, until).timeIntervalSince(start) / 60))
                    if take == want || (d.item.sessionMinutes == nil && take >= Planner.minChunk) {
                        slot = (ii, start, take)
                        break
                    }
                }
                guard let slot else { break }
                commit(demand: d, length: slot.take, dayIndex: di, intervalIndex: slot.index, start: slot.start,
                       usesFreeTime: false, borrowsSleep: false)
                left -= slot.take
            }
        }
    }

    /// Open work (no deadline), for "When you're ahead": the goals in turn, a session of each.
    func openQueue() -> [QueueItem] {
        let parents = Set(input.items.filter(\.isOpen).compactMap(\.parentId))
        let focus = max(Planner.minChunk, Int(input.learned.focusMinutes.rounded()))
        let open = input.items.filter { $0.isOpen && !$0.isRequired && !parents.contains($0.id) && ($0.notBefore ?? input.now) <= input.now }
            .sorted { ($1.importance, $0.createdAt, $0.id.uuidString) < ($0.importance, $1.createdAt, $1.id.uuidString) }
        var groups: [(key: String, weight: Double, items: [WorkItem], placed: Double)] = []
        for item in open {
            let g = goalKey(item)
            if let i = groups.firstIndex(where: { $0.key == g.key }) { groups[i].items.append(item) }
            else { groups.append((g.key, Double(g.weight ?? 0), [item], 0)) }
        }
        for i in groups.indices where groups[i].weight <= 0 { groups[i].weight = 60 }
        var out: [QueueItem] = []
        while let i = groups.indices.filter({ !groups[$0].items.isEmpty })
            .min(by: { groups[$0].placed / groups[$0].weight < groups[$1].placed / groups[$1].weight }) {
            let item = groups[i].items.removeFirst()
            let minutes = item.isOpenEnded ? focus : min(focus + 15, max(5, remainingMinutes(item)))
            groups[i].placed += Double(minutes)
            out.append(QueueItem(id: Planner.stableUUID("o|\(item.id)"), itemId: item.id, title: item.title, minutes: minutes))
        }
        return out
    }
}
