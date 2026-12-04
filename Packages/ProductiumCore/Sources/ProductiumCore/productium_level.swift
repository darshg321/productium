public struct ProductiumLevel: Equatable, Sendable {
    public let level: Int
    public let earned: Int
    public let required: Int

    public init(xp: Int) {
        var remaining = max(0, xp)
        var level = 1
        var threshold = 100
        while remaining >= threshold {
            remaining -= threshold
            level += 1
            threshold += 20
        }
        self.level = level
        earned = remaining
        required = threshold
    }
}
