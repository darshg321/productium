import Foundation

public struct SchoolLeaveWindow: Codable, Hashable, Sendable {
    public var from: TimeOfDay
    public var to: TimeOfDay

    public init(from: TimeOfDay = TimeOfDay(7, 45), to: TimeOfDay = TimeOfDay(8, 30)) {
        self.from = from
        self.to = to
    }

    public func contains(_ at: Date, calendar cal: Calendar) -> Bool {
        let minute = cal.component(.hour, from: at) * 60 + cal.component(.minute, from: at)
        return minute >= from.minutesFromMidnight && minute <= to.minutesFromMidnight
    }
}

public enum SchoolCommute {
    /// v1.8: without Always Location, walks bound the trip both ways: one in the morning leave window, and one starting
    /// within an hour after school ends. Walks under 5 minutes are moving around, not a commute. With a usual range for
    /// that direction, the walk closest to it wins; otherwise the longest.
    public static func walks(_ motion: [MotionSpan], day: DateInterval, now: Date, schoolEnd: Date?, leaving: (Date) -> Bool,
                             usual: (toSchool: ClosedRange<Int>?, home: ClosedRange<Int>?) = (nil, nil))
        -> (toSchool: MotionSpan?, home: MotionSpan?) {
        let done = motion.filter { $0.kind == .walking && $0.confidence >= 1 && $0.start >= day.start && $0.end <= now && $0.minutes >= 5 }
        let out = pick(done.filter { leaving($0.start) }, usual: usual.toSchool)
        let home = schoolEnd.flatMap { end in
            pick(done.filter { $0.start >= end.addingTimeInterval(-10 * 60) && $0.start <= end.addingTimeInterval(3600) }, usual: usual.home)
        }
        return (out, home)
    }

    static func pick(_ walks: [MotionSpan], usual: ClosedRange<Int>?) -> MotionSpan? {
        guard let u = usual else { return walks.max { $0.minutes < $1.minutes } }
        let mid = Double(u.lowerBound + u.upperBound) / 2
        let fits = walks.filter { Double($0.minutes) >= Double(u.lowerBound) * 0.5 && Double($0.minutes) <= Double(u.upperBound) * 1.5 + 5 }
        return fits.min { abs(Double($0.minutes) - mid) < abs(Double($1.minutes) - mid) } ?? walks.max { $0.minutes < $1.minutes }
    }

    public static func record(from start: Date, to end: Date, towardSchool: Bool, entries: inout [Entry]) {
        let duration = end.timeIntervalSince(start)
        guard duration >= TimeLog.mistapSeconds, duration <= 90 * 60 else { return }
        let id = Entry.sensorId("school-commute|\(towardSchool)|\(Int(start.timeIntervalSince1970))")
        guard !entries.contains(where: { $0.id == id || ($0.source == .sensor && $0.title == "Commute"
            && $0.start < end && ($0.end ?? $0.start) > start) }) else { return }
        entries.append(Entry(id: id, title: "Commute", start: start, end: end, category: CategoryTree.travel,
                             note: towardSchool ? "To school" : "From school", source: .sensor, createdAt: end))
    }
}
