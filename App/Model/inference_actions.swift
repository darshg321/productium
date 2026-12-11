import Foundation
import SwiftUI
import UIKit
import ProductiumCore

extension AppModel {
    // MARK: Inferences (N)

    func signals(now: Date, forceSensors: Bool) async -> [Signal] {
        let since = now.addingTimeInterval(-2 * 86400)
        if state.integrations.motion && (forceSensors || now.timeIntervalSince(inferenceSteps.at) >= 900) {
            inferenceSteps.at = now
            var steps: [StepBucket] = []
            for s in state.motion where s.end > since && (s.kind == .walking || s.kind == .running) && s.minutes >= 8 {
                if let n = await MotionService.shared.steps(from: s.start, to: s.end) {
                    steps.append(StepBucket(start: s.start, end: s.end, steps: n))
                }
            }
            inferenceSteps.values = steps
        }
        let plugs = (LocalStore.defaults.array(forKey: LocalStore.Key.chargingTimes) as? [Double] ?? [])
            .map { (Date(timeIntervalSince1970: $0), true) }.filter { $0.0 > since }
        if state.integrations.health && UIApplication.shared.isProtectedDataAvailable
            && (forceSensors || now.timeIntervalSince(inferenceWorkouts.at) >= 900) {
            inferenceWorkouts.at = now
            inferenceWorkouts.values = await HealthService.shared.workouts(since: since)
        }
        let workouts = state.integrations.health ? inferenceWorkouts.values : []
        let steps = state.integrations.motion ? inferenceSteps.values : []
        let visits = LocationTrace.bounded(state.trace.visits, points: state.trace.points, book: state.placeBook, now: now)
        return Signals.make(visits: visits.filter { ($0.departure ?? now) > since.addingTimeInterval(-12 * 86400) },
                            book: state.placeBook, motion: state.motion.filter { $0.end > since }, steps: steps,
                            pickups: phoneUse.filter { $0 > since }, charger: plugs, alarms: state.inference.alarmStops,
                            workouts: workouts, nights: state.health.suffix(3))
    }

    /// N: run the detectors; sure ones log themselves (as sensor time you can fix), fairly sure ones become the one
    /// question, guesses are left as hints.
    func runInferences(forceSensors: Bool = false) async {
        let now = Date()
        let sig = await signals(now: now, forceSensors: forceSensors)
        let input = InferenceInput(now: now, calendar: cal, signals: sig, entries: state.entries, tree: state.categories,
                                   book: state.placeBook, dayRules: state.dayRules, learner: state.inference.learner,
                                   done: Set(state.inference.done.keys))
        // v1.8: while automatic logs are kept less than 95% of the time, sure inferences are asked, not logged.
        let audit = AutoLogAudit.make(state.entries, since: now.addingTimeInterval(-30 * 86400))
        let trusted = (audit.precision ?? 1) >= AutoLogAudit.target
        let found = InferenceEngine.run(input)
        for i in found where i.band == .auto && trusted { applyInference(i, answer: nil) }
        let asks = found.filter { $0.band == .ask || ($0.band == .auto && !trusted && $0.question != nil) }
        let today = asks.filter { $0.isToday(now, cal) }
        let older = asks.filter { !$0.isToday(now, cal) }
        let pending = [InferenceAnswers.next(today), InferenceAnswers.next(older)].compactMap { $0 }
        let previous = Set(state.inference.pending.map(\.id))
        state.inference.pending = pending
        for q in pending where !previous.contains(q.id) {
            log(.sensor, "question", ["kind": q.kind.rawValue, "evidence": q.evidence.joined(separator: "; ")])
        }
        if !found.isEmpty { log(.sensor, "inferences", ["auto": "\(found.filter { $0.band == .auto }.count)", "ask": "\(found.filter { $0.band == .ask }.count)",
                                                       "hint": "\(found.filter { $0.band == .hint }.count)"]) }
    }

