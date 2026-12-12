import Foundation
import UIKit
import ProductiumCore

extension AppModel {
    func nowState(now: Date = Date()) -> NowState? {
        let buttons = startButtons(now: now)
        var input = NowInput(now: now, calendar: cal, entries: state.entries, plan: state.plan, items: state.items,
                             book: state.dayRules, tree: state.categories, question: state.inference.pending.first { $0.isToday(now, cal) },
                             tiles: buttons.top, prompts: state.prefs.prompts, goalLine: goalLine(for: running),
                             paused: state.paused, resumedEnds: resumedEnds,
                             schoolDay: isSchoolDay(now), lastMood: state.moods.map(\.at).max())
        input.startRow = buttons.row
        input.homeArrivals = state.homeArrivals(in: Days.dayInterval(now, cal))
        return NowActivity.make(input)
    }

    /// After every replan, intent and button press (each keeps it alive), and when the app goes to the background (B2).
    func syncNowActivity(retryVisibility: Bool = true) {
        guard !Persistence.blocked else { return }
        let foreground = UIApplication.shared.applicationState == .active
        RunningActivity.sync(nowState(), rings: rings(Date()), busy: aiWorking, foreground: foreground,
                            retryVisibility: retryVisibility)
        checkRings()
    }

    /// A Now activity button (`NowActionIntent`), run in the app's process.
    func nowAction(_ action: String) {
        log(.intent, "now_action", ["action": String(action.prefix(60))])
        guard let a = NowAction(action) else {
            syncNowActivity()
            return
        }
        switch a.verb {
        case .stop:
            stopRunning(source: "live activity")
        case .mood:
            if let m = Int(a.argument), (1...5).contains(m) { logMood(m, energy: nil, note: nil) }
        case .pause:
            pauseRunning(source: "live activity")
        case .resume:
            resumePaused(source: "live activity")
        case .start:
            start(title: a.argument, source: "live activity")
        case .answer:
            if let answer = a.answer, let q = state.inference.pending.first(where: { $0.id == answer.questionId }) {
                if answer.text.plainKey == "somethingelse" { deepLink = "productium://question"; return }
                resolveQuestion(q, answer.text)
                replan()
            }
        case .yes, .no:
            if let d = dayEntries(Date()).first(where: { $0.ref == a.argument }) { keepOrDelete(d, keep: a.verb == .yes) }
        case .task:
            if let id = UUID(uuidString: a.argument), let item = state.items.first(where: { $0.id == id && $0.isOpen }) { startTask(item) }
        case .done:
            if let id = UUID(uuidString: a.argument) { complete(id) }
        }
        syncNowActivity()
    }

    /// Yes / No on a "Still at ...?" or automatic-log card.
    private func keepOrDelete(_ d: DayEntry, keep: Bool) {
        if keep { confirm(d) } else { reject(d) }
        guard d.entry.source == .sensor else { return }
        if keep {
            log(.sensor, "auto_kept", ["title": d.title, "minutes": "\(d.minutes)"])
        } else {
            // v1.8: deleting an automatic log stays deleted (a rejection) and can be undone from Today.
            log(.sensor, "auto_deleted", ["title": d.title, "minutes": "\(d.minutes)"])
            toast = "Deleted \(d.title)"
            toastAction = { [weak self] in self?.unreject(d.ref) }
        }
    }
}
