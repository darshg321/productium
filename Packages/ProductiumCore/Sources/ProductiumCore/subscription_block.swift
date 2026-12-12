import Foundation

/// When Claude's subscription is blocked until, from the server's limits and its last rate-limit event.
public enum SubscriptionBlock {
    /// `resets_at` as the server sends it (ISO 8601, with or without fractional seconds).
    public static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }

    /// The latest future reset of a full limit, or of a rejected / blocked event (its time in seconds or milliseconds).
    public static func until(limits: [(percent: Double, resetsAt: Date?)], eventStatus: String?, eventReset: Double?,
                             now: Date) -> Date? {
        var resets = limits.filter { $0.percent >= 100 }.compactMap(\.resetsAt)
        if let reset = eventReset, ["rejected", "blocked"].contains(eventStatus?.lowercased() ?? "") {
            resets.append(Date(timeIntervalSince1970: reset > 1_000_000_000_000 ? reset / 1000 : reset))
        }
        return resets.filter { $0 > now }.max()
    }
}
