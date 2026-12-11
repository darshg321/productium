import Foundation

extension CalendarDeadlines {
    /// What a calendar event's title says is due ("Bio quiz", "Essay due"); nil for an ordinary event.
    public static func kind(title: String) -> TaskKind? {
        let t = title.lowercased()
        if t.contains("final") || t.contains("exam") || t.contains("midterm") || t.contains(" test") || t.hasPrefix("test") { return .test }
        if t.contains("quiz") { return .quiz }
        if t.contains("essay") && (t.contains("due") || t.contains("deadline")) { return .essay }
        if t.contains("application") && (t.contains("due") || t.contains("deadline")) { return .application }
        if t.contains("project") && t.contains("due") { return .project }
        if t.contains(" due") || t.hasSuffix("due") || t.contains("deadline") { return .assignment }
        return nil
    }
}
