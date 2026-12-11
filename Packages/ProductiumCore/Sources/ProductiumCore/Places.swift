import Foundation

public struct PlaceVisit: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var arrival: Date
    public var departure: Date?

    public init(latitude: Double, longitude: Double, arrival: Date, departure: Date? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.arrival = arrival
        self.departure = departure
    }
}

public enum PlaceSuggester {

    public static func meters(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r = 6_371_000.0
        let p1 = aLat * .pi / 180, p2 = bLat * .pi / 180
        let dp = (bLat - aLat) * .pi / 180, dl = (bLon - aLon) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }

}

public enum PlaceTime {
    /// Minutes per day spent at saved or visited places away from home (school, practice, friends'). A visit still
    /// open counts up to `now`.
    public static func awayMinutes(visits: [PlaceVisit], home: SavedPlace?, now: Date, calendar cal: Calendar) -> [Date: Int] {
        var out: [Date: Double] = [:]
        for v in LocationTrace.bounded(visits, now: now) {
            if let h = home, distance(v.latitude, v.longitude, h.latitude, h.longitude) < max(100, h.radius) { continue }
            let end = min(v.departure ?? now, now)
            var day = cal.startOfDay(for: v.arrival)
            while day < end {
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                let s = max(v.arrival, day), e = min(end, next)
                if e > s { out[day, default: 0] += e.timeIntervalSince(s) / 60 }
                day = next
            }
        }
        return out.mapValues { Int($0.rounded()) }
    }

    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0, p = Double.pi / 180
        let a = sin((lat2 - lat1) * p / 2) * sin((lat2 - lat1) * p / 2)
            + cos(lat1 * p) * cos(lat2 * p) * sin((lon2 - lon1) * p / 2) * sin((lon2 - lon1) * p / 2)
        return 2 * r * asin(min(1, a.squareRoot()))
    }
}

// MARK: - v1.2 Part E: places that name themselves

/// A coarse point while moving (≤1 per 5 minutes), between visits.
public struct TracePoint: Codable, Hashable, Sendable {
    public var at: Date
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    /// A real fix: iOS reports a negative accuracy for an invalid one, and over 200 m says little about where you were.
    public var isUsable: Bool { accuracy >= 0 && accuracy <= 200 }

    public init(at: Date, latitude: Double, longitude: Double, accuracy: Double) {
        self.at = at
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }
}

/// E2: the location history, on the phone and in the backup, kept 180 days.
public struct LocationTrace: Codable, Hashable, Sendable {
    public var visits: [PlaceVisit] = []
    public var points: [TracePoint] = []
    public init() {}

    public static let keepDays = 180.0

    public static func bounded(_ visits: [PlaceVisit], points: [TracePoint] = [], book: PlaceBook = PlaceBook(),
                               now: Date) -> [PlaceVisit] {
        let sorted = visits.sorted { $0.arrival < $1.arrival }
        let fixes = points.filter(\.isUsable).sorted { $0.at < $1.at }
        return sorted.enumerated().map { i, visit in
            guard visit.departure == nil else { return visit }
            var v = visit
            let next = i + 1 < sorted.count ? sorted[i + 1].arrival : nil
            let radius = book.place(for: v)?.radius ?? PlaceBook.clusterMeters
            let outside = fixes.first { p in
                p.at > v.arrival && p.at < min(next ?? now, now)
                    && PlaceSuggester.meters(v.latitude, v.longitude, p.latitude, p.longitude) > radius + p.accuracy
            }
            v.departure = outside?.at ?? next
            return v
        }
    }

    /// A visit arrives twice from iOS (arrival, then with its departure): the second replaces the first.
    public mutating func add(_ v: PlaceVisit) {
        if let i = visits.lastIndex(where: { abs($0.arrival.timeIntervalSince(v.arrival)) < 60 }) { visits[i] = v } else { visits.append(v) }
        visits.sort { $0.arrival < $1.arrival }
    }

    @discardableResult
    public mutating func add(_ p: TracePoint) -> Bool {
        if let last = points.last, p.at.timeIntervalSince(last.at) < 5 * 60 { return false }
        points.append(p)
        return true
    }

