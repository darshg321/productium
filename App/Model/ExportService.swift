import Foundation
import UIKit
import UserNotifications
import CoreLocation
import EventKit
import HealthKit
import ProductiumCore

enum PlistJSON {
    static func json(_ v: Any) -> JSONValue {
        switch v {
        case let s as String: return .string(s)
        case let d as Data: return .object(["$data": .string(d.base64EncodedString())])
        case let d as Date: return .object(["$date": .string(d.formatted(.iso8601))])
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            return .number(n.doubleValue)
        case let a as [Any]: return .array(a.map(json))
        case let o as [String: Any]: return .object(o.mapValues(json))
        default: return .string(String(describing: v))
        }
    }

    static func value(_ j: JSONValue) -> Any? {
        switch j {
        case .string(let s): return s
        case .bool(let b): return b
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? Int(n) as Any : n as Any
        case .array(let a): return a.compactMap(value)
        case .object(let o):
            if o.count == 1, case .string(let b)? = o["$data"] { return Data(base64Encoded: b) }
            if o.count == 1, case .string(let d)? = o["$date"] { return try? Date(d, strategy: .iso8601) }
            return o.compactMapValues(value)
        case .null: return nil
        }
    }

    static func domain(_ d: [String: Any]?) -> [String: JSONValue] { (d ?? [:]).mapValues(json) }
}

@MainActor
enum ExportService {
    nonisolated static let representedFiles: Set<String> = ["container/state.json", "container/archive.json", "container/ai-calls.json", "container/telemetry.json",
                                                 "documents/about-me.md"]

    nonisolated static var documentsURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static var appDomainName: String { Bundle.main.bundleIdentifier ?? "productium" }

