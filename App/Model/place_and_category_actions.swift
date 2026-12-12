import Foundation
import SwiftUI
import UIKit
import ProductiumCore

extension AppModel {
    // MARK: Places (E)

    /// A visit from iOS (or a geofence): kept in the history, clustered into places, the open one is "here".
    func noteVisit(_ v: PlaceVisit) {
        state.trace.add(v)
        state.visits = Array(state.trace.visits.suffix(200))
        if let place = state.places.first(where: { p in
               (p.id == "home" || p.id == "school")
                   && PlaceTime.distance(p.latitude, p.longitude, v.latitude, v.longitude) <= p.radius
           }) {
            recordSchoolArrival(place.id, at: v.arrival)
        }
        let made = state.placeBook.cluster([v].filter { $0.departure != nil }, now: Date())
        if let p = made.first { Task { await nameFromMap(p) } }
        log(.sensor, "visit", ["arrival": "\(v.arrival)", "departure": v.departure.map { "\($0)" } ?? "open",
                               "place": state.placeBook.place(for: v)?.title ?? "new"])
        commit(.save)
        applyLocationNeed()
    }

    /// E2: the address names a new place when nothing better does (a school, "12 Oak St").
    func nameFromMap(_ p: Place) async {
        guard let found = await LocationService.shared.lookup(latitude: p.latitude, longitude: p.longitude),
              let i = state.placeBook.places.firstIndex(where: { $0.id == p.id }) else { return }
        state.placeBook.setPOI(p.id, found.name)
        state.placeBook.places[i].address = found.address
        if let address = found.address, !state.placeBook.places[i].confirmed,
           let same = state.placeBook.places.first(where: {
               $0.id != p.id && !$0.confirmed && $0.address?.plainKey == address.plainKey
                   && $0.title.plainKey == state.placeBook.places[i].title.plainKey
           }) {
            mergePlace(p.id, into: same.id)
        }
        mergeSameNamedPlaces()
        commit(.save)
    }

    /// Places with the same name close together are one place (time there moves with it).
    func mergeSameNamedPlaces() {
        var es = state.entries
        let gone = state.placeBook.mergeSameNames(entries: &es)
        guard !gone.isEmpty else { return }
        state.entries = es
        log(.sensor, "places_merged", ["count": "\(gone.count)"])
    }

