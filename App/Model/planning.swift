import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    /// The log as instants (starts and ends) over the last `days` days, for the estimators that work on instants.
    func recentCheckIns(days: Int = 21) -> [CheckIn] {
        let now = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)) ?? now
        return CheckIns.derive(state.entries, tree: state.categories, in: DateInterval(start: start, end: now), now: now,
                               book: state.dayRules, calendar: cal)
    }

    /// How long getting ready and the trips to and from school take, read from the log (O4: not stored).
    var routines: [Routine] {
        Routine.fromLog(state.entries, tree: state.categories, now: Date(), book: state.dayRules, calendar: cal)
    }

    var itemsById: [UUID: WorkItem] { Dictionary(uniqueKeysWithValues: state.items.map { ($0.id, $0) }) }

    func replan() {
        guard canAct else { save(); return }
        let now = Date()
        let started = SuspendingClock.now
        let key = planInputKey(now: now)
        guard key != lastPlanInput else {
            afterReplan()
            return
        }
        lastPlanInput = key
        let previousPlan = state.plan
        runPlanner(now: now)
        writePlanEntries(now: now)
        logReplan(from: previousPlan, now: now, took: started.duration(to: .now))
        checkGoalMoments()
        afterReplan()
    }

    /// What the planner reads, hashed (per 15 minutes): unchanged, `replan` keeps the plan it has. Every start and
    /// stop changes the entries, so each one replans (v2.0 §5.4 #3).
    private func planInputKey(now: Date) -> Int {
        let entries = state.entries.filter { $0.source != .plan }
        var hash = Hasher()
        hash.combine(Int(now.timeIntervalSince1970 / 900))
        hash.combine(cal.timeZone.identifier)
        hash.combine(entries)
        hash.combine(state.items)
        hash.combine(state.rules)
        hash.combine(state.prefs)
        hash.combine(state.categories)
        hash.combine(state.dayRules)
        hash.combine(state.learned)
        hash.combine(state.health)
        hash.combine(state.moods)
        hash.combine(state.policy)
        hash.combine(state.beliefs)
        hash.combine(state.taskHistory)
        hash.combine(state.goals)
        return hash.finalize()
    }

    private func runPlanner(now: Date) {
        var tree = state.categories, items = state.items
        if tree.fileTasks(&items) > 0 {
            state.categories = tree
            state.items = items
        }
        let input = plannerInput(now: now)
        PlanHistory.record(previous: state.plan, into: &state.planHistory, now: now, calendar: cal)
        PlanHistory.recordBedtimes(plan: state.plan, into: &state.plannedBedtimes, now: now, calendar: cal)
        let (likely, forecast) = Planner.planWithForecast(input)
        state.plan = Planner.merge(previous: state.plan, new: likely, entries: state.entries, now: now, calendar: cal)
        if let forecast {
            log(.planner, "estimate_forecast", [
                "likelyMinutesShort": "\(forecast.likelyShortfalls.values.reduce(0, +))",
                "conservativeMinutesShort": "\(forecast.conservativeShortfalls.values.reduce(0, +))",
            ])
        }
    }

    private func writePlanEntries(now: Date) {
        // O3: the plan's future blocks are `plan` entries; what each day asked for is kept at its first plan.
        let assumeRoutines = state.prefs.assumeRoutines != false
        let planSleep = state.prefs.planSleep ?? assumeRoutines
        if !assumeRoutines || !planSleep {
            state.entries.removeAll { e in
                guard e.source == .plan, (e.end ?? now) > now else { return false }
                if e.category == CategoryTree.sleep { return !planSleep }
                return !assumeRoutines && [CategoryTree.windDown, CategoryTree.gettingReady].contains(e.category)
            }
        }
        PlanEntries.replace(in: &state.entries,
                            with: PlanEntries.from(state.plan, items: state.items, tree: state.categories, now: now, calendar: cal), now: now)
        // N / B2: phone use during planned Sleep becomes sensor entries, and Sleep starts after the last pickup.
        let uses = Friction.log.sessions.compactMap { s in s.endedAt.map { EntryBuilder.PhoneUse(start: s.openedAt, end: $0) } }
        let written = EntryBuilder.phoneAfterBedtime(uses, entries: &state.entries, now: now)
        if !written.isEmpty { log(.sensor, "phone_after_bedtime", ["entries": "\(written.count)"]) }
        let todayKey = DayKeys.key(now, cal)
        state.dayPlans[todayKey] = Accountability.asked(on: now, state: state, calendar: cal)
    }

    private func logReplan(from previousPlan: Plan, now: Date, took: Duration) {
        let changed = PlanChange.today(from: previousPlan, to: state.plan, items: state.items, now: now, calendar: cal)
        if !changed.isEmpty { planChanges = (now, changed) }
        log(.planner, "replan", [
            "ms": "\(Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000))",
            "blocks": "\(state.plan.blocks.count)", "warnings": "\(state.plan.warnings.count)",
            "decisions": FitDecisions.make(plan: state.plan, items: state.items, now: now)
                .map { "\(Ref.task($0.id)) \($0.minutes)m b\($0.band)" }.joined(separator: ", "),
            "moved": "\(PlanChange.moved(from: previousPlan, to: state.plan, now: now))",
            "shortfalls": state.plan.shortfalls.map { "\(Ref.task($0.key)) \($0.value)m" }.sorted().joined(separator: ", "),
        ].filter { !$0.value.isEmpty })
    }

    /// Every replan ends here, whether or not the plan changed.
    private func afterReplan() {
        applyLocationNeed()
        syncNowActivity()
        applyPlanEffects()
        save()
    }

    /// GPS only while moving is plausible (`LocationNeed`); visits, significant changes and geofences stay on.
    func applyLocationNeed() {
        let need = state.integrations.location ? LocationNeed.decide(state, now: Date(), calendar: cal) : .locationOff
        if need.mode != lastLocationNeed?.mode || need.reason != lastLocationNeed?.reason {
            log(.sensor, "location_need", ["mode": need.mode.rawValue, "why": need.reason])
        }
        lastLocationNeed = need
        LocationService.shared.apply(need)
    }

    /// Plans follow the phone's current time zone. After it changes, series keep their clock time (`Days.rezone`)
    /// and everything is planned and scheduled again; the caller replans.
    func followTimeZone() {
        NSTimeZone.resetSystemTimeZone()
        let zone = cal.timeZone
        let saved = LocalStore.defaults.string(forKey: LocalStore.Key.planTimeZone)
        guard saved != zone.identifier else { return }
        LocalStore.defaults.set(zone.identifier, forKey: LocalStore.Key.planTimeZone)
        guard let saved, let old = TimeZone(identifier: saved) else { return }
        let moved = Days.rezone(&state.entries, from: old, to: zone)
        lastPlanInput = nil
        lastEffects = nil
        lastScheduled = nil
        memoInputs = nil
        log(.lifecycle, "time_zone", ["from": saved, "to": zone.identifier, "series": "\(moved)"])
    }

    func plannerInput(now: Date) -> PlannerInput {
        var input = PlannerInput(now: now, calendar: cal, items: state.items,
                                 preferences: state.prefs, learned: state.learned,
                                 health: state.health, moods: state.moods, routines: routines,
                                 horizonDays: 14, policy: state.policy, beliefs: state.beliefs,
                                 dayRules: state.dayRules,
                                 entries: state.entries, rules: state.rules, categories: state.categories)
            .with(habits: Habits.detect(state.entries, tree: state.categories, now: now, calendar: cal),
                  atRisk: Set(state.items.filter { $0.isOpen && state.taskHistory.atRisk($0) }.map(\.id)))
        input.goals = state.goals
        return input
    }

    /// Where today stands: budget, the one line, the forecast and the offer once the budget is met (v2.0 §5.4).
    func dayStanding(now: Date = Date()) -> DayStanding {
        let yesterday = cal.date(byAdding: .day, value: -1, to: now) ?? now
        let asked = state.dayPlans[DayKeys.key(yesterday, cal)] ?? [:]
        let end = cal.startOfDay(for: now).addingTimeInterval(-1)
        var slipped: [UUID: Int] = [:]
        for (id, minutes) in asked {
            let short = minutes - TaskProgress.loggedToday(id, entries: state.entries, now: end, calendar: cal)
            if short > 0 { slipped[id] = short }
        }
        let energy = state.moods.last { cal.isDate($0.at, inSameDayAs: now) }?.energy
        return DayStandings.make(plan: state.plan, input: plannerInput(now: now), running: running, slipped: slipped, energy: energy)
    }

    /// The last `n` finished days: planned and done study, and the free time kept after school.
    func dayRecords(back n: Int) -> [DayRecord] {
        let today = cal.startOfDay(for: Date())
        let days = (1...n).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        return CapacityLearner.records(days: days, planHistory: state.planHistory, dayPlans: state.dayPlans, entries: state.entries,
                                       tree: state.categories, book: state.dayRules, now: Date(), progress: state.progress,
                                       isSchoolDay: isSchoolDay,
                                       eveningFree: { d in
                                           let segs = self.segments(on: d)
                                           guard let end = segs.filter({ [.school, .activities].contains($0.category) }).map(\.end).max() else { return nil }
                                           return segs.filter { $0.category == .free && $0.start >= end }.reduce(0) { $0 + $1.minutes }
                                       }, calendar: cal)
    }

    func learnCapacities() {
        state.beliefs = CapacityLearner.learn(state.beliefs, days: dayRecords(back: CapacityLearner.window), entries: state.entries,
                                              tree: state.categories, book: state.dayRules, now: Date(), calendar: cal)
    }

    /// Follow-through and good hours from each finished day's log (planner energy curve, weekly note, Review).
    func learnAdherence() {
        var learned = state.learned
        let read = AdherenceLearner.learn(&learned, history: state.planHistory, asked: state.dayPlans, entries: state.entries,
                                          items: state.items, tree: state.categories, now: Date(), calendar: cal)
        guard learned != state.learned else { return }
        state.learned = learned
        log(.planner, "adherence_learned", ["sessions": "\(read.count)", "done": "\(read.filter { $0.status == .done }.count)",
                                            "adherence": "\(Int(learned.adherence * 100))%",
                                            "goodHours": learned.goodHours().map(String.init).joined(separator: ",")])
    }
}

extension LocalStore.Key {
    /// The time zone the plan was last made in (`followTimeZone`).
    static let planTimeZone = "time.planZone"
}
