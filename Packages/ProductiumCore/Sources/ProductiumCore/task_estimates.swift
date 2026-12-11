import Foundation

public struct EstimateBounds: Codable, Hashable, Sendable {
    public let lower: Int
    public let upper: Int

    public init?(lower: Int, likely: Int, upper: Int) {
        guard lower >= 5, lower <= likely, likely <= upper, upper <= 100_000 else { return nil }
        self.lower = lower
        self.upper = upper
    }

    func translated(from old: Int, to new: Int) -> EstimateBounds? {
        EstimateBounds(lower: max(5, min(old, lower) - old + new), likely: new,
                       upper: min(100_000, max(old, upper) - old + new))
    }
}

public extension WorkItem {
    mutating func reviseEstimate(_ total: Int, bounds: EstimateBounds? = nil) {
        let minutes = max(5, min(100_000, total))
        if minutes != estimateMinutes {
            if originalEstimate == nil { originalEstimate = estimateMinutes }
            estimateMinutes = minutes
            progress?.minutes = nil
        }
        estimateBounds = bounds.flatMap { EstimateBounds(lower: $0.lower, likely: minutes, upper: $0.upper) }
    }
}