    private static var lookingUp = false
    /// When each place was last looked up: one that fails waits a day, so the others get their turn.
    private static var lookedUp: [UUID: Date] = [:]
    /// Every place gets its street address (a few per refresh: the geocoder is rate-limited).
    func fillAddresses() async {
        guard !Self.lookingUp else { return }
        Self.lookingUp = true
        defer { Self.lookingUp = false }
        let dayAgo = Date().addingTimeInterval(-86400)
        let due = state.placeBook.places.filter { $0.address == nil && (Self.lookedUp[$0.id] ?? .distantPast) < dayAgo }
        for p in due.sorted(by: { $0.visits > $1.visits }).prefix(8) {
            Self.lookedUp[p.id] = Date()
            await nameFromMap(p)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    func setSchoolLocation(_ place: Place) {
        state.places.removeAll { $0.id == "school" }
        state.places.append(SavedPlace(id: "school", name: place.title, latitude: place.latitude,
                                       longitude: place.longitude, radius: place.radius))
        if state.integrations.location { LocationService.shared.monitor(state.places) }
        commit(.save)
    }

    /// v2.0 §5.1: one commute detector. An arrival at school or home (a geofence, a visit, a stay) makes the trip from
    /// when you really left; the walks (`recordSchoolWalks`) and then the usual length fill in when nothing saw it.
    func recordSchoolArrival(_ place: String, at arrival: Date) {
        guard state.integrations.location, isSchoolDay(arrival) else { return }
        let towardSchool = place == "school"
        let origin = towardSchool ? "home" : "school"
        let geofence = LocalStore.defaults.double(forKey: LocalStore.Key.commuteDeparture(origin))
        let departure = SchoolCommute.departure(from: state.places.first { $0.id == origin }, visits: state.trace.visits,
                                                geofenceExit: geofence > 0 ? Date(timeIntervalSince1970: geofence) : nil, arrival: arrival)
        guard cal.isDate(departure, inSameDayAs: arrival), !towardSchool || isSchoolLeaveTime(departure) else { return }
        SchoolCommute.record(from: departure, to: arrival, towardSchool: towardSchool, entries: &state.entries)
    }

    func isSchoolLeaveTime(_ at: Date) -> Bool {
        SchoolCommute.isLeaveTime(at, window: state.prefs.schoolLeaveWindow, entries: state.entries, calendar: cal)
    }

    func recordSchoolWalks(now: Date) {
        let today = Days.dayInterval(now, cal)
        guard isSchoolDay(now) else { return }
        let classes = Days.expand(state.entries, in: today, now: now, book: state.dayRules, calendar: cal)
            .filter { $0.entry.source != .plan && state.categories.isUnder($0.category, CategoryTree.school) }
        let schoolEnd = classes.map(\.end).max()
        let rs = routines
        let walks = SchoolCommute.walks(state.motion, day: today, now: now, schoolEnd: schoolEnd, leaving: isSchoolLeaveTime,
                                        usual: (rs.first { $0.id == "to_school" }?.range, rs.first { $0.id == "from_school" }?.range))
        if let walk = walks.toSchool {
            SchoolCommute.record(from: walk.start, to: walk.end, towardSchool: true, entries: &state.entries)
        }
        if let walk = walks.home {
            SchoolCommute.record(from: walk.start, to: walk.end, towardSchool: false, entries: &state.entries)
        }
        // The last fallback: nothing saw the trip, so it is the usual length from when you really left (the
        // geofence's exit that day, else the first class or the last one's end). `record` keeps one each way.
        func exit(_ place: String) -> Date? {
            let at = LocalStore.defaults.double(forKey: LocalStore.Key.commuteDeparture(place))
            return at > 0 && cal.isDate(Date(timeIntervalSince1970: at), inSameDayAs: now) ? Date(timeIntervalSince1970: at) : nil
        }
        if let first = classes.map(\.start).min(), first <= now, let usual = rs.first(where: { $0.id == "to_school" && $0.enabled })?.minutes {
            let left = exit("home").flatMap { isSchoolLeaveTime($0) && $0 < first ? $0 : nil } ?? first.addingTimeInterval(-Double(usual) * 60)
            SchoolCommute.estimate(departure: left, towardSchool: true, usualMinutes: usual, now: now, entries: &state.entries)
        }
        if let end = schoolEnd, end <= now, let usual = rs.first(where: { $0.id == "from_school" && $0.enabled })?.minutes {
            let left = exit("school").flatMap { $0 >= end.addingTimeInterval(-30 * 60) ? $0 : nil } ?? end
            SchoolCommute.estimate(departure: left, towardSchool: false, usualMinutes: usual, now: now, entries: &state.entries)
        }
    }

    func renamePlace(_ id: UUID, _ name: String) {
        state.placeBook.name(id, name)
        mergeSameNamedPlaces()
        commit(.save)
    }

    /// H2: two places that are the same spot become one (the first keeps its name; time there moves with it).
    func mergePlace(_ gone: UUID, into keep: UUID) {
        var es = state.entries
        state.placeBook.merge(keep, gone, entries: &es)
        state.entries = es
        commit(.save, log: LogLine(.sensor, "places_merged"))
    }

    func placeName(_ id: UUID?) -> String? { id.flatMap { pid in state.placeBook.places.first { $0.id == pid }?.title } }

    // MARK: Categories (C4, K4)

    func renameCategory(_ id: CategoryID, _ name: String) {
        applyUI([BoxOp(.category, .change, ref: id, BoxFields(title: name))], what: "rename category")
    }

    func recolourCategory(_ id: CategoryID, _ colour: String) {
        applyUI([BoxOp(.category, .change, ref: id, BoxFields(colour: colour))], what: "recolour category", quiet: true)
    }

    func mergeCategory(_ id: CategoryID, into: CategoryID) {
        applyUI([BoxOp(.category, .remove, ref: id, BoxFields(category: into))], what: "merge category")
        state.categoryRules.remap(id, to: into)
    }

    /// The taxonomy pass (C5): at most daily, when new leaves filled up or weekly.
    func taxonomyPass() async {
        let now = Date()
        // v2.0 §5.5: background passes wait while the Box is busy (they share the server's few slots).
        guard !busy.contains(.dump), TaxonomyPass.due(tree: state.categories, entries: state.entries, log: state.taxonomy, now: now),
              aiAllowed(.taxonomy) else { return }
        state.taxonomy.lastRun = now
        aiWorking = "Sorting categories"
        defer { aiWorking = nil }
        guard let out = try? await ClaudeClient.shared.structured(
            feature: .taxonomy, system: TaxonomyPass.system(),
            user: TaxonomyPass.request(tree: state.categories, entries: state.entries, rules: state.categoryRules, now: now, calendar: cal),
            schema: TaxonomyPass.schema, as: TaxonomyPass.Output.self, maxTokens: 1200, accept: { _ in true }) else { return }
        var tree = state.categories, es = state.entries, rules = state.categoryRules
        let (run, refused) = TaxonomyPass.apply(out.ops, tree: &tree, entries: &es, rules: &rules, now: now)
        log(.ai, "taxonomy", ["applied": run?.lines.joined(separator: " | ") ?? "", "refused": refused.joined(separator: " | ")])
        guard let run else { return }
        state.categories = tree
        state.entries = es
        state.categoryRules = rules
        state.remapCategories(run.merged ?? [:])
        state.taxonomy.runs.append(run)
        state.taxonomy.runs = Array(state.taxonomy.runs.suffix(30))
        commit(.save, toast: run.lines.count == 1 ? run.lines[0] : "Tidied categories: \(run.lines.prefix(2).joined(separator: ", "))…")
    }

    func revertTaxonomy(_ id: UUID) {
        guard state.taxonomy.revertible == id, let i = state.taxonomy.runs.firstIndex(where: { $0.id == id }) else { return }
        var tree = state.categories, es = state.entries, rules = state.categoryRules
        let gone = TaxonomyPass.revert(state.taxonomy.runs[i], tree: &tree, entries: &es, rules: &rules)
        state.categories = tree
        state.entries = es
        state.categoryRules = rules
        state.remapCategories(gone)
        state.taxonomy.runs[i].reverted = true
        commit(.replan)
    }

    /// "Never change this": the node becomes yours, so the pass leaves it alone.
    func pinCategory(_ id: CategoryID) {
        if let i = state.categories.nodes.firstIndex(where: { $0.id == id }) { state.categories.nodes[i].yours = true; save() }
    }

    // MARK: Alarms (J3)

    /// Every alarm you'd hear: your own (entries with an alarm), the wake alarm, and the generated ones.
    var entryAlarmList: [Entry] {
        state.entries.filter { $0.alert?.kind == .alarm && $0.source != .plan }.sorted { $0.start < $1.start }
    }

    func removeAlarm(_ e: Entry) {
        applyUI([BoxOp(.entry, .change, ref: EntryRef.entry(e.id), BoxFields(alert: "none"))], what: "alarm off")
    }
}

extension AppModel {
    func mergeActivities(_ s: MergeSuggestion) {
        guard ActivityIdentity.merge(s.from.id, into: s.into.id, in: &state.quickStarts, at: Date()) else { return }
        commit(.save, log: LogLine(.log, "activities_merged", ["from": s.from.title, "into": s.into.title]), toast: "Merged \(s.from.title) into \(s.into.title).")
    }

    func undoMerge(_ m: ActivityMerge) {
        ActivityIdentity.undo(m, in: &state.quickStarts)
        commit(.save, log: LogLine(.log, "activities_unmerged"))
    }

    func keepApart(_ s: MergeSuggestion) {
        ActivityIdentity.keepApart(s, in: &state.quickStarts)
        commit(.save)
    }
}
