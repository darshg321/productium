import Foundation
import ProductiumCore

// The group: each other's day, picks and nudges through the Productium server (`server/`).

enum LeaderboardClient {
    enum Failure: Error { case status(Int), url }

    private static func request(_ g: BoardGroup, member: Bool, activity: Bool = false, suffix: String = "", method: String,
                                body: Data? = nil, query: String = "") async throws -> Data {
        let path = "/v1/g/\(g.id)" + (member ? "/m/\(g.memberId)" : "") + (activity ? "/activity" : "") + suffix + query
        guard let url = URL(string: ProductiumServer.current(g.server) + path) else { throw Failure.url }
        let r = ServerHTTP.request(url, method: method, auth: member ? .bearer(g.memberKey) : .none, json: body, timeout: 15)
        let (data, code, _) = try await ServerHTTP.send(r)
        guard code == 200 else { throw Failure.status(code) }
        return data
    }

    static func post(_ p: BoardPost, to g: BoardGroup) async throws {
        _ = try await request(g, member: true, method: "PUT", body: try JSONEncoder().encode(p))
    }

    /// The group's live day, or with `at` each member's day that contains that moment (the server keeps two weeks).
    static func activity(_ g: BoardGroup, at: Date? = nil) async throws -> GroupActivityBoard {
        guard ProductiumServer.current(g.server) == ProductiumServer.url else { throw Failure.url }
        let query = at.map { "?at=\(Int($0.timeIntervalSince1970))" } ?? ""
        return try JSONDecoder().decode(GroupActivityBoard.self,
                                        from: try await request(g, member: true, activity: true, method: "GET", query: query))
    }

    static func postActivity(_ post: GroupActivity, to g: BoardGroup) async throws {
        guard ProductiumServer.current(g.server) == ProductiumServer.url else { throw Failure.url }
        _ = try await request(g, member: true, activity: true, method: "PUT", body: try JSONEncoder().encode(post))
    }

    /// v1.8: pick another member's task for a day.
    static func pick(_ title: String, for member: String, day: String, in g: BoardGroup) async throws {
        struct Body: Encodable { let member: String; let day: String; let title: String }
        _ = try await request(g, member: true, suffix: "/pick", method: "PUT",
                              body: try JSONEncoder().encode(Body(member: member, day: day, title: title)))
    }

    static func pickDone(day: String, done: Bool, in g: BoardGroup) async throws {
        struct Body: Encodable { let day: String; let done: Bool }
        _ = try await request(g, member: true, suffix: "/pick", method: "POST", body: try JSONEncoder().encode(Body(day: day, done: done)))
    }

    /// v2.0 §5.10: a line for another member.
    static func nudge(_ text: String, to member: String, in g: BoardGroup) async throws {
        struct Body: Encodable { let to: String; let text: String }
        _ = try await request(g, member: true, suffix: "/nudge", method: "POST", body: try JSONEncoder().encode(Body(to: member, text: text)))
    }

    /// The lines sent to you after `after` (the server's seconds).
    static func nudges(after: Double, in g: BoardGroup) async throws -> [GroupNudge] {
        let data = try await request(g, member: true, suffix: "/nudges", method: "GET", query: "?after=\(after)")
        return try JSONDecoder().decode(GroupNudgeList.self, from: data).nudges
    }

    static func leave(_ g: BoardGroup) async throws {
        _ = try await request(g, member: true, method: "DELETE")
    }
}
