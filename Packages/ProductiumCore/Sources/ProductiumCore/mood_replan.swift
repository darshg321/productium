import Foundation

/// After a mood tap the plan is redone; this says what that changed today in one calm toast, or just acknowledges it.
public enum MoodReplan {
    /// How the planner's lighter-day lines start (`computeTodayModifiers` in planner_days.swift).
    static let lighterDay = ["Rough day", "Hard day"]

    public static func message(before: Plan, after: Plan, next: NextAction?, now: Date, calendar cal: Calendar) -> String {
        let was = workLeft(before, now: now, calendar: cal), left = workLeft(after, now: now, calendar: cal)
        let lighter = after.warnings.first { w in lighterDay.contains { w.message.hasPrefix($0) } }
            .map { firstSentence($0.message) }
        let moved = PlanChange.moved(from: before, to: after, now: now) > 0
        guard lighter != nil || moved || abs(left - was) >= 5 else { return "Noted. Today's plan stays as it is." }
        var parts = [lighter ?? (left < was ? "Today asks a little less." : "Today's plan shifted a little.")]
        if abs(left - was) >= 5 {
            parts.append(left > 0 ? "\(minutesLabel(left, .long)) of work left today, was \(minutesLabel(was, .long))."
                                  : "No more work planned today.")
        }
        if let next { parts.append("Next: \(next.title), \(minutesLabel(next.minutes, .long)).") }
        return parts.joined(separator: " ")
    }

    /// Study minutes still ahead today.
    static func workLeft(_ plan: Plan, now: Date, calendar cal: Calendar) -> Int {
        let end = Days.dayInterval(now, cal).end
        return plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < end }
            .reduce(0) { $0 + Int(min($1.end, end).timeIntervalSince(max($1.start, now)) / 60) }
    }

    static func firstSentence(_ s: String) -> String {
        guard let r = s.range(of: ". ") else { return s }
        return String(s[..<r.lowerBound]) + "."
    }
}
