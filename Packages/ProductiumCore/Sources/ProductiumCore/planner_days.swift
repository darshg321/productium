import Foundation

// The days the planner fills: wake, bed, what's fixed, the free time left and how much work each can take.
extension Planner.Context {
    typealias Interval = Planner.Interval

    mutating func buildDays() {
        let today = cal.startOfDay(for: input.now)
        computeTodayModifiers(today: today)
        for i in 0..<input.horizonDays {
            guard let day = cal.date(byAdding: .day, value: i, to: today),
                  let tomorrow = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            let school = isSchoolDay(day)
            let wp = wakePlan(on: day)
            if i > 0 || wp.wake > input.now { wakePlans.append(wp) }
            let nextWake = wakePlan(on: tomorrow).wake
            let bedtime = nextWake.addingTimeInterval(-Double(sleepMinutes) * 60)
            let lim = limits(day)
            let windDown = prefs.assumeRoutines == false ? 0 : lim.windDownMinutes ?? prefs.windDownMinutes
            let workEnd = bedtime.addingTimeInterval(-Double(windDown) * 60)

            var (busy, fixed) = busyAndFixed(on: day, tomorrow: tomorrow, wake: wp.wake)
            meals(on: day, busy: &busy, fixed: &fixed)
            habits(on: day, wake: wp.wake, bedtime: bedtime, busy: &busy, fixed: &fixed)
            let free = freeIntervals(dayIndex: i, day: day, wake: wp.wake, workEnd: workEnd, limits: lim, busy: busy)
            let (cap, floor) = caps(dayIndex: i, school: school, limits: lim)

            var d = Planner.Day(index: i, start: day, isSchoolDay: school, wake: wp.wake, workEnd: workEnd,
                                bedtime: bedtime, nextWake: nextWake, free: free, fixed: fixed,
                                studyCap: cap, freeFloor: floor, freeTotal: free.reduce(0) { $0 + $1.minutes })
            d.maxBlock = lim.maxBlockMinutes ?? Int.max
            if i == 0 { d.studyUsed = workDone(on: day) }
            days.append(d)
        }
    }

    /// Work already tracked that day: it counts toward the day's cap.
    func workDone(on day: Date) -> Int {
        AdherenceLearner.work(input.entries, day: Days.dayInterval(day, cal), tree: input.categories, now: input.now)
            .reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
    }

    /// The day's classes and events (not task sessions), as anchors for routines.
    func commitments(on day: Date) -> [(start: Date, end: Date, kind: CommitmentKind)] {
        fixedEntries(on: day).filter { $0.taskId == nil }.map {
            (start: $0.start, end: $0.end,
             kind: input.categories.isUnder($0.category, CategoryTree.school) ? CommitmentKind.school : .other)
        }
    }

    /// Routines, fixed entries, overnight entries and locked blocks: time the plan can't use.
    func busyAndFixed(on day: Date, tomorrow: Date, wake: Date) -> (busy: [Interval], fixed: [PlannedBlock]) {
        var busy: [Interval] = []
        var fixed: [PlannedBlock] = []
        if let r = routine("get_ready", on: day) {
            fixed.append(PlannedBlock(id: stableId("r", r.id, day), kind: .routine, start: wake,
                                      end: wake.addingTimeInterval(Double(r.minutes) * 60), title: r.name,
                                      sourceId: "routine:\(r.id)"))
        }
        let todays = commitments(on: day)
        for r in routines where r.enabled && r.anchor != .afterWake {
            let anchored = todays.filter { r.anchorKind == nil || $0.kind == r.anchorKind }
            var s: Date?, e: Date?
            if r.anchor == .beforeFirstCommitment, let f = anchored.min(by: { $0.start < $1.start }) {
                e = f.start; s = f.start.addingTimeInterval(-Double(r.minutes) * 60)
            } else if r.anchor == .afterLastCommitment, let l = anchored.max(by: { $0.end < $1.end }) {
                s = l.end; e = l.end.addingTimeInterval(Double(r.minutes) * 60)
            }
            if let s, let e {
                busy.append(Interval(start: s, end: e))
                fixed.append(PlannedBlock(id: stableId("r", r.id, day), kind: .routine, start: s, end: e, title: r.name,
                                          sourceId: "routine:\(r.id)"))
            }
        }
        for de in overnightEntries where de.start < day && de.end > day && de.end > input.now && de.busy && !de.running {
            busy.append(Interval(start: de.start, end: de.end))
        }
        for de in fixedEntries(on: day) {
            busy.append(Interval(start: de.start, end: de.end))
            fixed.append(PlannedBlock(id: Planner.stableUUID("entry|\(de.id)"), kind: de.taskId != nil ? .work : .commitment,
                                      start: de.start, end: de.end, title: de.title, itemId: de.taskId,
                                      hint: de.taskId != nil ? "You chose this time" : nil, sourceId: "entry:\(de.id)"))
        }
        return (busy, fixed)
    }

