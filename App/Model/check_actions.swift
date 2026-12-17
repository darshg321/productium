import Foundation
import ProductiumCore

// v2.1 §11.1: the daily reality check. Its minute is fixed for the day; it's sent with autopilot's guess and two
// other likely answers, and the answer is compared with what autopilot had for that minute.

extension AppModel {
    /// Today's check: made once a day, then sent unless it's already answered, gone by, or a work session runs near it.
    func realityCheckNudge(now: Date) -> PlannedNudge? {
        let key = DayKeys.key(now, cal)
        if !state.checks.contains(where: { $0.day == key }),
           let at = RealityChecks.time(on: now, plan: state.plan, entries: state.entries, book: state.dayRules, tree: state.categories,
                                       schoolDay: isSchoolDay(now), calendar: cal) {
            state.checks.append(RealityCheck(day: key, at: at))
        }
        guard let i = state.checks.lastIndex(where: { $0.day == key }), state.checks[i].answer == nil, state.checks[i].at > now else { return nil }
        if let r = running, NudgePlanner.isWorking(r, tree: state.categories), state.checks[i].at.timeIntervalSince(now) < 3600 { return nil }
        let at = state.checks[i].at
        let guess = RealityChecks.autopilot(at: at, entries: state.entries, book: state.dayRules, tree: state.categories, now: now, calendar: cal)
        let choices = RealityChecks.choices(guess: guess?.title, likely: startButtons(now: at).top.map(\.title))
        if state.checks[i].choices != choices { state.checks[i].choices = choices }
        NotificationService.checkChoices = choices
        return RealityChecks.nudge(state.checks[i], choices: choices)
    }

    /// The check that has fired today and isn't answered yet.
    var openCheck: RealityCheck? {
        let now = Date()
        return state.checks.last { $0.answer == nil && $0.at <= now && cal.isDate($0.at, inSameDayAs: now) }
    }

    /// What you said: right, it's noted; otherwise what you said is logged from the check's minute.
    func answerCheck(_ answer: String) {
        let now = Date()
        guard let i = state.checks.lastIndex(where: { $0.answer == nil && $0.at <= now.addingTimeInterval(60) && cal.isDate($0.at, inSameDayAs: now) })
        else { return }
        let at = state.checks[i].at
        let had = RealityChecks.autopilot(at: at, entries: state.entries, book: state.dayRules, tree: state.categories, now: now, calendar: cal)
        state.checks[i].autopilot = had?.title
        state.checks[i].source = had?.source.rawValue
        state.checks[i].answer = answer
        state.checks[i].answeredAt = now
        let c = state.checks[i]
        log(.log, "reality_check", ["answer": answer, "autopilot": had?.title ?? "", "source": had?.source.rawValue ?? "", "late": "\(c.late)"])
        if c.right == true {
            commit(.save)
            toast = "Autopilot had it right" + (c.late ? " (answered late)" : "")
        } else {
            start(title: answer, at: at, source: "check")
            toast = "Logged \(answer) from \(TimeText.clock(at, cal)). Autopilot learns from it."
        }
    }
}
