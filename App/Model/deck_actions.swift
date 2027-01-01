import Foundation
import ProductiumCore

// v2.1 §2.5: the evening deck (it replaces Close the Day's form). Every draft of the day is a card: right = it's
// right, left = fix (three answers + Other), up = not sure. Then mood, anything else, and the day is confirmed,
// which lights the streak. What's left unanswered becomes its guess at midnight.

enum DeckAnswer: Equatable {
    case right
    case fix(GapGuess)
    case other(String)
    /// An inference's own answer ("Sick", "No school today").
    case reply(String)
    case notSure
}

extension AppModel {
    func deckInput(_ day: Date, now: Date) -> EveningDeck.Input {
        let visits = state.visits, book = state.placeBook
        return EveningDeck.Input(day: day, entries: state.entries, book: state.dayRules, tree: state.categories, rules: state.categoryRules,
                                 waiting: state.inference.pending,
                                 place: { r in visits.first { $0.arrival < r.end && ($0.departure ?? .distantFuture) > r.start }.flatMap { book.place(for: $0)?.id } },
                                 now: now, calendar: cal)
    }

    /// Today's drafts, oldest first.
    func deckCards(now: Date = Date()) -> [DeckCard] {
        memo("deck", now: now) { EveningDeck.cards(deckInput(now, now: now)) }
    }

    func answer(_ card: DeckCard, _ a: DeckAnswer) {
        let now = Date()
        switch card.kind {
        case .sensed(let ref):
            guard let d = dayEntries(card.start).first(where: { $0.ref == ref }) else { return }
            switch a {
            case .right:
                state.categoryRules.learn(d.title, d.category, byYou: true, at: now)
                confirm(d)
            case .fix(let g): relabel(d, title: g.title, category: g.category)
            case .other(let text): relabel(d, title: text, category: category(for: text))
            case .reply, .notSure:
                reject(d)
                leaveUnlabelled(card.interval)
            }
        case .gap:
            switch a {
            case .right:
                if let t = card.title { labelGap([GapPiece(start: card.start, end: card.end, title: t, category: card.category)]) }
                else { leaveUnlabelled(card.interval) }
            case .fix(let g): labelGap([GapPiece(start: card.start, end: card.end, title: g.title, category: g.category)])
            case .other(let text): labelGap(typedPieces(text, in: card.interval))
            case .reply, .notSure: leaveUnlabelled(card.interval)
            }
        case .inference(let id):
            guard let q = state.inference.pending.first(where: { $0.id == id }) else { return }
            switch a {
            case .right: resolveQuestion(q, q.answers.first ?? "Yes")
            case .reply(let r): resolveQuestion(q, r)
            case .fix(let g):
                resolveQuestion(q, "No")
                labelGap([GapPiece(start: card.start, end: card.end, title: g.title, category: g.category)])
            case .other(let text):
                resolveQuestion(q, "No")
                labelGap(typedPieces(text, in: card.interval))
            case .notSure: dismissQuestion(q)
            }
        }
        log(.log, "deck_answer", ["kind": "\(card.kind)", "answer": "\(a)"])
        Haptics.tap()
    }

    private func category(for title: String) -> CategoryID {
        state.quickStarts.button(for: title)?.category
            ?? state.categoryRules.category(for: title, tree: state.categories, scrollingApps: state.scrollingApps)
    }

    /// A fixed draft: yours now, and when only its category changed, a rule so it's filed right next time (§2.1).
    private func relabel(_ d: DayEntry, title: String, category: CategoryID) {
        guard let i = state.entries.firstIndex(where: { $0.id == d.entry.id }) else { return }
        let was = state.entries[i]
        state.entries[i].title = title
        state.entries[i].category = category
        state.entries[i].filedByYou = true
        state.entries[i].marks[d.occurrence ?? DayKeys.key(d.start, cal)] = .confirmed
        if ActivityIdentity.key(was.title) == ActivityIdentity.key(title) {
            state.categoryRules.correct(title, from: was.category, to: category, at: Date())
        }
        afterLogChange()
        commit(.replan, log: LogLine(.log, "deck_fix", ["from": was.title, "to": title, "category": category]))
    }

