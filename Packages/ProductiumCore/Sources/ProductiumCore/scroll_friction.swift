import Foundation

/// The scrolling pause and its "still scrolling?" check-ins, as decisions (the App keeps the state in defaults).
public enum ScrollFriction {
    public static let graceMinutes = 10

    /// After Keep Scrolling, opening a scrolling app isn't paused until `graceUntil` (seconds since 1970).
    public static func inGrace(until graceUntil: TimeInterval, now: Date) -> Bool {
        now.timeIntervalSince1970 < graceUntil
    }

    public struct CheckIn: Equatable, Sendable {
        /// Minutes from now, and since the session started.
        public var wait: Int
        public var total: Int
        public var last: Bool
        public var nextIndex: Int
    }

    /// The check-in after `index` were sent (`steps`: minutes since opening), or nil once all are sent.
    public static func nextCheckIn(index i: Int, steps: [Int]) -> CheckIn? {
        guard i >= 0, i < steps.count else { return nil }
        let wait = i == 0 ? steps[0] : steps[i] - steps[i - 1]
        return CheckIn(wait: wait, total: steps[i], last: i == steps.count - 1, nextIndex: i + 1)
    }

    /// Check-ins start when a measured scrolling session opens unpaused and none was already open.
    public static func startsCheckIns(paused: Bool, measuresClosing: Bool, wasScrolling: Bool) -> Bool {
        !paused && measuresClosing && !wasScrolling
    }

    /// An answer keeps them going only while the session is open and you said you're still scrolling.
    public static func continuesCheckIns(open: Bool, stillScrolling: Bool) -> Bool { open && stillScrolling }
}
