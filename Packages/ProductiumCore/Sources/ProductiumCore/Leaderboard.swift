import Foundation

// Leaderboard: friends compare day scores through the Productium server (`server/`, v1.6.1; a Cloudflare Worker before). Only each day's score
// parts and a display name leave the phone, never entries, tasks or places. A group is a random id; whoever has the
// invite link is in it. Each member writes only their own row (a random key, set on the first write).

/// One day as the board sees it.
public struct BoardDay: Codable, Hashable, Sendable {
    /// "yyyy-MM-dd"
    public var d: String
    public var score: Int
    /// Share of waking time tracked, 0–100.
    public var tracked: Int
    /// Focus-weighted productive minutes.
    public var work: Int
    public var met: Int
    public var missed: Int
    /// Minutes scrolling.
    public var scroll: Int

    public init(d: String, score: Int, tracked: Int, work: Int, met: Int, missed: Int, scroll: Int) {
        self.d = d; self.score = score; self.tracked = tracked; self.work = work; self.met = met; self.missed = missed; self.scroll = scroll
    }

    public init(day: String, _ s: DayScore) {
        self.init(d: day, score: s.score,
                  tracked: s.wakingMinutes == 0 ? 0 : Int((100 * Double(s.wakingMinutes - s.untrackedMinutes) / Double(s.wakingMinutes)).rounded()),
                  work: s.workMinutes, met: s.deadlinesMet, missed: s.deadlinesDue - s.deadlinesMet, scroll: s.scrollingMinutes)
    }
}

/// What a phone sends: its last days and its own usual score (so "vs usual" is fair across different timetables).
public struct BoardPost: Codable, Hashable, Sendable {
    public var name: String
    public var usual: Int?
    public var days: [BoardDay]
    public init(name: String, usual: Int?, days: [BoardDay]) { self.name = name; self.usual = usual; self.days = days }
}

public struct BoardMember: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var usual: Int?
    public var days: [BoardDay]
    /// When they last posted (ms since 1970, the server's clock).
    public var at: Double?
    public init(id: String, name: String, usual: Int?, days: [BoardDay], at: Double? = nil) {
        self.id = id; self.name = name; self.usual = usual; self.days = days; self.at = at
    }
}

public struct Board: Codable, Hashable, Sendable {
    public var members: [BoardMember]
    public init(members: [BoardMember]) { self.members = members }
}

/// A group you're in, with your own member id and write key for it.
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
    /// The last board fetched per group (shown offline).
    public var boards: [String: Board] = [:]
    /// What was last sent per group, so an unchanged day isn't sent again.
    public var lastPost: [String: BoardPost] = [:]
    public var lastPostAt: [String: Date] = [:]
    public init() {}
}

public enum Leaderboard {
    /// Your own row is always your current numbers (the server's list can lag a write, and a post
    /// can fail offline).
    public static func withYou(_ board: Board, you: String, post: BoardPost?) -> Board {
        guard let post else { return board }
        var b = board
        let at = b.members.first { $0.id == you }?.at
        b.members.removeAll { $0.id == you }
        b.members.append(BoardMember(id: you, name: post.name, usual: post.usual, days: post.days, at: at))
        return b
    }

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

    // MARK: What to send

    /// Your last `days` days and your usual (the median score of the 4 weeks before them, when there are 7+ such days).
    public static func post(name: String, today: Date, days: Int = 7, calendar cal: Calendar, score: (Date) -> DayScore?) -> BoardPost {
        let start = cal.startOfDay(for: today)
        let recent: [BoardDay] = (0..<days).reversed().compactMap { i in
            guard let d = cal.date(byAdding: .day, value: -i, to: start), let s = score(d), s.wakingMinutes > 0 else { return nil }
            return BoardDay(day: DayKeys.key(d, cal), s)
        }
        let before = (days..<(days + 28)).compactMap { i -> Int? in
            guard let d = cal.date(byAdding: .day, value: -i, to: start), let s = score(d), s.wakingMinutes > 0 else { return nil }
            return s.score
        }.sorted()
        return BoardPost(name: String(name.prefix(40)), usual: before.count >= 7 ? before[before.count / 2] : nil, days: recent)
    }
}