    /// The deck's last step: what's still a gap becomes its guess, anything said goes to the Box, and the day is
    /// confirmed (the streak's flame).
    func confirmDay(note: String) {
        let now = Date()
        var entries = state.entries
        let guessed = EveningDeck.guessGaps(deckInput(now, now: now), entries: &entries)
        if guessed > 0 { state.entries = entries; afterLogChange() }
        let said = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !said.isEmpty { Task { _ = await submit(said, context: "Anything else today?") } }
        closeDay(mood: nil, energy: nil, note: nil)
    }

    /// After midnight, yesterday's unanswered gaps become their guess (once).
    func guessYesterday(now: Date) {
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: now) else { return }
        let key = DayKeys.key(yesterday, cal)
        guard LocalStore.defaults.string(forKey: LocalStore.Key.deckGuessed) != key else { return }
        LocalStore.defaults.set(key, forKey: LocalStore.Key.deckGuessed)
        var entries = state.entries
        let n = EveningDeck.guessGaps(deckInput(yesterday, now: now), entries: &entries)
        guard n > 0 else { return }
        state.entries = entries
        afterLogChange()
        log(.log, "deck_guessed", ["day": key, "gaps": "\(n)"])
    }
}

extension AppModel {
    /// v2.1 §3: posts today's context for the laptop, then applies what it tracked since the last pull.
    func syncDesk() async {
        guard let client = DeskClient() else { return }
        let now = Date()
        try? await client.post(DeskDay.make(entries: state.entries, plan: state.plan, items: state.items, book: state.dayRules,
                                            tree: state.categories, schoolDay: isSchoolDay(now), ledger: state.ledger, xpGoal: goalToday,
                                            standing: standing(now: now), now: now, calendar: cal))
        if let answers = try? await client.details(after: LocalStore.defaults.integer(forKey: LocalStore.Key.detailsCursor)) {
            LocalStore.defaults.set(answers.cursor, forKey: LocalStore.Key.detailsCursor)
            for a in answers.answers { if let id = UUID(uuidString: a.taskId) { setDetails(a.details, for: id) } }
        }
        if let laptops = try? await WhiteboardClient()?.devices().filter(\.isLaptop) {
            LocalStore.defaults.set(laptops.compactMap(\.seen).max(), forKey: LocalStore.Key.laptopSeen)
        }
        let cursor = LocalStore.defaults.integer(forKey: LocalStore.Key.deskCursor)
        guard let list = try? await client.cards(after: cursor) else { return }
        LocalStore.defaults.set(list.cursor, forKey: LocalStore.Key.deskCursor)
        var entries = state.entries
        let n = DeskCards.apply(list.cards, entries: &entries, tree: state.categories, rules: state.categoryRules, items: state.items,
                                now: Date())
        guard n > 0 else { return }
        state.entries = entries
        afterLogChange()
        commit(.replan, log: LogLine(.sensor, "desk_cards", ["cards": "\(n)"]))
    }
}

extension AppModel {
    /// v2.1 §4.3: a task's details (from the Board or the task screen): kept on it, its estimate redone, the plan too.
    func setDetails(_ d: TaskDetails, for id: UUID) {
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        var item = state.items[i]
        let line = TaskDetailEstimates.apply(d, to: &item, history: state.taskHistory)
        state.items[i] = item
        commit(.replan, log: LogLine(.log, "task_details", ["task": item.title, "kind": d.kind.rawValue, "estimate": line ?? "unchanged"]),
               toast: line.map { "\(item.title): \($0)" })
    }

    /// Today's one mention: tasks the queue starts by tomorrow that still need details.
    func tasksNeedingDetails(now: Date) -> [WorkItem] {
        TaskDetailEstimates.missing(items: state.items, plan: state.plan, now: now, calendar: cal)
    }
}
