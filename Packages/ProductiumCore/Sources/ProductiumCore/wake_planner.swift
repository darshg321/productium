import Foundation

public struct WakePlan: Codable, Hashable, Sendable {
    public var day: Date
    public var wake: Date
    public var leaveBy: Date?
    public var firstCommitment: Date?
    public var reason: String
}

public enum WakePlanner {
    public static func plan(for day: Date, events: [FixedEvent], routines: [Routine],
                            prefs: Preferences, calendar cal: Calendar,
                            isSchoolDay: Bool? = nil) -> WakePlan {
        let isSchool = isSchoolDay ?? prefs.schoolDays.contains(cal.component(.weekday, from: day))
        let fallback = at(day, isSchool ? prefs.schoolDayWake : prefs.freeDayWake, cal)
        guard prefs.autoWake else {
            return WakePlan(day: day, wake: fallback, leaveBy: nil, firstCommitment: nil, reason: "Your set wake time")
        }
        let noon = at(day, TimeOfDay(12), cal)
        let firsts: [(Date, CommitmentKind)] = events.filter { cal.isDate($0.start, inSameDayAs: day) }.map { ($0.start, $0.kind) }
        guard let first = firsts.filter({ $0.0 < noon }).min(by: { $0.0 < $1.0 }) else {
            return WakePlan(day: day, wake: fallback, leaveBy: nil, firstCommitment: nil,
                            reason: isSchool ? "Your school-day wake time" : "Free day: close to your usual time")
        }
        let ready = routines.first { $0.id == "get_ready" && $0.enabled }?.minutes ?? 40
        let commute = routines.first { $0.anchor == .beforeFirstCommitment && $0.enabled && ($0.anchorKind == nil || $0.anchorKind == first.1) }
        let travel = commute?.safeMinutes ?? 15
        let leave = first.0.addingTimeInterval(-Double(travel + 5) * 60)
        var wake = leave.addingTimeInterval(-Double(ready) * 60)
        let earliest = at(day, TimeOfDay(5, 0), cal)
        wake = max(earliest, min(wake, at(day, prefs.freeDayWake, cal)))
        let t = wake.timeIntervalSinceReferenceDate
        wake = Date(timeIntervalSinceReferenceDate: floor(t / 300) * 300)
        let learned = (commute?.isLearned ?? false) ? "your usual \(travel)-min trip" : "an estimated \(travel)-min trip"
        return WakePlan(day: day, wake: wake, leaveBy: leave, firstCommitment: first.0,
                        reason: "Starts \(TimeOfDay(cal.component(.hour, from: first.0), cal.component(.minute, from: first.0)).label), \(learned), \(ready) min to get ready")
    }

    static func at(_ day: Date, _ t: TimeOfDay, _ cal: Calendar) -> Date {
        cal.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: day) ?? day
    }
}
