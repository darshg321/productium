import Foundation
import ProductiumCore

extension AppModel {
    /// Your row in a group: only the name the group sees (the day itself is sent as the live day).
    private func makeBoardPost() -> BoardPost { BoardPost(name: state.leaderboard.displayName) }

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
        let post = makeBoardPost()
        do {
            try await LeaderboardClient.post(post, to: g)
            state.leaderboard.groups.append(g)
            pendingInvite = nil
            groupPostedAt[g.id] = (post, Date())
            queueGroupActivity()
            log(.lifecycle, "leaderboard_joined", ["group": g.name])
            await refreshLeaderboards(force: true)
            commit(.save)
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
        state.leaderboard.picks.removeAll { $0.group == id }
        state.leaderboard.nudgesSeen[id] = nil
        groupPostedAt[id] = nil
        commit(.save)
    }

    /// Sends your name when it changed (or once a day), then fetches each group's live day, the picks made for you
    /// and the nudges sent to you. Launch, refresh, background refresh, the Group screen.
    func refreshLeaderboards(force: Bool = false) async {
        guard !refreshingLeaderboards, !state.leaderboard.groups.isEmpty, !state.leaderboard.displayName.isEmpty else { return }
        refreshingLeaderboards = true
        defer { refreshingLeaderboards = false }
        for i in state.leaderboard.groups.indices {
            state.leaderboard.groups[i].server = ProductiumServer.current(state.leaderboard.groups[i].server)
        }
        let post = makeBoardPost()
        for g in state.leaderboard.groups where groupIsActive(g.id) {
            let last = groupPostedAt[g.id]
            if force || last?.post != post || Date().timeIntervalSince(last?.at ?? .distantPast) > 86400 {
                do {
                    try await LeaderboardClient.post(post, to: g)
                    groupPostedAt[g.id] = (post, Date())
                } catch {
                    log(.lifecycle, "leaderboard_post_failed", level: .warn, ["group": g.name, "error": "\(error)"])
                }
            }
            if groupIsActive(g.id), let live = try? await LeaderboardClient.activity(g) { noteGroupBoard(live, for: g) }
            if groupIsActive(g.id) { await fetchNudges(g) }
        }
        queueGroupActivity()
        commit(.save)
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

extension AppModel {
    /// A fetched live day: the group's quest, and today's pick for you made a real item that leads the queue
    /// (v2.0 §5.10: stored, not held in memory).
    func noteGroupBoard(_ board: GroupActivityBoard, for g: BoardGroup) {
        let now = Date()
        groupBoards[g.id] = board
        groupQuests[g.id] = GroupQuest.make(board, now: now, calendar: cal)
        noteGame(board, for: g)
        let me = board.members.first { $0.id == g.memberId }
        guard let pick = me.flatMap({ GroupQuest.today($0, now: now, calendar: cal) }) else { return }
        let before = state.leaderboard.picks
        var items = state.items, picks = before
        GroupPicks.adopt(pick, group: g.id, items: &items, stored: &picks, now: now, calendar: cal)
        if picks != before {
            state.items = items
            state.leaderboard.picks = picks
            commit(.replan, log: LogLine(.lifecycle, "group_pick_adopted", ["group": g.name]), toast: "\(pick.byName) picked “\(pick.title)” for you today")
        }
    }

    /// Today's picks for you that are still open.
    func openPicks(now: Date) -> [GroupTask] {
        let day = DayKeys.key(now, cal)
        return state.leaderboard.picks.filter { $0.day == day && !$0.done }
    }

    func pickTask(_ title: String, for member: String, in groupId: String) async -> Bool {
        guard let g = state.leaderboard.groups.first(where: { $0.id == groupId }) else { return false }
        let day = DayKeys.key(Date(), cal)
        do {
            try await LeaderboardClient.pick(title, for: member, day: day, in: g)
            log(.lifecycle, "group_pick", ["group": g.name])
            return true
        } catch LeaderboardClient.Failure.status(409) {
            toast = "Someone already picked their task today."
        } catch {
            toast = "Couldn't send the pick. Try again when you're online."
        }
        return false
    }

    /// Tells the group a pick for you is done (its task was finished).
    func markGroupPickDone(_ groupId: String) async {
        guard let g = state.leaderboard.groups.first(where: { $0.id == groupId }) else { return }
        do {
            try await LeaderboardClient.pickDone(day: DayKeys.key(Date(), cal), done: true, in: g)
            log(.lifecycle, "group_pick_done", ["group": g.name])
        } catch {
            log(.lifecycle, "group_pick_done_failed", level: .warn, ["error": "\(error)"])
        }
    }

    // MARK: Nudges (§5.10)

    /// Sends a member a line. The server allows a few a day per sender.
    func sendNudge(_ text: String, to member: String, in groupId: String) async -> Bool {
        guard let g = state.leaderboard.groups.first(where: { $0.id == groupId }), let line = GroupNudges.clean(text) else { return false }
        do {
            try await LeaderboardClient.nudge(line, to: member, in: g)
            log(.lifecycle, "group_nudge_sent", ["group": g.name])
            toast = "Sent."
            return true
        } catch LeaderboardClient.Failure.status(429) {
            toast = "That's today's \(GroupNudges.perDay) nudges. More tomorrow."
        } catch {
            toast = "Couldn't send it. Try again when you're online."
        }
        return false
    }

    /// New nudges for you become notifications with the sender's name and their line; a muted person's don't.
    func fetchNudges(_ g: BoardGroup) async {
        let after = state.leaderboard.nudgesSeen[g.id] ?? 0
        guard let list = try? await LeaderboardClient.nudges(after: after, in: g), !list.isEmpty else { return }
        for n in GroupNudges.toShow(list, group: g.id, state: state.leaderboard) where state.integrations.notifications {
            NotificationService.groupNudge(from: n.fromName, text: n.text, group: g.name, id: "group.nudge.\(g.id).\(Int(n.at * 1000))")
        }
        GroupNudges.markSeen(list, group: g.id, state: &state.leaderboard)
        log(.lifecycle, "group_nudges", ["group": g.name, "count": "\(list.count)"])
    }

    func isMuted(_ member: String) -> Bool { state.leaderboard.muted.contains(member) }

    func setMuted(_ member: String, _ muted: Bool) {
        if muted { state.leaderboard.muted.insert(member) } else { state.leaderboard.muted.remove(member) }
        commit(.save, log: LogLine(.lifecycle, "group_mute", ["muted": "\(muted)"]))
    }

    /// Days both of you closed, in a row.
    func sharedStreak(with member: GroupActivityBoard.Member) -> Int {
        Streaks.shared(state.ledger.closed, Set(member.activity?.progress.closed ?? []), today: Date(), calendar: cal)
    }
}
