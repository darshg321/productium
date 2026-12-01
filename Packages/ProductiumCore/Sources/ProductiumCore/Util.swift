import Foundation

extension String {
    /// Lowercased letters and digits only: "Estimate Minutes", "estimate_minutes" and "estimateMinutes" match.
    public var plainKey: String { lowercased().filter { $0.isLetter || $0.isNumber } }
}

extension DateFormatter {
    /// Shared per format and calendar: making a formatter is slow and this runs in loops. Don't change the result.
    public static func local(_ format: String, _ cal: Calendar) -> DateFormatter {
        let key = "\(format)|\(cal.identifier)|\(cal.timeZone.identifier)|\(cal.firstWeekday)"
        localLock.lock()
        defer { localLock.unlock() }
        if let f = localCache[key] { return f }
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        if localCache.count > 200 { localCache.removeAll() }
        localCache[key] = f
        return f
    }

    nonisolated(unsafe) private static var localCache: [String: DateFormatter] = [:]
    private static let localLock = NSLock()
}

public func percentile(_ xs: [Double], _ p: Double) -> Double {
    let s = xs.sorted()
    guard !s.isEmpty else { return 0 }
    let r = p * Double(s.count - 1)
    let lo = Int(r.rounded(.down)), hi = Int(r.rounded(.up))
    return s[lo] + (s[hi] - s[lo]) * (r - Double(lo))
}

extension Array where Element == Int {
    /// The middle value (the lower-rounded mean of the two middle ones for an even count).
    public var median: Int? {
        guard !isEmpty else { return nil }
        let s = sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}
