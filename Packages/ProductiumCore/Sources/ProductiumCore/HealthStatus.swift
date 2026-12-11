import Foundation

/// What Health can actually tell the app. HealthKit never says whether *read* access was granted, so
/// "no sleep data" is not the same as "Health is off".
public enum HealthStatus: String, Codable, Sendable {
    case notAsked
    case noSleepSource
    case withSleep

    /// - requestNeeded: HealthKit's `getRequestStatusForAuthorization` said it still has to be asked.
    public static func resolve(wantsHealth: Bool, requestNeeded: Bool, days: [HealthDay]) -> HealthStatus {
        guard wantsHealth, !requestNeeded else { return .notAsked }
        let measured = days.contains { $0.sleepMinutes != nil && ($0.sleepSource == nil || $0.sleepSource == .health) }
        return measured ? .withSleep : .noSleepSource
    }

    public var title: String {
        switch self {
        case .notAsked: return "Not connected"
        case .noSleepSource: return "Connected, no sleep source"
        case .withSleep: return "Connected, with sleep"
        }
    }
}