    /// v1.6 F4: without Always there are no visits, only the fixes taken when the app comes to the front. Fixes
    /// within 150 m spanning 20 min or more are a stay, returned as a visit (arrival = the first, departure = the last).
    public func stays(since: Date, radius: Double = 150, minutes: Double = 20) -> [PlaceVisit] {
        var out: [PlaceVisit] = []
        var run: [TracePoint] = []
        func flush() {
            guard let a = run.first, let b = run.last, b.at.timeIntervalSince(a.at) >= minutes * 60 else { return }
            out.append(PlaceVisit(latitude: run.map(\.latitude).reduce(0, +) / Double(run.count),
                                  longitude: run.map(\.longitude).reduce(0, +) / Double(run.count), arrival: a.at, departure: b.at))
        }
        for p in points where p.at >= since && p.isUsable {
            if let a = run.first, PlaceSuggester.meters(a.latitude, a.longitude, p.latitude, p.longitude) > radius
                || p.at.timeIntervalSince(run.last?.at ?? p.at) > 3 * 3600 {
                flush()
                run = []
            }
            run.append(p)
        }
        flush()
        return out
    }

    public mutating func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-Self.keepDays * 86400)
        visits.removeAll { ($0.departure ?? now) < cutoff }
        points.removeAll { $0.at < cutoff }
    }
}

public struct Place: Codable, Hashable, Identifiable, Sendable {
    public enum Naming: String, Codable, Sendable { case you, entries, map }
    public var id: UUID
    public var name: String?
    public var latitude: Double
    public var longitude: Double
    public var radius: Double
    public var named: Naming?
    /// Apple's point of interest nearby, if one was found ("Starbucks", "Lord Byng Secondary").
    public var poi: String?
    /// v1.5: the street address ("12 Oak St, Toronto"), shown under the name.
    public var address: String?
    public var createdAt: Date
    /// Visits that made it (its centre is their running mean).
    public var visits: Int = 1

    public init(id: UUID = UUID(), name: String? = nil, latitude: Double, longitude: Double, radius: Double = 150,
                named: Naming? = nil, poi: String? = nil, createdAt: Date) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
        self.named = named
        self.poi = poi
        self.createdAt = createdAt
    }

    public var ref: String { "p" + Ref.short(id.uuidString) }
    /// Named by you: never asked about again.
    public var confirmed: Bool { named == .you }
    public var title: String { name ?? poi ?? "Unnamed place" }
}

/// E2: visits cluster into places (150 m). Names come from you (the box: "this is the library"), from what you
/// logged there, or from Apple's map data. A place keeps its visits when renamed: membership is geometric.
public struct PlaceBook: Codable, Hashable, Sendable {
    public var places: [Place] = []
    public init() {}

    public static let clusterMeters = 150.0
    /// Visits shorter than this are passing through, not a place.
    public static let minStay: TimeInterval = 10 * 60

    public func place(at lat: Double, _ lon: Double) -> Place? {
        places.filter { PlaceSuggester.meters($0.latitude, $0.longitude, lat, lon) <= max(Self.clusterMeters, $0.radius) }
            .min { PlaceSuggester.meters($0.latitude, $0.longitude, lat, lon) < PlaceSuggester.meters($1.latitude, $1.longitude, lat, lon) }
    }

    public func place(for v: PlaceVisit) -> Place? { place(at: v.latitude, v.longitude) }

    /// Makes places for visits that aren't near one yet (stays of ≥10 minutes), and moves each place's centre to the
    /// mean of its visits, so a place follows where you actually are. Call with new visits only. Returns the new places.
    @discardableResult
    public mutating func cluster(_ visits: [PlaceVisit], now: Date) -> [Place] {
        var made: [Place] = []
        for v in visits where (v.departure ?? now).timeIntervalSince(v.arrival) >= Self.minStay {
            if let p = place(for: v), let i = places.firstIndex(where: { $0.id == p.id }) {
                let n = Double(places[i].visits)
                places[i].latitude = (places[i].latitude * n + v.latitude) / (n + 1)
                places[i].longitude = (places[i].longitude * n + v.longitude) / (n + 1)
                places[i].visits += 1
            } else {
                let p = Place(latitude: v.latitude, longitude: v.longitude, createdAt: now)
                places.append(p)
                made.append(p)
            }
        }
        return made
    }

    /// You named it: always wins (the box, Settings, a place offer).
    public mutating func name(_ id: UUID, _ name: String) {
        guard let i = places.firstIndex(where: { $0.id == id }) else { return }
        places[i].name = name.trimmingCharacters(in: .whitespaces)
        places[i].named = .you
    }

    public mutating func setPOI(_ id: UUID, _ poi: String) {
        guard let i = places.firstIndex(where: { $0.id == id }) else { return }
        places[i].poi = poi
        if places[i].named == nil { places[i].name = poi; places[i].named = .map }
    }

