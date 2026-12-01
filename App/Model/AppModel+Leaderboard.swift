import Foundation
import ProductiumCore

// Leaderboard: day scores shared with friends through the Productium server (`server/`).

enum LeaderboardClient {
    enum Failure: Error { case status(Int), url }

    private static func request(_ g: BoardGroup, member: Bool, activity: Bool = false, method: String, body: Data? = nil,
                                query: String = "") async throws -> Data {
        let path = "/v1/g/\(g.id)" + (member ? "/m/\(g.memberId)" : "") + (activity ? "/activity" : "") + query
        guard let url = URL(string: ProductiumServer.current(g.server) + path) else { throw Failure.url }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.httpMethod = method
        if member { r.setValue("Bearer \(g.memberKey)", forHTTPHeaderField: "Authorization") }
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.status(code) }
        return data
    }

    static func board(_ g: BoardGroup) async throws -> Board {
        try JSONDecoder().decode(Board.self, from: try await request(g, member: false, method: "GET"))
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

    static func leave(_ g: BoardGroup) async throws {
        _ = try await request(g, member: true, method: "DELETE")
    }
}

extension AppModel {
    private func makeBoardPost() async -> BoardPost {
        let snapshot = state, cal = cal, now = Date()
        return await Task.detached(priority: .utility) {
            let first = cal.startOfDay(for: snapshot.trackingSince ?? now)
            return Leaderboard.post(name: snapshot.leaderboard.displayName, today: now, calendar: cal) { day in
                guard day >= first else { return nil }
                return DayScore.make(day, state: snapshot, now: now, calendar: cal)
            }
        }.value
    }

    /// A new group on the default server; you're its first member.
    func createLeaderboard(named name: String) async -> BoardGroup? {
        let g = BoardGroup(id: Leaderboard.randomId(), name: String(name.prefix(40)), server: ProductiumServer.url,
                           memberId: Leaderboard.randomId(), memberKey: Leaderboard.randomId(), joinedAt: Date())
        return await add(g) ? g : nil
    }

    /// productium://join?s=…&g=…&n=… (from a link or pasted).
    @discardableResult
    func joinLeaderboard(_ link: String) async -> Bool {
        guard let i = Leaderboard.readInvite(link) else { toast = "That isn't a Productium invite link."; return false }
        guard i.server == ProductiumServer.url else { toast = "That invite uses an unsupported server."; return false }
        guard !state.leaderboard.displayName.isEmpty else { pendingInvite = link; return false }
        if state.leaderboard.groups.contains(where: { $0.id == i.group }) {
            pendingInvite = nil
            toast = "You're already in \(i.name)."
            return true
        }
        let g = BoardGroup(id: i.group, name: i.name, server: i.server, memberId: Leaderboard.randomId(),
                           memberKey: Leaderboard.randomId(), joinedAt: Date())
        return await add(g)
    }

    private func add(_ g: BoardGroup) async -> Bool {
        let post = await makeBoardPost()
        do {
            try await LeaderboardClient.post(post, to: g)
            state.leaderboard.groups.append(g)
            pendingInvite = nil
            state.leaderboard.lastPost[g.id] = post
            state.leaderboard.lastPostAt[g.id] = Date()
            queueGroupActivity()
            log(.lifecycle, "leaderboard_joined", ["group": g.name])
            await refreshLeaderboards(force: true)
            save()
            return true
        } catch {
            log(.lifecycle, "leaderboard_join_failed", level: .warn, ["error": "\(error)"])
            toast = "Couldn't reach the leaderboard. Try again in a minute."
            return false
        }
    }

    func leaveLeaderboard(_ id: String) async {
        guard leavingGroup == nil, let g = state.leaderboard.groups.first(where: { $0.id == id }) else { return }
        leavingGroup = id
        defer { leavingGroup = nil }
        do { try await LeaderboardClient.leave(g) }
        catch {
            toast = "Couldn't leave \(g.name). Try again when you're online."
            return
        }
        state.leaderboard.groups.removeAll { $0.id == id }
        state.leaderboard.boards[id] = nil
        state.leaderboard.lastPost[id] = nil
        state.leaderboard.lastPostAt[id] = nil
        save()
    }

    /// Sends your days when they changed (at most every 15 min) and fetches each board. Launch, refresh, Review.
    func refreshLeaderboards(force: Bool = false) async {
        guard !refreshingLeaderboards, !state.leaderboard.groups.isEmpty, !state.leaderboard.displayName.isEmpty else { return }
        refreshingLeaderboards = true
        defer { refreshingLeaderboards = false }
        for i in state.leaderboard.groups.indices {
            state.leaderboard.groups[i].server = ProductiumServer.current(state.leaderboard.groups[i].server)
        }
        let post = await makeBoardPost()
        for g in state.leaderboard.groups where groupIsActive(g.id) {
            let age = Date().timeIntervalSince(state.leaderboard.lastPostAt[g.id] ?? .distantPast)
            let due = force || age > 15 * 60
            if due, state.leaderboard.lastPost[g.id] != post || age > 86400 {
                do {
                    try await LeaderboardClient.post(post, to: g)
                    guard groupIsActive(g.id) else { continue }
                    state.leaderboard.lastPost[g.id] = post
                    state.leaderboard.lastPostAt[g.id] = Date()
                } catch {
                    log(.lifecycle, "leaderboard_post_failed", level: .warn, ["group": g.name, "error": "\(error)"])
                }
            }
            let fetched = (try? await LeaderboardClient.board(g)) ?? state.leaderboard.boards[g.id] ?? Board(members: [])
            if groupIsActive(g.id) {
                state.leaderboard.boards[g.id] = Leaderboard.withYou(fetched, you: g.memberId, post: post)
            }
        }
        queueGroupActivity()
        save()
    }

    private func groupIsActive(_ id: String) -> Bool {
        leavingGroup != id && state.leaderboard.groups.contains { $0.id == id }
    }

    func queueGroupActivity() {
        guard state.leaderboard.groups.contains(where: { ProductiumServer.current($0.server) == ProductiumServer.url }) else { return }
        groupActivityPending = true
        guard groupActivityTask == nil else { return }
        groupActivityTask = Task {
            defer { groupActivityTask = nil }
            while groupActivityPending, !Task.isCancelled {
                let wait = 31 - Date().timeIntervalSince(groupActivitySentAt)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                groupActivityPending = false
                let groups = state.leaderboard.groups.filter { groupIsActive($0.id) && ProductiumServer.current($0.server) == ProductiumServer.url }
                guard !groups.isEmpty else { continue }
                let snapshot = state, cal = cal
                let post = await Task.detached(priority: .utility) {
                    GroupActivity.make(state: snapshot, now: Date(), calendar: cal)
                }.value
                for group in groups where groupIsActive(group.id) {
                    try? await LeaderboardClient.postActivity(post, to: group)
                }
                groupActivitySentAt = Date()
            }
        }
    }
}
