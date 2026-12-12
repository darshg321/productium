import Foundation
import ProductiumCore

struct RestorePreview: Identifiable {
    let id = UUID()
    var exportedAt: Date?
    var summary: String
    var bundle: ExportBundle
}

enum Persistence {
    static var url: URL { LocalStore.containerURL.appendingPathComponent("state.json") }
    /// v1.7.6: archived conversations (most of the state's size) live in their own file, written only when they change,
    /// so the frequent saves of state.json stay small.
    static var archiveURL: URL { LocalStore.containerURL.appendingPathComponent("archive.json") }
    static var telemetryURL: URL { LocalStore.containerURL.appendingPathComponent("telemetry.json") }
    nonisolated(unsafe) private static var savedArchive: ConversationArchive?
    private static let lock = NSLock()

    /// Set when the stored state couldn't be read; `AppModel` writes it to the telemetry on launch (T2).
    nonisolated(unsafe) static var loadError: String?
    /// v1.6 H: a state.json from before 1.6 was moved to `state-pre-1.6.json`; onboarding offers a 1.6 backup.
    nonisolated(unsafe) static var setAside = false

    /// Set while a stored file exists but couldn't be read (locked before first unlock, or damaged and not set aside):
    /// saving then would overwrite it with an empty state, so `save` refuses until `reloadIfBlocked` succeeds.
    nonisolated(unsafe) static var blocked = false
    /// The schema of a state.json from a newer build: left in place, never saved over, and `RootView` asks for an update.
    nonisolated(unsafe) static var newerSchema: Int?

