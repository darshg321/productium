import Foundation

/// Phone signals the sleep estimate reads, keyed by the start of the day they belong to.
public enum SleepMarkers {
    /// First Pickup from Screen Time screenshots: you woke at or before it.
    public static func firstPickups(_ screen: [ScreenDay], calendar cal: Calendar) -> [Date: Date] {
        var out: [Date: Date] = [:]
        for d in screen where d.source == "screenshot" {
            guard let m = d.firstPickup else { continue }
            let day = cal.startOfDay(for: d.day)
            out[day] = cal.date(byAdding: .minute, value: m, to: day)
        }
        return out
    }

    /// The last time the charger went in between 6 pm the evening before and 3 am.
    public static func charging(_ plugs: [Date], days: [Date], calendar cal: Calendar) -> [Date: Date] {
        var out: [Date: Date] = [:]
        for d in days.map({ cal.startOfDay(for: $0) }) {
            let from = d.addingTimeInterval(-6 * 3600), to = d.addingTimeInterval(3 * 3600)
            if let t = plugs.filter({ $0 >= from && $0 <= to }).max() { out[d] = t }
        }
        return out
    }
}
