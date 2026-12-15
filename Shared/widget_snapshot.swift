import Foundation

/// v2.1 §7: what the Home and Lock Screen widgets show, written by the app into the App Group on each save.
/// A free account's signer registers the group as `group.<app id>.<team id>`, so its name is read from the
/// provisioning profile. With no App Group the widgets show only what needs no data (mood, open the app).
struct WidgetSnapshot: Codable, Equatable {
    struct Item: Codable, Equatable {
        var id: UUID
        var title: String
        var minutes: Int
    }

    struct Running: Codable, Equatable {
        var title: String
        var since: Date
        var isWork: Bool
    }

    var at: Date
    var streak: Int
    var litToday: Bool
    var perfect: Bool
    var freezes: Int
    var xpToday: Int
    var xpGoal: Int
    var top: Item?
    var running: Running?
    /// Today's mood quadrant's emoji, once logged.
    var mood: String?

    /// The snapshot as it stands at `date`: a day later, today isn't lit and has no XP yet. The streak stands (the
    /// last days can still be lit or saved, `Streaks.run`) until the app says otherwise.
    func on(_ date: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        guard !calendar.isDate(at, inSameDayAs: date) else { return self }
        var s = self
        s.litToday = false
        s.xpToday = 0
        s.top = nil
        s.mood = nil
        return s
    }

    static let file = "widget.json"

    /// The App Group's name from this bundle's embedded profile (an app extension has its own), else none.
    static let groupId: String? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
              let plist = try? PropertyListSerialization.propertyList(from: Data(text[start.lowerBound..<end.upperBound].utf8), format: nil)
                  as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any],
              let groups = ent["com.apple.security.application-groups"] as? [String] else { return nil }
        let base = (Bundle.main.bundleIdentifier ?? "").replacingOccurrences(of: ".widgets", with: "")
        return groups.first { $0.hasPrefix("group.\(base)") } ?? groups.first
    }()

    static var url: URL? {
        groupId.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }?.appendingPathComponent(file)
    }

    static func read() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    /// Writes it when it changed; true when it did (the widgets then reload).
    @discardableResult
    func write() -> Bool {
        guard let url = Self.url else { return false }
        var old = Self.read()
        old?.at = at
        guard old != self else { return false }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