    static func load() -> AppState {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return AppState() }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            blocked = true
            loadError = "Couldn't read state.json: \(error)"
            return AppState()
        }
        if let newer = Migrations.newer(data) { return refuse(newer) }
        if Migrations.storedSchema(data) < Migrations.oldest {
            var copy = LocalStore.containerURL.appendingPathComponent("state-pre-1.6.json")
            if files.fileExists(atPath: copy.path) {
                copy = LocalStore.containerURL.appendingPathComponent("state-pre-1.6-\(Int(Date().timeIntervalSince1970)).json")
            }
            do {
                try files.moveItem(at: url, to: copy)
                setAside = true
                let fresh = AppState()
                loadError = save(fresh)
                return fresh
            } catch {
                blocked = true
                loadError = "Couldn't set aside the old state: \(error)"
                return AppState()
            }
        }
        let dec = ExportBundle.decoder()
        let report = DecodeReport()
        dec.userInfo[DecodeReport.key] = report
        do {
            var s = try dec.decode(AppState.self, from: data)
            if !report.unreadKeys.isEmpty {
                loadError = "Unread fields: \(report.unreadKeys.joined(separator: ", "))"
                keepCopy(data, as: "state-unread")
            }
            if files.fileExists(atPath: archiveURL.path) {
                do {
                    let archive = try dec.decode(ConversationArchive.self, from: Data(contentsOf: archiveURL))
                    s.archive = archive
                    savedArchive = archive
                } catch let error as DecodingError {
                    loadError = "archive.json: \(error)"
                    do { try files.moveItem(at: archiveURL, to: aside("archive-unreadable")) } catch { blocked = true; return s }
                } catch {
                    blocked = true
                    loadError = "Couldn't read archive.json: \(error)"
                    return s
                }
            }
            blocked = false
            let now = Date()
            s.motion.removeAll { $0.end < now.addingTimeInterval(-14 * 86400) }
            let cutoff = Telemetry.memoryCutoff(now)
            if s.telemetry.events.contains(where: { $0.at < cutoff }),
               save(s, now: now) == nil {
                s.telemetry.events.removeAll { $0.at < cutoff }
            }
            return s
        } catch let newer as NewerSchema {
            return refuse(newer)
        } catch {
            loadError = "\(error) (\(data.count) bytes)"
            do { try files.moveItem(at: url, to: aside("state-unreadable")) } catch { blocked = true }
            return AppState()
        }
    }

    /// After a locked launch: the stored state once it can be read (nil while it still can't, or if nothing was blocked).
    static func reloadIfBlocked() -> AppState? {
        guard blocked, newerSchema == nil else { return nil }
        let s = load()
        return blocked ? nil : s
    }

    private static func refuse(_ newer: NewerSchema) -> AppState {
        newerSchema = newer.schema
        blocked = true
        loadError = "state.json is schema \(newer.schema); this build reads up to \(AppState.schema)"
        return AppState()
    }

    private static func aside(_ name: String) -> URL {
        LocalStore.containerURL.appendingPathComponent("\(name)-\(Int(Date().timeIntervalSince1970)).json")
    }

    private static func keepCopy(_ data: Data, as name: String) {
        try? data.write(to: aside(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Returns the error text when the state couldn't be encoded or written, so callers can record it (T2).
    @discardableResult
    static func save(_ s: AppState, now: Date = Date(), replacingTelemetry: Bool = false, cancellable: Bool = false) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if cancellable && Task.isCancelled { return nil }
        if blocked { return "state.json couldn't be read yet; not saved over" }
        let enc = ExportBundle.compactEncoder()
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        do {
            if s.archive != savedArchive {
                try enc.encode(s.archive).write(to: archiveURL, options: options)
                savedArchive = s.archive
            }
            var main = s
            main.archive = ConversationArchive()
            let cutoff = Telemetry.memoryCutoff(now)
            let expired = main.telemetry.events.filter { $0.at < cutoff }
            main.telemetry.events.removeAll { $0.at < cutoff }
            try enc.encode(main).write(to: url, options: options)
            if replacingTelemetry || !expired.isEmpty {
                let older = replacingTelemetry ? [] : readTelemetry()
                let recent = (older + expired).filter { $0.at >= Telemetry.exportCutoff(now) }
                var seen = Set<TelemetryEvent>()
                let unique = recent.filter { seen.insert($0).inserted }
                try enc.encode(unique).write(to: telemetryURL, options: options)
            }
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// The sidecar log is best effort: an unreadable telemetry.json never stops state.json from saving.
    private static func readTelemetry() -> [TelemetryEvent] {
        (try? ExportBundle.decoder().decode([TelemetryEvent].self, from: Data(contentsOf: telemetryURL))) ?? []
    }

    static func exportState(_ state: AppState, now: Date) -> AppState {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = state.forExport(now: now)
        let older = readTelemetry()
        let current = Set(snapshot.telemetry.events)
        snapshot.telemetry.events = older.filter { $0.at >= Telemetry.exportCutoff(now) && !current.contains($0) }
            + snapshot.telemetry.events
        snapshot.telemetry.events.sort { $0.at < $1.at }
        return snapshot
    }
}

enum AboutMeStore {
    static var url: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("about-me.md")
    }

    static func load() -> AboutMe {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return .empty }
        return AboutMe.parse(text)
    }

    static func save(_ me: AboutMe) {
        try? Data(me.markdown.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum CallLogStore {
    static var url: URL { LocalStore.containerURL.appendingPathComponent("ai-calls.json") }
    static var directory: URL { LocalStore.containerURL.appendingPathComponent("ai-calls", isDirectory: true) }

    static func load(since: Date = .distantPast) -> AICallLog {
        let decoder = ExportBundle.decoder()
        let old = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { try? decoder.decode(AICallLog.self, from: $0) }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var calls = old?.calls.filter { $0.at >= since } ?? []
        var seen = Set(calls.map(\.id))
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let call = try? decoder.decode(AICall.self, from: data),
                  call.at >= since, seen.insert(call.id).inserted else { continue }
            calls.append(call)
        }
        return AICallLog(calls: calls.sorted { $0.at < $1.at })
    }

    static func call(_ id: UUID) -> AICall? {
        if let data = try? Data(contentsOf: file(id)), let call = try? ExportBundle.decoder().decode(AICall.self, from: data) {
            return call
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return (try? ExportBundle.decoder().decode(AICallLog.self, from: data))?.calls.last { $0.id == id }
    }

    static func append(_ call: AICall) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder().encode(call).write(to: file(call.id), options: protection)
    }

    static func replace(_ log: AICallLog) throws {
        try encoder().encode(log).write(to: url, options: protection)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private static let protection: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    private static func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    private static func encoder() -> JSONEncoder { ExportBundle.compactEncoder() }
}
