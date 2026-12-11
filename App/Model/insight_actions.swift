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
        guard !busy.contains(.review) else { return }
        let deferrals = InsightPass.deferrals(items: state.items, since: now.addingTimeInterval(-14 * 86400))
        let days = dayRecords(back: 14)
        let weeklyDue: Bool
        if let at = state.reviewAt {
            weeklyDue = now.timeIntervalSince(at) > (force ? 600 : 6.5 * 86400)
        } else {
            weeklyDue = force || state.entries.filter { $0.taskId != nil && $0.source != .plan }.count >= 5
        }
        guard let trigger = InsightPass.trigger(now: now, lastRun: state.insightAt, deferrals: deferrals, days: days,
                                                weeklyDue: weeklyDue, asked: question != nil, budgetAllows: aiAllowed(.review),
                                                calendar: cal) else { return }
        // The attempt counts as a run, so a failed call waits for the next turn instead of retrying on every refresh.
        state.insightAt = now
        busy.insert(.review)
        aiWorking = "Writing your weekly note"
        defer { busy.remove(.review); aiWorking = nil }
        let x = InsightInput.make(state: state, trigger: trigger, question: question, aboutMe: aboutMe, routines: routines,
                                  deferrals: deferrals, days: days, summary: Insights.summarize(dayTotals(last: 7), learned: state.learned),
                                  metrics: MetricsExport.summary(metricSeries(), now: now, calendar: cal),
                                  goals: goalsAll.map { progress($0).line }, now: now, calendar: cal)
        let candidates = x.patterns
        guard let out = try? await ClaudeClient.shared.structured(
            feature: .review, system: InsightPass.system(), user: InsightPass.request(x), schema: InsightPass.schema,
            as: InsightPass.Output.self, maxTokens: 1500, accept: { !ModelText.clean($0.headline).isEmpty }) else { return }
        state.insightAt = now
        state.review = out.review
        state.reviewAt = now
        let model = AIFeature.review.route.model
        let run = InsightRun(at: now, note: out.review.headline, model: model)
        var drafts = InsightPass.drafts(out, runId: run.id, items: state.items, now: now, model: model, calendar: cal)
        // F6: with four weeks of data, celebrations that made no difference to the next day's focus are turned down.
        let impact = RewardImpact.evaluate(log: state.rewards, entries: state.entries, tree: state.categories, now: now, calendar: cal)
        if let level = RewardImpact.turnDown(impact, settings: state.rewardSettings), let i = impact {
            drafts.append(LoggedChange(runId: run.id, change: .celebrations(to: level, from: state.rewardSettings.level),
                                       reason: "Focus the day after a celebration was \(Int(i.withMoments.rounded())) min, and \(Int(i.without.rounded())) min after none, over \(i.daysWith + i.daysWithout) days",
                                       evidence: [], model: "code", at: now))
        }
        editDumpState { state.changes.apply(run, drafts, to: &$0, now: now) }
        // P2: the patterns it chose (code's numbers); I2: its own goals moved ±10%.
        state.patterns = InsightPass.patterns(out, candidates: candidates)
        for line in InsightPass.goalChanges(out, goals: &state.goals) { log(.ai, "goal_nudged", ["change": line]) }
        // J4: alarms are only proposed; they wait in Review and Settings → Alarms for Allow.
        let proposed = InsightPass.proposals(out, items: state.items, now: now, calendar: cal)
        state.approvals += proposed
        if !proposed.isEmpty { log(.ai, "alarm_proposed", ["why": proposed.map(\.why).joined(separator: " | ")]) }
        commit(.replan)
    }

    func removeReminder(_ id: UUID) {
        state.policy.intentions.removeAll { $0.id == id }
        commit(.replan)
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
