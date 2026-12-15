import Foundation

/// After a mood tap the plan is redone; this says what that changed today in one calm toast, or just acknowledges it.
public enum MoodReplan {
    /// v2.1 §9: what a mood changed, cause first: "Low energy → today's goal 45 XP, lighter items first."
    /// `goal` is the daily goal before this mood (`DailyGoal.today`).
    public static func effect(_ mood: MoodEntry, goal: Int, before: Plan, after: Plan, now: Date, calendar cal: Calendar) -> String {
        let low = (mood.energy ?? 3) <= 2
        let cause = low ? "Low energy" : mood.mood <= 2 ? "Rough day" : (mood.energy ?? 0) >= 4 && mood.mood >= 4 ? "Good energy" : "Noted"
        func order(_ p: Plan) -> [UUID] { p.budget(on: now, calendar: cal)?.queue.map(\.itemId) ?? [] }
        let (was, asks) = (workLeft(before, now: now, calendar: cal), workLeft(after, now: now, calendar: cal))
        let newGoal = DailyGoal.adjusted(goal, for: mood)
        var parts: [String] = []
        if newGoal < goal { parts.append("today's goal \(newGoal) XP") }
        if asks <= was - 5 { parts.append(asks == 0 ? "no more work planned today" : "\(minutesLabel(asks, .long)) of work left today (was \(minutesLabel(was, .long)))") }
        if low, order(before) != order(after), !order(after).isEmpty { parts.append("lighter items first") }
        if parts.isEmpty { return cause == "Noted" ? "Noted. Today's plan stays as it is." : "\(cause) → today's plan stays as it is." }
        return "\(cause) → " + parts.joined(separator: ", ") + "."
    }

    /// Study minutes still ahead today.
    static func workLeft(_ plan: Plan, now: Date, calendar cal: Calendar) -> Int {
        let end = Days.dayInterval(now, cal).end
        return plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < end }
            .reduce(0) { $0 + Int(min($1.end, end).timeIntervalSince(max($1.start, now)) / 60) }
    }
}
