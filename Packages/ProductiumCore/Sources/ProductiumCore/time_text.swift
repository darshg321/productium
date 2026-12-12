import Foundation

/// Clock times as text: one 24-hour form and one 12-hour form.
public enum TimeText {
    /// "9:05", "18:30".
    public static func clock(_ d: Date, _ cal: Calendar) -> String { DateFormatter.local("H:mm", cal).string(from: d) }

    /// Minutes after midnight in the 24-hour form: 402 → "6:42".
    public static func clock(minutes m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }

    /// "9:05 PM", "12:00 AM"; `compact` drops the AM/PM and a ":00" ("9", "9:05").
    public static func clock12(_ d: Date, _ cal: Calendar, compact: Bool = false) -> String {
        let h = cal.component(.hour, from: d), m = cal.component(.minute, from: d)
        let h12 = h % 12 == 0 ? 12 : h % 12
        if compact && m == 0 { return "\(h12)" }
        let t = "\(h12):\(String(format: "%02d", m))"
        return compact ? t : "\(t) \(h < 12 ? "AM" : "PM")"
    }
}