    /// v1.7.6: lunch and dinner every day at their learned times. A meal of yours near that time (logged, or a
    /// timetable lunch) is that meal: the learned one steps aside.
    func meals(on day: Date, busy: inout [Interval], fixed: inout [PlannedBlock]) {
        let beliefs = input.beliefs
        let meals = entries(on: day).filter { $0.source != .plan && input.categories.isUnder($0.category, CategoryTree.meals) }
            + openEntries(on: day).filter { $0.title.plainKey.contains("lunch") }
        for (meal, title) in [("lunch", "Lunch"), ("dinner", "Dinner")] where prefs.assumeRoutines != false {
            let minutes = beliefs.minutes("routines.\(meal)Minutes")
            let s = at(day, TimeOfDay(minutes: beliefs.minutes("routines.\(meal)Time")))
            let e = s.addingTimeInterval(Double(minutes) * 60)
            guard minutes > 0, !meals.contains(where: { $0.start < e.addingTimeInterval(5400) && s.addingTimeInterval(-5400) < $0.end }),
                  !busy.contains(where: { $0.start < e && s < $0.end }) else { continue }
            busy.append(Interval(start: s, end: e))
            fixed.append(PlannedBlock(id: stableId("m", meal, day), kind: .meal, start: s, end: e, title: title))
        }
    }

    /// D7: habits keep their usual slot when it's free (planned and assumed, like any routine).
    func habits(on day: Date, wake: Date, bedtime: Date, busy: inout [Interval], fixed: inout [PlannedBlock]) {
        for h in input.habits where !prefs.schoolDays.isEmpty
            && (prefs.assumeRoutines != false || ![CategoryTree.windDown, CategoryTree.gettingReady].contains(h.category))
            && ((prefs.planSleep ?? (prefs.assumeRoutines != false)) || h.category != CategoryTree.sleep) {
            let s = at(day, h.start), e = s.addingTimeInterval(Double(h.minutes) * 60)
            guard s >= wake, e <= bedtime, !busy.contains(where: { $0.start < e && s < $0.end }) else { continue }
            busy.append(Interval(start: s, end: e))
            fixed.append(PlannedBlock(id: stableId("h", h.key, day), kind: .routine, start: s, end: e, title: h.title,
                                      hint: Habits.note, sourceId: "habit:\(h.category)"))
        }
    }

    /// From getting ready (or now) to the end of work, less what's busy; open time is light.
    func freeIntervals(dayIndex i: Int, day: Date, wake: Date, workEnd: Date, limits lim: PlannerLimits,
                       busy: [Interval]) -> [Interval] {
        let ready = prefs.assumeRoutines == false ? 0 : routine("get_ready", on: day)?.minutes ?? Planner.morningRoutineMinutes
        var studyFrom = wake.addingTimeInterval(Double(ready) * 60)
        if i == 0 { studyFrom = max(studyFrom, nowRounded) }
        let studyTo = min(workEnd, lim.noStudyAfter.map { at(day, $0) } ?? workEnd)
        let window = studyFrom < studyTo ? [Interval(start: studyFrom, end: studyTo)] : []
        let opens = openEntries(on: day).map { Interval(start: $0.start, end: $0.end) }
        // v1.6 C3: no rushed session squeezed in between getting ready and leaving for school.
        let firstClass = commitments(on: day).filter { $0.kind == .school }.map(\.start).min()
        return Planner.markLight(Planner.subtract(window, busy), opens).filter { iv in
            iv.minutes >= 5 && !(firstClass.map { iv.end <= $0 && iv.minutes < 30 } ?? false)
        }
    }

    /// The day's study capacity and the free time it keeps.
    func caps(dayIndex i: Int, school: Bool, limits lim: PlannerLimits) -> (studyCap: Int, freeFloor: Int) {
        var cap = Double(capacity(school)) * input.learned.loadFactor
            * input.policy.capacityMultiplier * (lim.capacityFactor ?? 1)
        if i == 0 { cap *= todayFactor }
        let floor = Int(Double(input.beliefs.minutes(school ? "study.schoolDayFreeTime" : "study.freeDayFreeTime"))
            * input.policy.freeTimeMultiplier)
        return (Int(cap), floor)
    }

    mutating func computeTodayModifiers(today: Date) {
        defer {
            if !input.lightenToday && todayFactor < 1 {
                todayFactor = 1
                warnings.removeAll()
                warnings.append(PlanWarning(level: .info, message: "Hard day, but the week has no room to move work. Start with the easiest part of the next step."))
            }
        }
        if let h = input.health.first(where: { cal.isDate($0.day, inSameDayAs: today) }),
           let slept = h.sleepMinutes {
            lastNightDebt = max(0, prefs.sleepNeedMinutes - slept)
            if lastNightDebt >= 120 {
                todayFactor *= 0.8
                warnings.append(PlanWarning(level: .info, message: "Short night (\(slept / 60)h \(slept % 60)m). Today's plan is lighter. No late studying, and bed on time beats catching up."))
            } else if lastNightDebt >= 60 {
                todayFactor *= 0.9
            }
        }
        if let mood = input.moods.filter({ cal.isDate($0.at, inSameDayAs: today) }).max(by: { $0.at < $1.at }) {
            switch mood.mood {
            case ...2:
                todayFactor *= 0.75
                warnings.append(PlanWarning(level: .info, message: "Rough day, so today asks for less. Start with something small. A few minutes of progress usually lifts mood more than waiting until you feel like it."))
            case 3: todayFactor *= 0.95
            default: break
            }
            if let e = mood.energy, e <= 2 { todayFactor *= 0.9 }
        }
    }
}
