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
              LocalStore.defaults.string(forKey: "metrics.day") != DayKeys.key(yesterday, cal), isTracked(yesterday) else { return }
        LocalStore.defaults.set(DayKeys.key(yesterday, cal), forKey: "metrics.day")
        let range = DateInterval(start: yesterday, end: today)
        let c = TimeLog.coverage(TimeLog.past(state.entries, in: range, now: now, book: state.dayRules, calendar: cal))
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
}