    /// The export, encoded. What only the main actor can read is gathered here; the state copy, the files, the
    /// diagnostics and the encode run off it (B40).
    static func data(_ model: AppModel) async throws -> Data {
        model.saveNow()
        let info = Bundle.main.infoDictionary
        let device = ExportBundle.Device(appVersion: info?["CFBundleShortVersionString"] as? String,
                                         appBuild: info?["CFBundleVersion"] as? String,
                                         systemVersion: UIDevice.current.systemVersion, model: deviceModel,
                                         timeZone: TimeZone.current.identifier, appId: Bundle.main.bundleIdentifier)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map { r in
            ExportBundle.Notification(id: r.identifier, title: r.content.title, body: r.content.body,
                                      at: (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                                        ?? (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate(),
                                      category: r.content.categoryIdentifier, userInfo: PlistJSON.json(r.content.userInfo as? [String: Any] ?? [:]))
        }
        let delivered = await center.deliveredNotifications().map { n in
            ExportBundle.Notification(id: n.request.identifier, title: n.request.content.title, body: n.request.content.body,
                                      at: n.date, category: n.request.content.categoryIdentifier,
                                      userInfo: PlistJSON.json(n.request.content.userInfo as? [String: Any] ?? [:]))
        }
        var snapshots: [String: JSONValue] = [:]
        if let u = model.serverUsage.flatMap(JSONValue.encoding) { snapshots["usage"] = u }
        if let s = model.subscription.flatMap(JSONValue.encoding) { snapshots["subscription"] = s }
        // The alarms Productium has on the device (v1.1 C3), to compare with what the plan says should exist.
        if let al = JSONValue.encoding(await AlarmScheduler.shared.current()) { snapshots["alarms"] = al }
        let perms = await permissions()
        let defaults = PlistJSON.domain(LocalStore.defaults.persistentDomain(forName: appDomainName))
        let state = model.state, aboutMe = model.aboutMe.markdown, now = Date()
        return try await Task.detached(priority: .utility) {
            let bundle = ExportBundle(exportedAt: now, device: device, state: Persistence.exportState(state, now: now),
                                      aboutMe: aboutMe, callLog: CallLogStore.load(since: Telemetry.exportCutoff(now)),
                                      appDefaults: defaults, files: ExportService.files(), pendingNotifications: pending,
                                      deliveredNotifications: delivered, permissions: perms, serverSnapshots: snapshots,
                                      diagnostics: Diagnostics.snapshot(state, now: now, calendar: .current))
            return try ExportBundle.encoder().encode(bundle)
        }.value
    }

    nonisolated static func files() -> [String: String] {
        var out: [String: String] = [:]
        for (prefix, root) in [("container", LocalStore.containerURL), ("documents", documentsURL)] {
            // Enumerated URLs are under /private/var while the root is /var: compare resolved paths.
            let base = root.resolvingSymlinksInPath().path + "/"
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let url as URL in e {
                let path = url.resolvingSymlinksInPath().path
                guard path.hasPrefix(base) else { continue }
                let rel = String(path.dropFirst(base.count))
                if rel == "Library" || rel == BackupService.defaultFolderName || (prefix == "container" && rel == "ai-calls") {
                    e.skipDescendants(); continue
                }
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let key = "\(prefix)/\(rel)"
                guard !representedFiles.contains(key), ExportFiles.keep(key, backupsFolder: BackupService.defaultFolderName),
                      let data = try? Data(contentsOf: url) else { continue }
                out[key] = data.base64EncodedString()
            }
        }
        return out
    }

    static func permissions() async -> [String: String] {
        var p: [String: String] = [:]
        let n = await UNUserNotificationCenter.current().notificationSettings()
        p["notifications"] = ["notDetermined", "denied", "authorized", "provisional", "ephemeral"][safe: n.authorizationStatus.rawValue] ?? "\(n.authorizationStatus.rawValue)"
        let loc = CLLocationManager().authorizationStatus
        p["location"] = ["notDetermined", "restricted", "denied", "authorizedAlways", "authorizedWhenInUse"][safe: Int(loc.rawValue)] ?? "\(loc.rawValue)"
        p["motion"] = MotionService.shared.status
        let ek = EKEventStore.authorizationStatus(for: .event)
        p["calendar"] = ["notDetermined", "restricted", "denied", "fullAccess", "writeOnly"][safe: ek.rawValue] ?? "\(ek.rawValue)"
        if HKHealthStore.isHealthDataAvailable() {
            let store = HealthService.shared.store
            // HealthKit never reveals whether read access was granted; this is the share status.
            let types: [(String, HKObjectType)] = [
                ("health.sleep", HKCategoryType(.sleepAnalysis)), ("health.steps", HKQuantityType(.stepCount)),
                ("health.daylight", HKQuantityType(.timeInDaylight)), ("health.restingHeartRate", HKQuantityType(.restingHeartRate)),
                ("health.exercise", HKQuantityType(.appleExerciseTime)), ("health.workouts", HKObjectType.workoutType()),
            ]
            for (name, type) in types {
                p[name] = ["notDetermined", "sharingDenied", "sharingAuthorized"][safe: store.authorizationStatus(for: type).rawValue] ?? "?"
            }
            let status = try? await store.statusForAuthorizationRequest(toShare: [],
                                                                         read: [HKCategoryType(.sleepAnalysis), HKQuantityType(.stepCount)])
            p["health.request"] = status.map { ["unknown", "shouldRequest", "unnecessary"][safe: $0.rawValue] ?? "?" } ?? "error"
        } else {
            p["health"] = "unavailable"
        }
        return p
    }

    static var deviceModel: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static func restore(_ b: ExportBundle, into model: AppModel) {
        if let data = try? ExportBundle.encoder().encode(Persistence.exportState(model.state, now: Date())) {
            try? data.write(to: Persistence.url.deletingLastPathComponent().appendingPathComponent("state-before-restore.json"), options: .atomic)
        }
        model.state.restore(full: b.state)
        model.aboutMe = AboutMe.parse(b.aboutMe)
        model.replaceCallLog(b.callLog)
        // v1.0 exports kept friction counters etc. in an App Group suite; they now live in the standard defaults.
        for (k, v) in b.sharedDefaults { LocalStore.defaults.set(PlistJSON.value(v), forKey: k) }
        for (k, v) in b.appDefaults where RestoreDefaults.keep(k) { LocalStore.defaults.set(PlistJSON.value(v), forKey: k) }
        for (key, base64) in b.files {
            guard !representedFiles.contains(key), !key.hasPrefix("container/ai-calls/"),
                  let data = Data(base64Encoded: base64) else { continue }
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            // Exports before 1.4.2 could hold absolute paths and old backups (the /private/var mismatch).
            guard parts.count == 2, ExportFiles.keep(key, backupsFolder: BackupService.defaultFolderName) else { continue }
            let root = parts[0] == "documents" ? documentsURL : LocalStore.containerURL
            let url = root.appendingPathComponent(parts[1])
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        model.saveNow(replacingTelemetry: true)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
