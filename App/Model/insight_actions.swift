import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    /// Changes the state the box and the insight pass work on, about-me included.
    @discardableResult
    func editDumpState<T>(_ change: (inout DumpState) -> T) -> T {
        var ds = state.dumpState
        ds.aboutMe = aboutMe
        let result = change(&ds)
        state.dumpState = ds
        if ds.aboutMe != aboutMe { aboutMe = ds.aboutMe }
        return result
    }

    /// The weekly note and the quiet insight pass (v1.1 D.2): one Sonnet call. The note is shown; the changes are
    /// applied at once and only listed in What Productium Thinks → Changes. `force` is pull-to-refresh.
    func insightPass(force: Bool = false, asked question: String? = nil) async {
        let now = Date()
        guard !busy.contains(.review), question != nil || !busy.contains(.dump) else { return }
        let deferrals = InsightPass.deferrals(items: state.items, since: now.addingTimeInterval(-14 * 86400))
        let days = dayRecords(back: 14)
        let weeklyDue: Bool
        if let at = state.reviewAt {
            weeklyDue = now.timeIntervalSince(at) > (force ? 600 : 6.5 * 86400)
        } else {
            // A tracking-only week counts too: the pass is what writes About You.
            weeklyDue = force || state.entries.filter { $0.taskId != nil && $0.source != .plan }.count >= 5
                || state.entries.filter { $0.source == .you && $0.repeats == nil }.count >= 20
        }
        guard let trigger = InsightPass.trigger(now: now, lastRun: state.insightAt, deferrals: deferrals, days: days,
                                                weeklyDue: weeklyDue, asked: question != nil, forced: force, lastNote: state.reviewAt,
                                                budgetAllows: aiAllowed(.review), calendar: cal) else { return }
        // The attempt counts as a run, so a failed call waits for the next turn instead of retrying on every refresh.
        state.insightAt = now
        busy.insert(.review)
        aiWorking = "Reading your week"
        defer { busy.remove(.review); aiWorking = nil }
        let x = InsightInput.make(state: state, trigger: trigger, question: question, aboutMe: aboutMe, routines: routines,
                                  deferrals: deferrals, days: days, summary: Insights.summarize(dayTotals(last: 7), learned: state.learned),
                                  metrics: MetricsExport.summary(metricSeries(), now: now, calendar: cal),
                                  goals: goalsAll.map { progress($0).line }, now: now, calendar: cal)
        let out: InsightPass.Output
        do {
            out = try await ClaudeClient.shared.structured(
                feature: .review, system: InsightPass.system(), user: InsightPass.request(x), schema: InsightPass.schema,
                as: InsightPass.Output.self, maxTokens: 1500)
        } catch {
            log(.ai, "insight_failed", level: .warn, ["trigger": trigger.rawValue, "error": "\(error)"])
            return
        }
        state.insightAt = now
        state.reviewAt = now
        // v2.0 §5.8: at most three findings, each waiting for Apply in Review; ones already applied stay as history.
        let found = InsightPass.findings(out, items: state.items, goals: state.goals, now: now)
        state.findings = Array((state.findings.filter { !$0.isOpen } + found).suffix(30))
        // §5.5: what it learned about you is written at once, so every later call starts knowing you.
        let model = AIFeature.review.route.model
        let run = InsightRun(at: now, note: found.first?.text ?? "Read the week", model: model)
        let lines = InsightPass.aboutMe(out, runId: run.id, now: now, model: model)
        editDumpState { state.changes.apply(run, lines, to: &$0, now: now) }
        state.patterns = Array(x.patterns.prefix(2))
        // J4: alarms are only proposed; they wait in Review and Settings → Alarms for Allow.
        let proposed = InsightPass.proposals(out, items: state.items, now: now, calendar: cal)
        state.approvals += proposed
        if !proposed.isEmpty { log(.ai, "alarm_proposed", ["why": proposed.map(\.why).joined(separator: " | ")]) }
        commit(.replan, log: LogLine(.ai, "insight", ["trigger": trigger.rawValue, "findings": "\(found.count)", "aboutMe": "\(lines.count)"]))
    }

    func revertChange(_ id: UUID) {
        let now = Date()
        guard editDumpState({ state.changes.revert(id, in: &$0, now: now) }) else { return }
        commit(.replan)
    }

    func neverChange(_ id: UUID) {
        let now = Date()
        editDumpState { state.changes.neverChange(id, in: &$0, now: now) }
        commit(.replan)
    }

    func unpin(_ target: String) {
        state.changes.unpin(target)
        commit(.save)
    }

    func saveAboutMe(editedText: String) {
        aboutMe = AboutMe.studentEdited(old: aboutMe.markdown, new: editedText)
    }
}
