import Foundation

/// Today's Tomorrow card, from tonight's wind-down on: when to be up and out, the first class, what's due (tests first)
/// and how much work is planned. Facts only; nothing to do tonight.
public struct TomorrowBrief: Hashable, Sendable {
    public struct Due: Hashable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        /// "9:00", or nil for end of day.
        public var time: String?
        /// A test or quiz: shown first and highlighted.
        public var isTest: Bool

        /// "test at 9:00" / "due at 9:00" / "due by the end of the day".
        public var when: String { "\(isTest ? "test" : "due") " + (time.map { "at \($0)" } ?? "by the end of the day") }
    }

    public var day: Date
    /// "Up 6:55 · leave by 7:50" (leave-by only when there's somewhere to be).
    public var morning: String
    /// "School 8:30".
    public var first: String?
    public var due: [Due]
    public var workMinutes: Int

    /// "Up 6:55 · leave by 7:50 · School 8:30".
    public var morningLine: String { ([morning] + [first].compactMap { $0 }).filter { !$0.isEmpty }.joined(separator: " · ") }

    /// "1 hr 30 min of work planned" / "No work planned".
    public var workLine: String {
        workMinutes > 0 ? "\(minutesLabel(workMinutes, .long)) of work planned" : "No work planned"
    }

    /// nil before tonight's wind-down (the plan's block, or bedtime minus `windDownMinutes`), and after midnight.
    public static func make(plan: Plan, items: [WorkItem], windDownMinutes: Int, now: Date, calendar cal: Calendar) -> TomorrowBrief? {
        let today = Days.dayInterval(now, cal)
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: today.start) else { return nil }
        let evening = today.start.addingTimeInterval(12 * 3600)
        let tonight = { (b: PlannedBlock) in b.end > now && b.start >= evening }
        let windStart = plan.blocks.first { $0.kind == .windDown && tonight($0) && $0.start < today.end }?.start
            ?? plan.blocks.first { $0.kind == .sleep && tonight($0) && $0.start < today.end.addingTimeInterval(6 * 3600) }
                .map { $0.start.addingTimeInterval(-Double(windDownMinutes) * 60) }
        guard let windStart, windStart >= evening, now >= windStart, now < today.end else { return nil }
        let blocks = plan.blocks(on: tomorrow, calendar: cal).sorted { $0.start < $1.start }
        let wake = plan.wakePlans.first { cal.isDate($0.day, inSameDayAs: tomorrow) }
        var morning = wake.map { "Up \(TimeText.clock($0.wake, cal))" } ?? ""
        if let leave = wake?.leaveBy { morning += (morning.isEmpty ? "Leave by " : " · leave by ") + TimeText.clock(leave, cal) }
        let first = blocks.first { $0.kind == .commitment || $0.kind == .event }.map { "\($0.title) \(TimeText.clock($0.start, cal))" }
        let due = items.filter { $0.isOpen && $0.parentId == nil && cal.isDate($0.due, inSameDayAs: tomorrow) }
            .sorted { ($0.kind.isMemoryBased ? 0 : 1, $0.due) < ($1.kind.isMemoryBased ? 0 : 1, $1.due) }
            .map { item in
                let endOfDay = item.deadline?.precision == .day || item.due >= Days.endOfDay(tomorrow, cal)
                return Due(id: item.id, title: item.title, time: endOfDay ? nil : TimeText.clock(item.due, cal), isTest: item.kind.isMemoryBased)
            }
        let work = blocks.filter(\.isStudy).reduce(0) { $0 + $1.minutes }
        return TomorrowBrief(day: tomorrow, morning: morning, first: first, due: due, workMinutes: work)
    }
}
