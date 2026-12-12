import Foundation
import ProductiumCore

/// v1.3 H: the daily backup file in a folder outside the app (iCloud Drive or another app's folder), so it survives an
/// uninstall. The folder's bookmark is kept in the Keychain, which iOS usually keeps after an uninstall, so a reinstall
/// can find the backups again before onboarding (H2).
@MainActor
enum BackupService {
    static let bookmarkKey = "backup.folder"

    enum Failure: LocalizedError {
        case noFolder, unreachable
        var errorDescription: String? {
            switch self {
            case .noFolder: return "No backup folder picked."
            case .unreachable: return "The backup folder isn't reachable. Pick it again in Settings → Backup."
            }
        }
    }

    static var bookmark: Data? {
        get { Keychain.get(bookmarkKey).flatMap { Data(base64Encoded: $0) } }
        set { Keychain.set(newValue?.base64EncodedString(), for: bookmarkKey) }
    }

    static var hasFolder: Bool { bookmark != nil }

    /// Without a picked folder the backups go to Files → On My iPhone → Productium → Backups. That survives a bad
    /// update or a broken state, but not deleting the app; a folder in iCloud Drive survives that too.
    nonisolated static let defaultFolderName = "Backups"
    static var defaultFolder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(defaultFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Keeps the folder picked in Settings or onboarding. Returns its name.
    @discardableResult
    static func choose(_ url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return url.lastPathComponent
    }

    /// The folder, with access started (call `stopAccessingSecurityScopedResource` when done). No folder picked: the
    /// app's own Backups folder.
    static func open() throws -> URL {
        guard let data = bookmark else { return defaultFolder }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            throw Failure.unreachable
        }
        guard url.startAccessingSecurityScopedResource() else { throw Failure.unreachable }
        // (stopAccessing on the default folder is a harmless no-op.)
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { bookmark = fresh }
        return url
    }

    /// Writes today's file and deletes all but the newest `BackupFiles.keep`. Returns the file's name.
    static func write(_ data: Data, now: Date, calendar: Calendar) async throws -> String {
        let dir = try open()
        defer { dir.stopAccessingSecurityScopedResource() }
        return try await store(data, in: dir, name: BackupFiles.name(for: now, calendar: calendar, dev: AppInfo.isDev), dev: AppInfo.isDev)
    }

    /// The app's own Backups folder, for when the picked folder can't be written.
    static func writeDefault(_ data: Data, now: Date, calendar: Calendar) async throws -> String {
        try await store(data, in: defaultFolder, name: BackupFiles.name(for: now, calendar: calendar, dev: AppInfo.isDev), dev: AppInfo.isDev)
    }

    /// Off the main actor: a folder in iCloud Drive can wait on a download.
    nonisolated private static func store(_ data: Data, in dir: URL, name: String, dev: Bool) async throws -> String {
        try await Task.detached(priority: .utility) {
            var coordinated: NSError?
            var failed: Error?
            NSFileCoordinator().coordinate(writingItemAt: dir.appendingPathComponent(name), options: .forReplacing, error: &coordinated) { url in
                do { try data.write(to: url, options: .atomic) } catch { failed = error }
            }
            if let e = coordinated ?? failed { throw e }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for old in BackupFiles.toDelete(names, dev: dev) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
            return name
        }.value
    }

    /// The newest backup of this build in the folder (H2: offered before onboarding on a fresh install).
    static func newest() async -> ExportBundle? {
        guard let dir = try? open() else { return nil }
        defer { dir.stopAccessingSecurityScopedResource() }
        let dev = AppInfo.isDev, appId = Bundle.main.bundleIdentifier
        return await Task.detached(priority: .userInitiated) { () -> ExportBundle? in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in BackupFiles.ours(names, dev: dev) {
                var coordinated: NSError?
                var data: Data?
                NSFileCoordinator().coordinate(readingItemAt: dir.appendingPathComponent(name), options: [], error: &coordinated) { url in
                    data = try? Data(contentsOf: url)
                }
                if let data, let b = try? ExportBundle.read(data), BackupFiles.isOurs(b, appId: appId) { return b }
            }
            return nil
        }.value
    }

    /// A picked file, read off the main actor (coordinated, so one in iCloud Drive is downloaded first).
    nonisolated static func read(_ url: URL) async throws -> ExportBundle {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var coordinated: NSError?
            var read: Result<Data, Error> = .failure(ExportBundle.ReadError.unreadable("the file couldn't be opened"))
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinated) { u in
                read = Result { try Data(contentsOf: u, options: .mappedIfSafe) }
            }
            if let coordinated { throw ExportBundle.ReadError.unreadable(coordinated.localizedDescription) }
            let data: Data
            do { data = try read.get() } catch let e as ExportBundle.ReadError { throw e } catch {
                throw ExportBundle.ReadError.unreadable(error.localizedDescription)
            }
            return try ExportBundle.read(data)
        }.value
    }
}
