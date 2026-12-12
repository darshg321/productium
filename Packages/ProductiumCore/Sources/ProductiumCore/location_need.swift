import Foundation

/// Whether continuous location updates (GPS) are worth their battery now. Visits, significant changes and the
/// Home / School geofences are always on (cheap); they wake the app when you leave, and the need is decided again.
public struct LocationNeed: Hashable, Sendable {
    public enum Mode: String, Sendable { case continuous, significant }

    public var mode: Mode
    /// Why, for the log ("left home", "asleep").
    public var reason: String
    /// The window this need belongs to: continuous updates run at most `capMinutes` per key.
    public var key: String
    /// When this decision lapses (a window ends); decided again then, or at the next replan.
    public var until: Date?

    public var continuous: Bool { mode == .continuous }

    public static let capMinutes = 45
    /// Leaving a place keeps GPS on this long, so the trip and where it ends are known.
    public static let afterLeaving: TimeInterval = 20 * 60
    /// A planned trip or leave-by starts GPS this early.
    public static let leadIn: TimeInterval = 15 * 60
    /// School's end: from this long before it to `afterDismissal` after it.
    public static let beforeDismissal: TimeInterval = 10 * 60
    public static let afterDismissal: TimeInterval = 30 * 60

    /// Location is off in Settings: nothing continuous.
    public static let locationOff = off("location off")

    static func on(_ reason: String, _ key: String, until: Date?) -> LocationNeed {
        LocationNeed(mode: .continuous, reason: reason, key: key, until: until)
    }

    static func off(_ reason: String, until: Date? = nil) -> LocationNeed {
        LocationNeed(mode: .significant, reason: reason, key: reason, until: until)
    }

    /// In order: travelling or just left somewhere (even at night), then asleep, then a trip, leave-by or dismissal
    /// window (not once at school), then a running entry away from any known place. Everything else pauses.
    public static func decide(_ state: AppState, now: Date, calendar cal: Calendar) -> LocationNeed {
        let tree = state.categories
        let here = Here(state, now: now)
        let running = TimeLog.running(state.entries)
        if let r = running, tree.isUnder(r.category, CategoryTree.travel) {
            return on("travelling", "run.\(r.id)", until: nil)
        }
        if here.open == nil, let left = here.left {
            return on("left a place", "left.\(Int(left.timeIntervalSince1970))", until: left.addingTimeInterval(afterLeaving))
        }
        if TrackPrompts.isQuiet(now, plan: state.plan, calendar: cal, studyBlocks: false) {
            return off("asleep")
        }
        let day = Days.dayInterval(now, cal)
        let occ = Days.expand(state.entries, in: DateInterval(start: day.start, end: max(day.end, now.addingTimeInterval(leadIn))),
                              now: now, book: state.dayRules, calendar: cal)
        if !here.atSchool, let trip = occ.filter({ tree.isUnder($0.category, CategoryTree.travel) && !$0.running
            && $0.start.addingTimeInterval(-leadIn) <= now && now < $0.end }).min(by: { $0.start < $1.start }) {
            return on("trip", "trip.\(Int(trip.start.timeIntervalSince1970))", until: trip.end)
        }
        if !here.atSchool, let leave = state.plan.wakePlans.compactMap(\.leaveBy).first(where: {
            $0.addingTimeInterval(-leadIn) <= now && now < $0.addingTimeInterval(leadIn)
        }) {
            return on("leaving", "leave.\(Int(leave.timeIntervalSince1970))", until: leave.addingTimeInterval(leadIn))
        }
        let school = occ.filter { tree.isUnder($0.category, CategoryTree.school) && $0.source != .plan && cal.isDate($0.start, inSameDayAs: now) }
        if !here.atHome, let end = school.map(\.end).max(),
           end.addingTimeInterval(-beforeDismissal) <= now, now < end.addingTimeInterval(afterDismissal) {
            return on("dismissal", "dismissal.\(Int(end.timeIntervalSince1970))", until: end.addingTimeInterval(afterDismissal))
        }
        if here.atSchool { return off("at school") }
        if here.atHome { return off("at home") }
        if let r = running {
            if here.known { return off("at a known place") }
            return on("finding where", "run.\(r.id)", until: nil)
        }
        return off("nothing planned")
    }

    /// Where the last visit puts you.
    struct Here {
        var open: PlaceVisit?
        /// When you last left somewhere (the newest visit's departure), within `afterLeaving`.
        var left: Date?
        var atHome = false, atSchool = false, known = false

        init(_ state: AppState, now: Date) {
            let last = state.trace.visits.filter { $0.arrival <= now }.max { $0.arrival < $1.arrival }
            if let d = last?.departure, d <= now, now.timeIntervalSince(d) < LocationNeed.afterLeaving { left = d }
            guard let v = last, v.departure == nil else { return }
            open = v
            func inside(_ p: SavedPlace) -> Bool {
                PlaceTime.distance(p.latitude, p.longitude, v.latitude, v.longitude) <= max(PlaceBook.clusterMeters, p.radius)
            }
            let here = state.placeBook.place(for: v)
            atHome = state.places.contains { $0.id == "home" && inside($0) }
                || (here != nil && state.placeBook.home(state.savedHome)?.id == here?.id)
            atSchool = state.places.contains { $0.id == "school" && inside($0) }
            known = atHome || atSchool || here != nil || state.places.contains(where: inside)
        }
    }
}

/// Continuous updates run at most `LocationNeed.capMinutes` for one window (counted from its first start, so a window
/// that pauses and resumes doesn't start over), and never past the window's `until`.
public struct LocationSession: Hashable, Sendable {
    /// The window continuous updates are running for, if any.
    public private(set) var key: String?
    var started: [String: Date] = [:]

    public init() {}

    /// Whether continuous updates should run for `need` now.
    public mutating func allows(_ need: LocationNeed, now: Date) -> Bool {
        key = nil
        guard need.continuous, need.until.map({ now < $0 }) ?? true else { return false }
        let first = started[need.key] ?? now
        started[need.key] = first
        if started.count > 20, let oldest = started.min(by: { $0.value < $1.value }) { started[oldest.key] = nil }
        guard now.timeIntervalSince(first) < Double(LocationNeed.capMinutes) * 60 else { return false }
        key = need.key
        return true
    }
}
