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

    static func load() -> AppState {
        guard let data = try? Data(contentsOf: url) else { return AppState() }
        if Migrations.storedSchema(data) < Migrations.oldest {
            var copy = LocalStore.containerURL.appendingPathComponent("state-pre-1.6.json")
            if FileManager.default.fileExists(atPath: copy.path) {
                copy = LocalStore.containerURL.appendingPathComponent("state-pre-1.6-\(Int(Date().timeIntervalSince1970)).json")
            }
            do {
                try FileManager.default.moveItem(at: url, to: copy)
                setAside = true
                let fresh = AppState()
                loadError = save(fresh)
                return fresh
            } catch {
                loadError = "Couldn't set aside the old state: \(error)"
                return AppState()
            }
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        do {
            var s = try dec.decode(AppState.self, from: data)
            // A state.json from before the split still holds the archive; once split, the file is the archive.
            if let a = try? Data(contentsOf: archiveURL), let archive = try? dec.decode(ConversationArchive.self, from: a) {
                s.archive = archive
                savedArchive = archive
            }
            let now = Date()
            s.motion.removeAll { $0.end < now.addingTimeInterval(-14 * 86400) }
            let cutoff = Telemetry.memoryCutoff(now)
            if s.telemetry.events.contains(where: { $0.at < cutoff }),
               save(s, now: now) == nil {
                s.telemetry.events.removeAll { $0.at < cutoff }
            }
            return s
        } catch {
            loadError = "\(error) (\(data.count) bytes)"
            return AppState()
        }
    }

    /// Returns the error text when the state couldn't be encoded or written, so callers can record it (T2).
    @discardableResult
    static func save(_ s: AppState, now: Date = Date(), replacingTelemetry: Bool = false, cancellable: Bool = false) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if cancellable && Task.isCancelled { return nil }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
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
            if replacingTelemetry || !expired.isEmpty {
                let older = replacingTelemetry ? [] : try readTelemetry()
                let recent = (older + expired).filter { $0.at >= Telemetry.exportCutoff(now) }
                var seen = Set<TelemetryEvent>()
                let unique = recent.filter { seen.insert($0).inserted }
                try enc.encode(unique).write(to: telemetryURL, options: options)
            }
            main.telemetry.events.removeAll { $0.at < cutoff }
            try enc.encode(main).write(to: url, options: options)
            return nil
        } catch {
            return "\(error)"
        }
    }
    private static func readTelemetry() throws -> [TelemetryEvent] {
        do { return try ExportBundle.decoder().decode([TelemetryEvent].self, from: Data(contentsOf: telemetryURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    static func exportState(_ state: AppState, now: Date) -> AppState {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = state.forExport(now: now)
        let older = (try? readTelemetry()) ?? []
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

    private static func encoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }
}
