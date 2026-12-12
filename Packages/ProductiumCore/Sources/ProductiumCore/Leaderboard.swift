import Foundation

// The group: friends see each other's day through the Productium server (`server/`). Only the day's blocks, budget
// progress, level and closed days leave the phone, with a display name; never tasks' details or places. A group is a
// random id; whoever has the invite link is in it. Each member writes only their own row (a random key, set on the
// first write). v2.0 §5.10: the day-score board is gone.

/// Your row: the name the group sees.
public struct BoardPost: Codable, Hashable, Sendable {
    public var name: String
    public init(name: String) { self.name = String(name.prefix(40)) }
}

public struct BoardGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// The server's base URL (`ProductiumServer.url`; older groups stored the retired Cloudflare Worker's, see `ProductiumServer.current`).
    public var server: String
    public var memberId: String
    public var memberKey: String
    public var joinedAt: Date
    public init(id: String, name: String, server: String, memberId: String, memberKey: String, joinedAt: Date) {
        self.id = id; self.name = name; self.server = server; self.memberId = memberId; self.memberKey = memberKey; self.joinedAt = joinedAt
    }
}

public struct LeaderboardState: Codable, Hashable, Sendable {
    /// The name friends see.
    public var displayName = ""
    public var groups: [BoardGroup] = []
    /// v2.0 §5.10: members whose nudges you muted.
    @SortedSet public var muted: Set<String> = []
    /// The newest nudge already shown, per group (the server's `at`).
    public var nudgesSeen: [String: Double] = [:]
    /// Picks made for you, kept as real items (`GroupPicks`).
    public var picks: [GroupTask] = []
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayName = c.lenient(.displayName, "")
        groups = c.lenient(.groups, [])
        muted = c.lenient(.muted, [])
        nudgesSeen = c.lenient(.nudgesSeen, [:])
        picks = c.lenient(.picks, [])
    }
}

public enum Leaderboard {
    // MARK: Ids, keys and invites

    /// 128 random bits, URL-safe (the server accepts [A-Za-z0-9_-]{8,64}).
    public static func randomId() -> String {
        var g = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &g) }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func isValidId(_ s: String) -> Bool {
        (8...64).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// productium://join?s=<server>&g=<group>&n=<name> (productium-dev:// from a dev build).
    public static func invite(_ g: BoardGroup, scheme: String = "productium") -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "join"
        c.queryItems = [URLQueryItem(name: "s", value: g.server), URLQueryItem(name: "g", value: g.id), URLQueryItem(name: "n", value: g.name)]
        return c.url
    }

    public static func readInvite(_ s: String) -> (server: String, group: String, name: String)? {
        guard let c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme == "productium" || c.scheme == "productium-dev", c.host == "join",
              let server = c.queryItems?.first(where: { $0.name == "s" })?.value, server.hasPrefix("https://"),
              let group = c.queryItems?.first(where: { $0.name == "g" })?.value, isValidId(group) else { return nil }
        let name = c.queryItems?.first(where: { $0.name == "n" })?.value ?? "Friends"
        return (ProductiumServer.current(server), group, String(name.prefix(40)))
    }
}