    /// Merges `b` into `a` (the same place found twice): entries on `b` move to `a`.
    public mutating func merge(_ a: UUID, _ b: UUID, entries: inout [Entry]) {
        guard a != b, places.contains(where: { $0.id == a }), let j = places.firstIndex(where: { $0.id == b }) else { return }
        let gone = places.remove(at: j)
        if let i = places.firstIndex(where: { $0.id == a }) {
            places[i].radius = max(places[i].radius, PlaceSuggester.meters(places[i].latitude, places[i].longitude, gone.latitude, gone.longitude))
            if places[i].name == nil { places[i].name = gone.name; places[i].named = gone.named }
        }
        for k in entries.indices where entries[k].placeId == b { entries[k].placeId = a }
    }

    /// Places with the same name within this distance are one place.
    public static let sameNameMeters = 1500.0

    /// Places with the same name and close together become one: the one you named (else the most visited) keeps its id.
    /// Returns the ids merged away.
    @discardableResult
    public mutating func mergeSameNames(entries: inout [Entry]) -> [UUID] {
        var gone: [UUID] = []
        let ranked = places.sorted { ($0.confirmed ? 1 : 0, $0.visits, $1.createdAt) > ($1.confirmed ? 1 : 0, $1.visits, $0.createdAt) }
        for keep in ranked where !gone.contains(keep.id) {
            guard let key = keep.name?.plainKey, !key.isEmpty else { continue }
            for other in ranked where other.id != keep.id && !gone.contains(other.id) && other.name?.plainKey == key
                && PlaceSuggester.meters(keep.latitude, keep.longitude, other.latitude, other.longitude) <= Self.sameNameMeters {
                let visits = other.visits
                merge(keep.id, other.id, entries: &entries)
                if let i = places.firstIndex(where: { $0.id == keep.id }) { places[i].visits += visits }
                gone.append(other.id)
            }
        }
        return gone
    }

    public mutating func forget(_ id: UUID, entries: inout [Entry]) {
        places.removeAll { $0.id == id }
        for k in entries.indices where entries[k].placeId == id { entries[k].placeId = nil }
    }

    /// "You logged Volleyball here 6 times → Gym?": the leaf you logged most at an unnamed place (≥3 times, ≥60%).
    public func suggestedName(_ id: UUID, entries: [Entry], tree: CategoryTree) -> (name: String, count: Int)? {
        let here = entries.filter { $0.placeId == id && $0.repeats == nil && $0.source != .plan }
        guard here.count >= 3 else { return nil }
        let byCat = Dictionary(grouping: here, by: \.category)
        guard let top = byCat.max(by: { $0.value.count < $1.value.count }), Double(top.value.count) / Double(here.count) >= 0.6,
              top.value.count >= 3 else { return nil }
        let name = tree.node(top.key)?.name ?? top.value[0].title
        return (name, top.value.count)
    }

    /// Names unnamed places from what you did there (E2), when it's clear. Returns the places named.
    @discardableResult
    public mutating func nameFromEntries(_ entries: [Entry], tree: CategoryTree) -> [UUID] {
        var out: [UUID] = []
        for i in places.indices where places[i].named == nil || places[i].named == .map {
            guard let s = suggestedName(places[i].id, entries: entries, tree: tree) else { continue }
            if places[i].named == .map && places[i].poi != nil { continue }
            places[i].name = s.name
            places[i].named = .entries
            out.append(places[i].id)
        }
        return out
    }
}

extension EntryBuilder {
    /// E3: each one-off entry gets the place of the visit that covers most of it (a running one: the open visit).
    /// Entries with a place already keep it. Returns how many were set.
    @discardableResult
    public static func places(_ entries: inout [Entry], visits: [PlaceVisit], book: PlaceBook, since: Date, now: Date,
                              points: [TracePoint] = [], home: SavedPlace? = nil, tree: CategoryTree = CategoryTree(),
                              calendar cal: Calendar = .current) -> Int {
        var n = 0
        let vs = LocationTrace.bounded(visits, points: points, book: book, now: now).compactMap { v -> (PlaceVisit, Place)? in
            guard (v.departure ?? now) > since, let p = book.place(for: v) else { return nil }
            return (v, p)
        }
        let homePlace = home.flatMap { book.place(at: $0.latitude, $0.longitude) }
            ?? book.places.first { $0.title.plainKey == "home" }
        let homeFixes = homePlace.map { p in
            points.filter { $0.isUsable &&
                PlaceSuggester.meters(p.latitude, p.longitude, $0.latitude, $0.longitude) <= p.radius }.map(\.at)
        } ?? []
        for i in entries.indices where entries[i].repeats == nil && entries[i].source != .plan
            && (entries[i].end ?? now) > since {
            let s = entries[i].start, e = entries[i].end ?? now
            guard e > s else { continue }
            var best: (Place, TimeInterval)?
            let overnight = tree.isUnder(entries[i].category, CategoryTree.sleep)
                || !cal.isDate(s, inSameDayAs: e)
            if overnight, let homePlace,
               homeFixes.contains(where: { s <= $0 && $0 < e })
                    || vs.contains(where: { v, p in p.id == homePlace.id && v.arrival < e && (v.departure ?? now) > s }) {
                if entries[i].placeId != homePlace.id { entries[i].placeId = homePlace.id; n += 1 }
                continue
            }
            guard entries[i].placeId == nil else { continue }
            for (v, p) in vs {
                let o = min(e, v.departure ?? now).timeIntervalSince(max(s, v.arrival))
                guard o > 0 else { continue }
                if best == nil || o > best!.1 { best = (p, o) }
            }
            if let b = best, b.1 >= e.timeIntervalSince(s) * 0.5 {
                entries[i].placeId = b.0.id
                n += 1
            }
        }
        return n
    }

