import Foundation

public struct BehaviourPolicy: Codable, Hashable, Sendable {
    public var capacityMultiplier: Double
    public var maxBlockMinutes: Int
    public var freeTimeMultiplier: Double
    public var followUpShiftMinutes: Int
    public var intentions: [IntentionNudge]

    public init(capacityMultiplier: Double = 1, maxBlockMinutes: Int = 55, freeTimeMultiplier: Double = 1,
                followUpShiftMinutes: Int = 0, intentions: [IntentionNudge] = []) {
        self.intentions = intentions
        self.capacityMultiplier = capacityMultiplier
        self.maxBlockMinutes = maxBlockMinutes
        self.freeTimeMultiplier = freeTimeMultiplier
        self.followUpShiftMinutes = followUpShiftMinutes
    }
}

public struct IntentionNudge: Codable, Hashable, Identifiable, Sendable {
    public enum Trigger: String, Codable, Sendable { case time, arriveHome }
    public var id: UUID
    public var trigger: Trigger
    public var weekdays: [Int]
    public var time: TimeOfDay?
    public var text: String
    public var itemId: UUID?
    /// Set when the student (through the box) made it; the insight pass counts and changes only its own.
    public var byStudent: Bool?

    public init(id: UUID = UUID(), trigger: Trigger, weekdays: [Int] = [], time: TimeOfDay? = nil, text: String, itemId: UUID? = nil,
                byStudent: Bool? = nil) {
        self.byStudent = byStudent
        self.id = id
        self.trigger = trigger
        self.weekdays = weekdays
        self.time = time
        self.text = text
        self.itemId = itemId
    }
}
