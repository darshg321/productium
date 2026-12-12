import Foundation

/// What's planned, narrowed to what's sent: the prompt settings, a paused session, the Live Activity, work, the daily cap.
public enum NudgeFilter {
    public struct Result: Equatable, Sendable {
        public var kept: [PlannedNudge]
        public var dropped: [PlannedNudge]
        /// Kept nudges set to ring as alarms.
        public var alarms: [PlannedAlarm]
    }

    public static func apply(_ planned: [PlannedNudge], prompts: PromptSettings, paused: PausedSession?, plan: Plan,
                             running: Entry?, tree: CategoryTree, alarmsAllowed: Bool, liveActivity: Bool, liveUntil: Date?,
                             delivered: (today: Date, count: Int)? = nil, calendar: Calendar) -> Result {
        var planned = prompts.filter(planned)
        // While a session is paused, nothing about it (or untracked time) is sent.
        if let p = paused {
            let blocks = Set(plan.blocks.filter { $0.itemId != nil && $0.itemId == p.taskId }.map(\.id))
            planned.removeAll { $0.kind == .untracked || ($0.blockId.map(blocks.contains) ?? false) }
        }
        // Leaving shows on the Live Activity's card; as notifications only without it.
        if let until = liveUntil {
            planned.removeAll { ($0.kind == .leaveSoon || $0.kind == .leaveNow) && $0.at < until }
        }
        // Alarms ring on their own and aren't counted against the cap.
        let ringing = Set(prompts.alarms(from: planned, alarmsAllowed: alarmsAllowed)
            .compactMap { $0.key.split(separator: ".", maxSplits: 1).last.map(String.init) })
        planned = NudgePlanner.quietWhileWorking(planned, running: running, tree: tree)
        let (kept, dropped) = NudgePlanner.capped(planned.filter { !ringing.contains($0.id) }, cap: NudgePlanner.dailyCap,
                                                  delivered: delivered, liveActivity: liveActivity, liveUntil: liveUntil,
                                                  calendar: calendar)
        let sent = kept + planned.filter { ringing.contains($0.id) }
        return Result(kept: sent, dropped: dropped, alarms: prompts.alarms(from: sent, alarmsAllowed: alarmsAllowed))
    }
}