    static func repairPlaces(_ entries: inout [Entry], trace: LocationTrace, book: PlaceBook, home: SavedPlace?,
                             tree: CategoryTree, now: Date) {
        let bounded = LocationTrace.bounded(trace.visits, points: trace.points, book: book, now: now)
        let evidence = bounded.compactMap { v in book.place(for: v).map { (v, $0.id) } }
        let stale = trace.visits.filter { $0.departure == nil }.compactMap { v -> (PlaceVisit, UUID)? in
            guard let fixed = bounded.first(where: { $0.arrival == v.arrival }), (fixed.departure ?? now) < now,
                  let p = book.place(for: v) else { return nil }
            return (v, p.id)
        }
        for i in entries.indices {
            let e = entries[i]
            guard let id = e.placeId, let end = e.end, end > e.start,
                  stale.contains(where: { $0.1 == id && $0.0.arrival < end }) else { continue }
            let half = end.timeIntervalSince(e.start) / 2
            guard !evidence.contains(where: { v, p in
                p == id && min(end, v.departure ?? now).timeIntervalSince(max(e.start, v.arrival)) >= half
            }) else { continue }
            entries[i].placeId = nil
        }
        places(&entries, visits: trace.visits, book: book, since: .distantPast, now: now,
               points: trace.points, home: home, tree: tree)
    }
}

/// E4: Review → Where: minutes at each place over a range (from visits), and what you did there.
public struct WhereRow: Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var minutes: Int
    /// Top categories there (from entries with that place), most first.
    public var top: [(CategoryID, Int)]

    public static func == (a: WhereRow, b: WhereRow) -> Bool { a.id == b.id && a.minutes == b.minutes && a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(id); h.combine(minutes) }
}

public enum Where {
    public static func rows(visits: [PlaceVisit], book: PlaceBook, entries: [Entry], range: DateInterval, now: Date) -> [WhereRow] {
        var minutes: [UUID: Double] = [:]
        for v in LocationTrace.bounded(visits, book: book, now: now) {
            guard let p = book.place(for: v) else { continue }
            let s = max(v.arrival, range.start), e = min(v.departure ?? now, range.end, now)
            if e > s { minutes[p.id, default: 0] += e.timeIntervalSince(s) / 60 }
        }
        return minutes.compactMap { id, m -> WhereRow? in
            guard let p = book.places.first(where: { $0.id == id }), m >= 1 else { return nil }
            var cats: [CategoryID: Int] = [:]
            for e in entries where e.placeId == id && e.repeats == nil {
                let s = max(e.start, range.start), en = min(e.end ?? now, range.end, now)
                if en > s { cats[e.category, default: 0] += Int(en.timeIntervalSince(s) / 60) }
            }
            return WhereRow(id: id, name: p.title, minutes: Int(m.rounded()), top: cats.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) })
        }.sorted { $0.minutes > $1.minutes }
    }

    /// E5: `locations.csv` (visits with their place).
    public static func csv(_ trace: LocationTrace, book: PlaceBook) -> String {
        let f = ISO8601DateFormatter()
        return Exporter.csv(["arrival", "departure", "minutes", "place", "latitude", "longitude"], trace.visits.map { v in
            let mins = v.departure.map { String(Int($0.timeIntervalSince(v.arrival) / 60)) } ?? ""
            return [f.string(from: v.arrival), v.departure.map { f.string(from: $0) } ?? "", mins, book.place(for: v)?.title ?? "",
                    String(format: "%.5f", v.latitude), String(format: "%.5f", v.longitude)]
        })
    }
}
