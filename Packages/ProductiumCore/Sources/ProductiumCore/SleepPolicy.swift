import Foundation

public enum SleepPolicy {
    public static let maxBorrowPerNight = 60
    public static let maxNightsPerWeek = 2
    public static let maxAheadOfDeadline: TimeInterval = 72 * 3600
    public static let shortNightThreshold = 90
    /// The planner never plans a night shorter than this, whatever is chosen (`Preferences.sleepFloorMinutes` only warns).
    public static let hardFloorMinutes = 330

    public struct NightContext: Sendable {
        public var dayIndex: Int
        public var workEnd: Date
        public var alreadyBorrowed: Int
        public var memoryDueNextDay: Bool
        public var borrowedNightIndices: Set<Int>
        public var lastNightDebtMinutes: Int

        public init(dayIndex: Int, workEnd: Date, alreadyBorrowed: Int, memoryDueNextDay: Bool,
                    borrowedNightIndices: Set<Int>, lastNightDebtMinutes: Int) {
            self.dayIndex = dayIndex
            self.workEnd = workEnd
            self.alreadyBorrowed = alreadyBorrowed
            self.memoryDueNextDay = memoryDueNextDay
            self.borrowedNightIndices = borrowedNightIndices
            self.lastNightDebtMinutes = lastNightDebtMinutes
        }
    }

    /// v1.8: only what you chose for this task in a doesn't-fit decision; never automatic.
    public static func allowance(item: WorkItem, now: Date, night: NightContext, prefs: Preferences) -> Int {
        guard let chosen = item.sleepCutMinutes, chosen > 0 else { return 0 }
        guard item.due.timeIntervalSince(now) <= maxAheadOfDeadline else { return 0 }
        guard night.workEnd < item.due else { return 0 }
        guard !night.memoryDueNextDay else { return 0 }
        if night.dayIndex == 0 && night.lastNightDebtMinutes >= shortNightThreshold { return 0 }

        let others = night.borrowedNightIndices.subtracting([night.dayIndex])
        if others.contains(night.dayIndex - 1) || others.contains(night.dayIndex + 1) { return 0 }
        if night.alreadyBorrowed == 0 && others.count >= maxNightsPerWeek { return 0 }

        let headroom = max(0, prefs.sleepNeedMinutes - hardFloorMinutes)
        return max(0, min(chosen, maxBorrowPerNight, headroom) - night.alreadyBorrowed)
    }

    public static func recoveryAdvice(minutes: Int) -> String {
        "Borrowed \(minutes) min of sleep. Repay it: lights out on time tomorrow, and if you're wiped after school a ≤20-min nap helps without grogginess."
    }
}
