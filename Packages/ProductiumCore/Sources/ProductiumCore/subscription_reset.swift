import Foundation

public enum SubscriptionReset {
    public static func fromMessage(_ message: String, now: Date, timeZone: TimeZone) -> Date? {
        let pattern = #"(?i)hit your [^\n]{1,60}?limit\s*[·.]?\s*resets\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)(?:\s*\(([^)]+)\))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)) else { return nil }
        func part(_ i: Int) -> String? { Range(match.range(at: i), in: message).map { String(message[$0]) } }
        guard let hour = part(1).flatMap(Int.init), (1...12).contains(hour),
              let meridian = part(3)?.lowercased() else { return nil }
        let minute = part(2).flatMap(Int.init) ?? 0
        guard (0...59).contains(minute) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = part(4).flatMap(TimeZone.init(identifier:)) ?? timeZone
        let h = hour % 12 + (meridian == "pm" ? 12 : 0)
        return calendar.nextDate(after: now, matching: DateComponents(hour: h, minute: minute, second: 0), matchingPolicy: .nextTime)
    }
}
