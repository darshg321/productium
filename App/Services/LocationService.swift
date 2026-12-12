import Foundation
import CoreLocation
import MapKit
import Observation
import ProductiumCore

@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored static let shared = LocationService()
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored var onTransition: ((String, Bool) -> Void)?
    @ObservationIgnored var onVisit: ((PlaceVisit) -> Void)?
    /// E1: a coarse point while moving (significant changes, fixes), for the location history.
    @ObservationIgnored var onPoint: ((TracePoint) -> Void)?
    /// E1: kept while continuous updates run (`LocationNeed`), so they keep coming in the background (iOS 17+).
    @ObservationIgnored private var session: AnyObject?
    @ObservationIgnored private var need: LocationNeed?
    @ObservationIgnored private var budget = LocationSession()
    /// Continuous updates stopped on their own (the window ended or used its cap): decide again.
    @ObservationIgnored var onNeedLapsed: (() -> Void)?
    @ObservationIgnored private var pendingFix: CheckedContinuation<CLLocation?, Never>?
    private(set) var status: CLAuthorizationStatus = .notDetermined

    @ObservationIgnored private var wantsAlways = false
    @ObservationIgnored var visitsWanted = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        status = manager.authorizationStatus
    }


    /// iOS ignores an Always request made while the When-In-Use prompt is up, so ask for When In Use first
    /// and escalate once the answer arrives (and only once).
    func requestAlways() {
        wantsAlways = true
        status = manager.authorizationStatus
        switch status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: escalateIfNeeded()
        default: break
        }
    }

    private func escalateIfNeeded() {
        guard wantsAlways, manager.authorizationStatus == .authorizedWhenInUse,
              !LocalStore.defaults.bool(forKey: LocalStore.Key.askedAlwaysLocation) else { return }
        LocalStore.defaults.set(true, forKey: LocalStore.Key.askedAlwaysLocation)
        manager.requestAlwaysAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        status = m.authorizationStatus
        escalateIfNeeded()
        monitorVisits(visitsWanted)
    }

    var statusText: String {
        switch status {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "Only While Using"
        case .denied: return "Off"
        case .restricted: return "Restricted"
        default: return "Not Asked"
        }
    }

    /// Arrive and leave events need Always; While Using only works with the app open.

    func currentLocation() async -> CLLocation? {
        await withCheckedContinuation { c in
            // A second ask before the first fix: the first one gets nil rather than waiting forever.
            pendingFix?.resume(returning: nil)
            pendingFix = c
            manager.requestLocation()
        }
    }

    func monitor(_ places: [SavedPlace]) {
        for r in manager.monitoredRegions { manager.stopMonitoring(for: r) }
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        for p in places.prefix(20) {
            let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude),
                                     radius: min(p.radius, manager.maximumRegionMonitoringDistance), identifier: p.id)
            r.notifyOnEntry = true
            r.notifyOnExit = true
            manager.startMonitoring(for: r)
        }
    }

    /// Visits need Always. They find the places you keep returning to without a location history.
    func monitorVisits(_ on: Bool) {
        if on, manager.authorizationStatus == .authorizedAlways {
            manager.startMonitoringVisits()
            // E1: significant changes too (cheap, works with the app closed), for the points between visits.
            if CLLocationManager.significantLocationChangeMonitoringAvailable() { manager.startMonitoringSignificantLocationChanges() }
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = true
        } else {
            manager.stopMonitoringVisits()
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    /// Continuous updates only while `LocationNeed` says moving is plausible, at most `LocationNeed.capMinutes` a window.
    func apply(_ need: LocationNeed) {
        self.need = need
        continuous(budget.allows(need, now: Date()))
    }

    private func continuous(_ on: Bool) {
        guard #available(iOS 17.0, *), manager.authorizationStatus == .authorizedAlways else { return }
        if on, session == nil {
            session = CLBackgroundActivitySession()
            manager.distanceFilter = 50
            manager.startUpdatingLocation()
        } else if !on, let s = session as? CLBackgroundActivitySession {
            s.invalidate()
            session = nil
            manager.stopUpdatingLocation()
            manager.distanceFilter = kCLDistanceFilterNone
        }
    }

    /// iOS saw you stop moving: continuous updates end here (visits and geofences wake them again).
    func locationManagerDidPauseLocationUpdates(_ m: CLLocationManager) { continuous(false) }

    /// E2: a place's street address ("12 Oak St, Toronto") and a name for it: a landmark iOS knows there (a school, a
    /// park), else the street address. Not the nearest business, which is often a neighbour's.
    func lookup(latitude: Double, longitude: Double) async -> (name: String, address: String?)? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude))
        guard let m = marks?.first else { return nil }
        let street = [m.subThoroughfare, m.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let address = [street.isEmpty ? nil : street, m.locality].compactMap { $0 }.joined(separator: ", ")
        let landmarks = m.areasOfInterest ?? []
        let building = landmarks.first { !$0.localizedCaseInsensitiveContains("university of ")
            && $0.plainKey != m.locality?.plainKey }
        guard let name = building ?? landmarks.first ?? m.name ?? m.thoroughfare ?? m.subLocality else { return nil }
        return (name, address.isEmpty ? nil : address)
    }

    func locationManager(_ m: CLLocationManager, didVisit visit: CLVisit) {
        let arrival = visit.arrivalDate == .distantPast ? nil : visit.arrivalDate
        guard let arrival else { return }
        let departure = visit.departureDate == .distantFuture ? nil : visit.departureDate
        onVisit?(PlaceVisit(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude,
                            arrival: arrival, departure: departure))
    }

    func locationManager(_ m: CLLocationManager, didEnterRegion region: CLRegion) { onTransition?(region.identifier, true) }
    func locationManager(_ m: CLLocationManager, didExitRegion region: CLRegion) { onTransition?(region.identifier, false) }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        pendingFix?.resume(returning: locations.last)
        pendingFix = nil
        for l in locations {
            let p = TracePoint(at: l.timestamp, latitude: l.coordinate.latitude, longitude: l.coordinate.longitude, accuracy: l.horizontalAccuracy)
            if p.isUsable { onPoint?(p) }
        }
        if session != nil, let need, !budget.allows(need, now: Date()) {
            continuous(false)
            onNeedLapsed?()
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        pendingFix?.resume(returning: nil)
        pendingFix = nil
    }
}
