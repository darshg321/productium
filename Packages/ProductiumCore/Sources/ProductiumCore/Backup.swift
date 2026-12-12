import Foundation

// A daily backup file in a folder outside the app (iOS deletes the app's container on uninstall). The newest
// `BackupFiles.keep` are kept. The folder's bookmark lives in the Keychain (`BackupService`), not here.

public struct BackupState: Codable, Hashable, Sendable {
    /// What the folder is called, for Settings → Backup ("Productium Backups in iCloud Drive").
    public var folderName: String?
    public var lastWrite: Date?
    public var lastFile: String?
    public var lastError: String?
    public var lastErrorAt: Date?

    public init(folderName: String? = nil, lastWrite: Date? = nil, lastFile: String? = nil, lastError: String? = nil,
                lastErrorAt: Date? = nil) {
        self.folderName = folderName
        self.lastWrite = lastWrite
        self.lastFile = lastFile
        self.lastError = lastError
        self.lastErrorAt = lastErrorAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folderName = c.lenient(.folderName)
        lastWrite = c.lenient(.lastWrite)
        lastFile = c.lenient(.lastFile)
        lastError = c.lenient(.lastError)
        lastErrorAt = c.lenient(.lastErrorAt)
    }

    enum CodingKeys: String, CodingKey { case folderName, lastWrite, lastFile, lastError, lastErrorAt }

    /// A failure newer than the last good write (shown in Settings → Backup and as a Quiet prompt on Home).
    public var failing: Bool { lastError != nil && (lastErrorAt ?? .distantPast) >= (lastWrite ?? .distantPast) }
}

public enum BackupFiles {
    /// A week at two a day.
    public static let keep = 14
    public static let prefix = "Productium-"
    /// Dev builds name their files apart, so the two builds never prune or offer each other's.
    public static let devPrefix = "ProductiumDev-"
    public static func prefix(dev: Bool) -> String { dev ? devPrefix : prefix }

    public static func name(for d: Date, calendar cal: Calendar, dev: Bool = false) -> String {
        "\(prefix(dev: dev))\(DayKeys.key(d, cal))-\(Int(d.timeIntervalSince1970)).json"
    }

    /// The day a backup file is from (nil: not one of ours).
    public static func day(of name: String, dev: Bool = false) -> String? {
        let prefix = prefix(dev: dev)
        guard name.hasPrefix(prefix), name.hasSuffix(".json") else { return nil }
        let k = String(name.dropFirst(prefix.count).dropLast(5))
        guard k.range(of: #"^\d{4}-\d{2}-\d{2}(?:-\d{1,12})?$"#, options: .regularExpression) != nil else { return nil }
        return String(k.prefix(10))
    }

    /// v1.6.1: twice a day: on the first refresh or launch 12 h after the last good write .
    public static let interval: TimeInterval = 12 * 3600

    /// A write that failed is tried again after this long, not on every refresh.
    public static let retryAfter: TimeInterval = 3600

    public static func isDue(last: Date?, failedAt: Date? = nil, now: Date) -> Bool {
        if let f = failedAt, f >= (last ?? .distantPast), now >= f, now.timeIntervalSince(f) < retryAfter { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval || now < last
    }

    /// Ours, newest first. Other files in the folder are never touched.
    public static func ours(_ names: [String], dev: Bool = false) -> [String] {
        let prefix = prefix(dev: dev)
        func stamp(_ name: String) -> Int {
            Int(name.dropFirst(prefix.count + 11).dropLast(5)) ?? 0
        }
        return names.compactMap { name in day(of: name, dev: dev).map { ($0, stamp(name), name) } }
            .sorted { $0 > $1 }.map { $0.2 }
    }

    /// What to delete after writing: everything of ours older than the newest `keep`.
    public static func toDelete(_ names: [String], keep: Int = keep, dev: Bool = false) -> [String] {
        Array(ours(names, dev: dev).dropFirst(keep))
    }

    /// A backup another build wrote (release and dev can share a folder) isn't offered.
    public static func isOurs(_ b: ExportBundle, appId: String?) -> Bool {
        guard let theirs = b.device.appId, let appId else { return true }
        return theirs == appId
    }

    /// "Restore from Friday's backup (2,140 entries)" (`kind` "server backup" for the server's copy).
    public static func offer(_ b: ExportBundle, now: Date, calendar cal: Calendar, kind: String = "backup") -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: b.exportedAt), to: cal.startOfDay(for: now)).day ?? 0
        let f = DateFormatter.local(days < 7 ? "EEEE" : "MMM d", cal)
        let when = days == 0 ? "today's" : days == 1 ? "yesterday's" : "\(f.string(from: b.exportedAt))'s"
        let n = NumberFormatter.localizedString(from: NSNumber(value: b.state.entries.count), number: .decimal)
        return "Restore from \(when) \(kind) (\(n) entries)"
    }
}
