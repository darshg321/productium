import Foundation

// v1.3 H1: a daily backup file in a folder outside the app (iOS deletes the app's container on uninstall). The
// newest 3 are kept. The folder's bookmark lives in the Keychain and LocalStore (device-only), not here.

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
        folderName = try? c.decodeIfPresent(String.self, forKey: .folderName)
        lastWrite = try? c.decodeIfPresent(Date.self, forKey: .lastWrite)
        lastFile = try? c.decodeIfPresent(String.self, forKey: .lastFile)
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        lastErrorAt = try? c.decodeIfPresent(Date.self, forKey: .lastErrorAt)
    }

    enum CodingKeys: String, CodingKey { case folderName, lastWrite, lastFile, lastError, lastErrorAt }

    /// A failure newer than the last good write (shown in Settings → Backup and as a Quiet prompt on Home).
    public var failing: Bool { lastError != nil && (lastErrorAt ?? .distantPast) >= (lastWrite ?? .distantPast) }
}

public enum BackupFiles {
    public static let keep = 6
    public static let prefix = "Productium-"

    public static func name(for d: Date, calendar cal: Calendar) -> String {
        "\(prefix)\(DayKeys.key(d, cal))-\(Int(d.timeIntervalSince1970)).json"
    }

    /// The day a backup file is from (nil: not one of ours).
    public static func day(of name: String) -> String? {
        guard name.hasPrefix(prefix), name.hasSuffix(".json") else { return nil }
        let k = String(name.dropFirst(prefix.count).dropLast(5))
        guard k.range(of: #"^\d{4}-\d{2}-\d{2}(?:-\d{1,12})?$"#, options: .regularExpression) != nil else { return nil }
        return String(k.prefix(10))
    }

    /// v1.6.1: twice a day: on the first refresh or launch 12 h after the last good write .
    public static let interval: TimeInterval = 12 * 3600

    public static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval || now < last
    }

    /// Ours, newest first. Other files in the folder are never touched.
    public static func ours(_ names: [String]) -> [String] {
        func stamp(_ name: String) -> Int {
            Int(name.dropFirst(prefix.count + 11).dropLast(5)) ?? 0
        }
        return names.compactMap { name in day(of: name).map { ($0, stamp(name), name) } }
            .sorted { $0 > $1 }.map { $0.2 }
    }

    /// What to delete after writing: everything of ours older than the newest `keep`.
    public static func toDelete(_ names: [String], keep: Int = keep) -> [String] { Array(ours(names).dropFirst(keep)) }

    /// "Restore from Friday's backup (2,140 entries)" (`kind` "server backup" for the server's copy).
    public static func offer(_ b: ExportBundle, now: Date, calendar cal: Calendar, kind: String = "backup") -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: b.exportedAt), to: cal.startOfDay(for: now)).day ?? 0
        let f = DateFormatter.local(days < 7 ? "EEEE" : "MMM d", cal)
        let when = days == 0 ? "today's" : days == 1 ? "yesterday's" : "\(f.string(from: b.exportedAt))'s"
        let n = NumberFormatter.localizedString(from: NSNumber(value: b.state.entries.count), number: .decimal)
        return "Restore from \(when) \(kind) (\(n) entries)"
    }
}
