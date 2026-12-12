import Foundation

/// v1.1's celebrations became §5.6's milestones in 2.0. The level stays because a stored change may name it
/// (`InsightChange.celebrations`).
public enum CelebrationLevel: String, Codable, CaseIterable, Sendable {
    case full, subtle, off

    public var title: String {
        switch self {
        case .full: return "Full"
        case .subtle: return "Subtle"
        case .off: return "Off"
        }
    }
}
