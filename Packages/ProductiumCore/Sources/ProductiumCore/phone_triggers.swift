import Foundation

// v2.1 §2.2, §5: cheap, reliable triggers from Shortcuts automations, each one automation that runs without asking.
// The charger at night or Sleep Focus starts Sleep; joining the home or school Wi-Fi ends the trip there.

public enum PhoneTrigger: String, CaseIterable, Sendable {
    case chargerConnected, sleepFocusOn, homeWiFi, schoolWiFi

    public var title: String {
        switch self {
        case .chargerConnected: return "Charger Connected"
        case .sleepFocusOn: return "Sleep Focus On"
        case .homeWiFi: return "Home Wi-Fi Joined"
        case .schoolWiFi: return "School Wi-Fi Joined"
        }
    }
}

public enum PhoneTriggers {
    public enum Action: Equatable, Sendable {
        case start(String)
        case stop
    }

    /// The charger counts as bedtime from this long before the planned bedtime (or 22:00) until 4:00.
    public static let nightBefore: TimeInterval = 90 * 60

    public static func isNight(_ now: Date, plan: Plan, calendar cal: Calendar) -> Bool {
        let hour = cal.component(.hour, from: now)
        if hour < 4 { return true }
        let bed = plan.blocks.filter { $0.kind == .sleep && cal.isDate($0.start, inSameDayAs: now) }.map(\.start).min()
            ?? cal.date(bySettingHour: 22, minute: 0, second: 0, of: now) ?? now
        return now >= bed.addingTimeInterval(-nightBefore)
    }

    /// What a trigger does now, if anything.
    public static func action(_ t: PhoneTrigger, now: Date, plan: Plan, running: Entry?, tree: CategoryTree, calendar cal: Calendar) -> Action? {
        let asleep = running.map { tree.isUnder($0.category, CategoryTree.sleep) } ?? false
        switch t {
        case .chargerConnected:
            return !asleep && isNight(now, plan: plan, calendar: cal) ? .start("Sleep") : nil
        case .sleepFocusOn:
            return asleep ? nil : .start("Sleep")
        case .homeWiFi, .schoolWiFi:
            guard let r = running, r.title == Commute.title || tree.isUnder(r.category, CategoryTree.travel) else { return nil }
            return .stop
        }
    }

    /// An automation that used to run and has been silent this long is shown on Today, once (§5).
    public static let silentAfter: TimeInterval = 3 * 86400
}
