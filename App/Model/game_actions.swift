import Foundation
import ProductiumCore

// v2.1 §6.3–6.4, §11.3–11.4: quests, sleep nights, commitments, the friend quest and studying together.

extension AppModel {
    var quests: [QuestStatus] {
        let now = Date()
        return DailyQuests.make(state: state, now: now, calendar: cal).map { DailyQuests.status($0, state: state, now: now, calendar: cal) }
    }

    var sleepStreak: Int { SleepGame.streak(state.ledger, now: Date(), calendar: cal) }
    var sleepTarget: Date? { SleepGame.target(plan: state.plan, now: Date()) }
    var season: SeasonRecap? {
        let now = Date()
        return Seasons.current(state.prefs.terms ?? [], now: now).map { Seasons.recap(state: state, term: $0, now: now, calendar: cal) }
    }

    /// After each replan (from `updateLevels`): nights on target, the day's quests and your commitments.
    func updateGame(now: Date) {
        for morning in SleepGame.settle(&state.ledger, bedtimes: state.plannedBedtimes, entries: state.entries, health: state.health,
                                        need: state.prefs.sleepNeedMinutes, tree: state.categories, now: now, calendar: cal) {
            let nights = state.ledger.sleepLit.count
            log(.log, "sleep_on_target", ["morning": morning, "nights": "\(nights)"])
            present(LevelMoment(title: SleepGame.milestones.contains(nights) ? "Sleep: \(nights) nights on target" : "Slept on target",
                                detail: "Sleep +\(SleepGame.nightXP) · \(sleepStreak) in a row", at: now))
        }
        let statuses = quests
        for s in statuses where s.done {
            if let b = Levels.award(.quest, on: now, key: s.quest.id, ledger: &state.ledger, calendar: cal) {
                toast = "Quest done: \(s.quest.title) · \(b.line)"
            }
        }
        if statuses.count == DailyQuests.count, statuses.allSatisfy(\.done),
           let b = Levels.award(.quests, on: now, ledger: &state.ledger, calendar: cal) {
            present(LevelMoment(title: "All three quests done", detail: b.line, at: now))
        }
        var cs = state.commitments
        let kept = GroupCommitment.settle(&cs, ledger: state.ledger, now: now, calendar: cal)
        if cs != state.commitments { state.commitments = cs }
        if let c = kept.first { toast = "Kept: \(c.text)" }
    }

    func addCommitment(_ text: String, minutes: Int, goalId: UUID?, due: Date) {
        state.commitments.append(GroupCommitment(text: text, minutes: minutes, goalId: goalId, made: Date(), due: due))
        commit(.save, log: LogLine(.log, "commitment", ["minutes": "\(minutes)"]))
        queueGroupActivity()
    }

    /// A group's board arrived: the friend quest, and a small bonus for each friend you worked alongside today.
    func noteGame(_ board: GroupActivityBoard, for g: BoardGroup) {
        let now = Date()
        let quest = FriendQuests.make(board, me: g.memberId, myMinutes: FriendQuests.weekMinutes(state.ledger, now: now, calendar: cal),
                                      now: now, calendar: cal)
        friendQuests[g.id] = quest
        var changed = false
        let week = cal.component(.weekOfYear, from: now)
        if let quest, quest.done, let b = Levels.award(.friendQuest, on: now, key: "\(g.id)|\(week)", ledger: &state.ledger, calendar: cal) {
            toast = "Friend quest done with \(quest.partnerName) · \(b.line)"
            changed = true
        }
        let today = Days.dayInterval(now, cal)
        let mine = state.entries.filter { e in
            (e.taskId != nil || state.categories.group(e.category) == .productive) && e.start < today.end && (e.end ?? now) > today.start
        }
        for m in board.members where m.id != g.memberId {
            guard let a = m.activity else { continue }
            let theirs = (a.schedule + [a.current].compactMap { $0 }).filter { state.categories.resolve($0.category)?.group == .productive }
            guard FriendQuests.together(mine: mine, theirs: theirs, now: now) >= 25,
                  let b = Levels.award(.together, on: now, key: m.id, ledger: &state.ledger, calendar: cal) else { continue }
            toast = "Studied together with \(m.name) · \(b.line)"
            changed = true
        }
        if changed { commit(.save) }
    }

    /// Join a friend who's studying now: the same kind of session for you.
    func join(_ member: GroupActivityBoard.Member) {
        guard let current = member.activity?.current else { return }
        let title = state.categories.resolve(current.category).map { state.categories.pathText($0.id).split(separator: "›").last.map {
            $0.trimmingCharacters(in: .whitespaces) } ?? current.category } ?? "Studying"
        start(title: title, source: "join")
        toast = "Studying alongside \(member.name)"
    }
}

extension AppModel {
    func setTerms(_ terms: [Term]) {
        state.prefs.terms = terms.sorted { $0.start < $1.start }
        commit(.save, log: LogLine(.log, "terms", ["count": "\(terms.count)"]))
    }
}

extension AppModel {
    func setShareSleep(_ on: Bool) {
        state.prefs.shareSleep = on
        commit(.save, log: LogLine(.log, "share_sleep", ["on": "\(on)"]))
        queueGroupActivity()
    }
}
