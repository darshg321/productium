import Foundation

extension InsightInput {
    /// The insight pass's input: the saved state, plus what the app computes (days, routines, summary, metrics, goals).
    public static func make(state: AppState, trigger: InsightTrigger, question: String?, aboutMe: AboutMe, routines: [Routine],
                            deferrals: [Deferral], days: [DayRecord], summary: PeriodSummary?, metrics: String?,
                            goals: [String], now: Date, calendar cal: Calendar) -> InsightInput {
        let convos = state.archive.conversations.suffix(5).compactMap(\.title)
            + state.conversation.turns.suffix(5).map { String($0.text.prefix(120)) }
        var x = InsightInput(now: now, calendar: cal, trigger: trigger, question: question, aboutMe: aboutMe,
                             beliefs: state.beliefs, routines: routines, deferrals: deferrals, days: days,
                             summary: summary, policy: state.policy, feedback: state.changes.feedback,
                             changes: state.changes.changeSummary(now: now), conversations: convos, items: state.items,
                             plan: state.plan, moods: state.moods, learned: state.learned,
                             dayRules: state.dayRules, metrics: metrics)

        x.patterns = PatternFinder.find(entries: state.entries, tree: state.categories, now: now, book: state.dayRules,
                                        calendar: cal)
        x.entries = state.entries
        x.trackRecord = state.taskHistory.summary()
        x.goals = goals
        x.goalList = Levels.skillGoals(state.goals)
        x.reflections = state.ledger.reflections.sorted { $0.key < $1.key }.compactMap { r in r.value.note.map { "\(r.key): \($0.prefix(160))" } }
        x.focus = TimeLog.focusStats(state.entries, in: DateInterval(start: now.addingTimeInterval(-14 * 86400), end: now), calendar: cal)
            .line(days: 14)
        x.answers = state.inference.answers.suffix(8).map { "\($0.answer) (\($0.kind.rawValue), \($0.at.formatted(.dateTime.weekday(.abbreviated))))" }
        return x
    }
}