    /// Logs a sure inference as `sensor` time (adds become sensor entries; skips and changes go through the box).
    func applyInference(_ i: Inference, answer: String?) {
        state.inference.done[i.id] = Date()
        let ops = answer.map { InferenceAnswers.ops(for: $0, i, calendar: cal) } ?? i.proposal
        var rest: [BoxOp] = []
        for (k, op) in ops.enumerated() {
            if answer == nil, op.noun == .entry, op.verb == .add, let title = op.fields.title,
               let s = op.fields.start.flatMap({ AIMapper.parseDate($0, timeZone: cal.timeZone) }),
               let e = op.fields.end.flatMap({ AIMapper.parseDate($0, timeZone: cal.timeZone) }) {
                var tree = state.categories
                let cat = TimeQueryEngine.categoryId(op.fields.category ?? "", tree)
                    ?? addPath(op.fields.category ?? CategoryTree.other, &tree)
                state.categories = tree
                guard e.timeIntervalSince(s) >= TimeLog.mistapSeconds else { continue }
                let id = Entry.sensorId("inference|\(i.id)|\(k)")
                guard !state.entries.contains(where: { $0.id == id }) else { continue }
                state.entries.append(Entry(id: id, title: title, start: s, end: e, category: cat, note: i.evidence.joined(separator: "; "),
                                           source: .sensor, createdAt: Date()))
            } else {
                rest.append(op)
            }
        }
        if !rest.isEmpty { applyUI(rest, what: "inference \(i.kind.rawValue)", quiet: answer == nil) }
        log(.sensor, "inference_applied", ["kind": i.kind.rawValue, "answer": answer ?? "auto"])
        save()
    }

    private func addPath(_ path: String, _ tree: inout CategoryTree) -> CategoryID {
        var parent: CategoryID?
        for n in path.components(separatedBy: "›").map({ $0.trimmingCharacters(in: .whitespaces) }) where !n.isEmpty {
            parent = tree.find(n, under: parent)?.id ?? tree.add(n, under: parent)?.id ?? parent
        }
        return parent ?? CategoryTree.other
    }

    /// The question waiting now, as a notification (N7).
    func questionNudges(now: Date) -> [PlannedNudge] {
        guard let q = state.inference.pending.first, q.isToday(now, cal), let text = q.question else { return [] }
        let plan = q.kind == .contradiction
        return [PlannedNudge(id: "track.\(plan ? "qplan" : "qyes").\(q.id)", kind: .question, at: now.addingTimeInterval(60), title: text,
                             body: q.evidence.joined(separator: " · "), window: q.interval)]
    }

    /// An answer from the card or the notification. "Something else" goes to the box as text.
    func answerQuestion(action: String, id: String, text: String) {
        guard let q = state.inference.pending.first(where: { id.hasSuffix(".\($0.id)") }) else { return }
        let reply: String
        switch action {
        case "q.sick": reply = "Sick"
        case "q.noSchool": reply = "No school today"
        case "q.skipped": reply = "Skipped"
        case "q.yes": reply = q.answers.first ?? "Yes"
        case "q.reply" where !text.isEmpty: reply = "Something else"
        default: return
        }
        resolveQuestion(q, reply)
        if action == "q.reply" && !text.isEmpty {
            Task { await submit(text, source: .notification, context: q.questionText(now: Date(), calendar: cal)) }
        }
    }

    func resolveQuestion(_ q: Inference, _ answer: String) {
        if questionReplyID == q.id { questionReplyID = nil }
        state.inference.pending.removeAll { $0.id == q.id }
        let yes = q.answers.contains(answer) && answer != q.answers.last || answer == "Yes" || answer == "Start it"
        state.inference.learner.answered(q.kind, yes: q.kind == .contradiction ? true : yes)
        state.inference.answers.append(.init(id: q.id, kind: q.kind, answer: answer, at: Date()))
        applyInference(q, answer: answer)
        NotificationService.clearDelivered(prefixes: ["track.q"])
        syncNowActivity()
    }

    func dismissQuestion(_ q: Inference) {
        state.inference.pending.removeAll { $0.id == q.id }
        state.inference.done[q.id] = Date()
        state.inference.learner.answered(q.kind, yes: false)
        replan()
    }

    /// N4: an alarm's stop button, or the Shortcuts "alarm stopped" automation.
    func alarmStopped(ringAt: Date?) {
        let stop = AlarmStop(ringAt: ringAt, stoppedAt: Date())
        state.inference.alarmStops.append(stop)
        log(.alarm, "stopped", ["ringAt": ringAt.map { "\($0)" } ?? "", "snooze": stop.snoozeMinutes.map { "\($0)" } ?? ""])
        Task { await runInferences(); replan() }
    }
}
