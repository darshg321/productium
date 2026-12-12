import Foundation

extension SchoolCommute {
    /// When you left `origin` for this arrival: the later of its geofence exit and the last visit there that ended
    /// before you arrived (`distantPast` when neither is known).
    public static func departure(from origin: SavedPlace?, visits: [PlaceVisit], geofenceExit: Date?, arrival: Date) -> Date {
        let visit = origin.flatMap { p in
            visits.compactMap { v -> Date? in
                guard let end = v.departure, end < arrival,
                      PlaceTime.distance(p.latitude, p.longitude, v.latitude, v.longitude) <= p.radius else { return nil }
                return end
            }.max()
        }
        let observed = geofenceExit.flatMap { $0 < arrival ? $0 : nil }
        return max(observed ?? .distantPast, visit ?? .distantPast)
    }
}
