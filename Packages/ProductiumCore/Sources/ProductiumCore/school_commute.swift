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
