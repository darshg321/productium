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
        let foreground = UIApplication.shared.applicationState == .active
        RunningActivity.sync(nowState(), rings: rings(Date()), busy: aiWorking, foreground: foreground,
                            retryVisibility: retryVisibility)
        checkRings()
    }

    /// A Now activity button (`NowActionIntent`), run in the app's process.
    func nowAction(_ action: String) {
        log(.intent, "now_action", ["action": String(action.prefix(60))])
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "stop":
            stopRunning(source: "live activity")
        case "mood":
            if let m = Int(arg), (1...5).contains(m) { logMood(m, energy: nil, note: nil) }
        case "pause":
            pauseRunning(source: "live activity")
        case "resume":
            resumePaused(source: "live activity")
        case "start":
            start(title: arg, source: "live activity")
        case "answer":
            let bits = arg.split(separator: ":", maxSplits: 1).map(String.init)
            if bits.count == 2, let q = state.inference.pending.first(where: { $0.id == bits[0] }) {
                if String(bits[1]).plainKey == "somethingelse" { deepLink = "productium://question"; return }
                resolveQuestion(q, String(bits[1]))
                replan()
            }
        case "yes", "no":
            if let d = dayEntries(Date()).first(where: { $0.ref == arg }) {
                if parts[0] == "yes" { confirm(d) } else { reject(d) }
                if parts[0] == "yes", d.entry.source == .sensor { log(.sensor, "auto_kept", ["title": d.title, "minutes": "\(d.minutes)"]) }
                // v1.8: deleting an automatic log stays deleted (a rejection) and can be undone from Today.
                if parts[0] == "no", d.entry.source == .sensor {
                    log(.sensor, "auto_deleted", ["title": d.title, "minutes": "\(d.minutes)"])
                    toast = "Deleted \(d.title)"
                    toastAction = { [weak self] in self?.unreject(d.ref) }
                }
            }
        case "task":
            if let id = UUID(uuidString: arg), let item = state.items.first(where: { $0.id == id && $0.isOpen }) { startTask(item) }
        case "done":
            if let id = UUID(uuidString: arg) { complete(id) }
        default:
            break
        }
        syncNowActivity()
    }
}
