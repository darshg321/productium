import Foundation
import UserNotifications
import ProductiumCore

extension AppModel {
    /// v1.8 §9: once a day, yesterday's baseline: time by how it's known, notifications that reached you, plan
    /// changes that moved something, and automatic logs kept.
    func logDailyMetrics() async {
        let now = Date()
        let today = cal.startOfDay(for: now)
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today),
              LocalStore.defaults.string(forKey: LocalStore.Key.metricsDay) != DayKeys.key(yesterday, cal), isTracked(yesterday) else { return }
        LocalStore.defaults.set(DayKeys.key(yesterday, cal), forKey: LocalStore.Key.metricsDay)
        let range = DateInterval(start: yesterday, end: today)
        let c = TimeLog.coverage(state.past(in: range, now: now, calendar: cal))
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications().filter { range.contains($0.date) }
        let kinds = Dictionary(grouping: delivered, by: { $0.request.identifier.split(separator: ".").prefix(2).joined(separator: ".") })
            .map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
        let events = state.telemetry.events.filter { range.contains($0.at) }
        let replans = events.filter { $0.name == "replan" }
        let moved = replans.filter { ($0.detail["moved"].flatMap(Int.init) ?? 0) > 0 }.count
        let answered = events.filter { $0.area == .notification && $0.name == "answered" }.count
        log(.lifecycle, "daily_metrics", [
            "day": DayKeys.key(yesterday, cal), "told": "\(c.told)", "measured": "\(c.measured)", "assumed": "\(c.assumed)",
            "unknown": "\(c.unknown)", "notifications": "\(delivered.count)", "notificationKinds": kinds, "answered": "\(answered)",
            "replans": "\(replans.count)", "replansMoved": "\(moved)",
            "autoKept": "\(events.filter { $0.name == "auto_kept" }.count)", "autoDeleted": "\(events.filter { $0.name == "auto_deleted" }.count)",
        ].filter { !$0.value.isEmpty })
    }

    func dayInputs(_ day: Date) -> DayInputs {
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        var x = DayInputs(day: day, entries: state.entries, categories: state.categories,
                         routines: routines, itemsById: itemsById,
                         health: state.health.first { cal.isDate($0.day, inSameDayAs: day) },
                         nextHealth: state.health.first { cal.isDate($0.day, inSameDayAs: next) },
                         screen: state.screen.first { cal.isDate($0.day, inSameDayAs: day) }, prefs: state.prefs,
                         motion: state.motion, scrollSessions: Friction.log.sessions,
                         scrollingApps: state.scrollingApps, progress: state.progress, dayRules: state.dayRules)
        x.homeArrivals = state.homeArrivals(in: Days.dayInterval(day, cal))
        return x
    }

    /// Every Life Metric as a daily series (Part G). Built on demand; it's a few hundred points.
    func metricSeries(days n: Int = 120) -> [MetricID: MetricSeries] {
        let today = cal.startOfDay(for: Date())
        let days = (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        var planned: [Date: Int] = [:]
        for d in days {
            let m = PlanHistory.plannedMinutes(on: d, history: state.planHistory, plan: state.plan, calendar: cal)
            if m > 0 { planned[d] = m }
        }
        let x = MetricsInput(days: days, screen: ScreenSeries.daily(screen: state.screen, averages: state.screenAverages, days: days, calendar: cal),
                             screenDays: state.screen, health: state.health, moods: state.moods, items: state.items,
                             progress: state.progress, entries: state.entries, categories: state.categories, now: Date(),
                             dayRules: state.dayRules, planned: planned,
                             sleepNeed: state.prefs.sleepNeedMinutes,
                             away: PlaceTime.awayMinutes(visits: state.visits, home: state.savedHome,
                                                         now: Date(), calendar: cal),
                             plannedBed: state.plannedBedtimes)
        return MetricsBuilder.series(x, calendar: cal)
    }

    func dayTotals(last n: Int, includeToday: Bool = false) -> [DayTotals] {
        let today = cal.startOfDay(for: Date())
        return (0..<n).reversed().compactMap { i -> DayTotals? in
            guard let d = cal.date(byAdding: .day, value: -(i + (includeToday ? 0 : 1)), to: today) else { return nil }
            let planned = PlanHistory.plannedMinutes(on: d, history: state.planHistory, plan: state.plan, calendar: cal)
            return Insights.dayTotals(dayInputs(d), plannedStudy: planned, moods: state.moods,
                                      screenTarget: state.taper.targetMinutes, calendar: cal, now: Date())
        }
    }

    func segments(on day: Date) -> [Segment] {
        TimelineBuilder.segments(dayInputs(day), calendar: cal, now: Date())
    }
}
