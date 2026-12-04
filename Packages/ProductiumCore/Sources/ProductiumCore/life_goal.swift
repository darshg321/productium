import Foundation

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
}
