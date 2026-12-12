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

/// v2.0: the trip to and from school is one activity, "Commute", whoever recorded it (the geofence, a walk, an
/// estimate from when you left, the plan). Its note says which way.
public enum Commute {
    public static let title = "Commute"
    static let estimated = " · estimated"

    public enum Direction: String, CaseIterable, Sendable {
        case toSchool = "To school", home = "From school"
        public var routineId: String { self == .toSchool ? "to_school" : "from_school" }
    }

    public static func direction(_ e: Entry) -> Direction? {
        guard TimeLog.isTrip(e), let note = e.note else { return nil }
        return Direction.allCases.first { note.hasPrefix($0.rawValue) }
    }

    /// An end worked out from the usual length, not seen.
    public static func isEstimated(_ e: Entry) -> Bool { direction(e) != nil && (e.note?.hasSuffix(estimated) ?? false) }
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

    /// Whether leaving at `at` is the trip to school: inside the window you set, else within half an hour of the
    /// planned trip (the day's first planned Travel), else the default window.
    public static func isLeaveTime(_ at: Date, window: SchoolLeaveWindow?, entries: [Entry], calendar cal: Calendar) -> Bool {
        if let window { return window.contains(at, calendar: cal) }
        let planned = entries.filter { $0.source == .plan && TimeLog.isTrip($0) && cal.isDate($0.start, inSameDayAs: at) }
            .min { $0.start < $1.start }
        if let planned { return abs(at.timeIntervalSince(planned.start)) <= 30 * 60 }
        return SchoolLeaveWindow().contains(at, calendar: cal)
    }

    /// One Commute each way a day: a seen trip replaces an estimate; anything else already there stands.
    @discardableResult
    public static func record(from start: Date, to end: Date, towardSchool: Bool, estimated: Bool = false, entries: inout [Entry]) -> Bool {
        let duration = end.timeIntervalSince(start)
        guard duration >= TimeLog.mistapSeconds, duration <= 90 * 60 else { return false }
        let way: Commute.Direction = towardSchool ? .toSchool : .home
        func sameTrip(_ e: Entry) -> Bool {
            guard e.title == Commute.title, e.repeats == nil, e.source == .sensor || e.source == .you else { return false }
            if e.start < end && (e.end ?? e.start) > start { return true }
            return Commute.direction(e) == way && abs(e.start.timeIntervalSince(start)) < 6 * 3600
        }
        if !estimated { entries.removeAll { $0.source == .sensor && sameTrip($0) && Commute.isEstimated($0) && $0.marks.isEmpty } }
        let id = Entry.sensorId("school-commute|\(towardSchool)|\(Int(start.timeIntervalSince1970))")
        guard !entries.contains(where: { $0.id == id || sameTrip($0) }) else { return false }
        entries.append(Entry(id: id, title: Commute.title, start: start, end: end, category: CategoryTree.travel,
                             note: way.rawValue + (estimated ? Commute.estimated : ""), source: .sensor, createdAt: end))
        return true
    }

    /// The last fallback: you left (a geofence exit, the last class ending) and nothing saw you arrive. Once the
    /// usual trip is well over, it is logged from the real departure for its usual length, marked as estimated.
    @discardableResult
    public static func estimate(departure: Date, towardSchool: Bool, usualMinutes: Int, now: Date, entries: inout [Entry]) -> Bool {
        let end = departure.addingTimeInterval(Double(usualMinutes) * 60)
        guard usualMinutes >= 3, now >= end.addingTimeInterval(Double(max(15, usualMinutes)) * 60) else { return false }
        return record(from: departure, to: end, towardSchool: towardSchool, estimated: true, entries: &entries)
    }
}
