import Foundation

/// A long-term goal or its milestone (`parentId`); a `Goal` is a measurable target that can count toward one.
public struct LifeGoal: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var parentId: UUID?
    public var target: Date?
    public var completedAt: Date?

    public init(title: String, parentId: UUID? = nil) {
        self.title = title
        self.parentId = parentId
    }

    /// Each goal's top-level goal (a milestone's parent, a goal itself).
    public static func roots(_ goals: [LifeGoal]) -> [UUID: UUID] {
        let ids = Set(goals.map(\.id))
        return goals.reduce(into: [:]) { m, g in m[g.id] = g.parentId.flatMap { ids.contains($0) ? $0 : nil } ?? g.id }
    }
}
