import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    /// What the plan's effects read, hashed: unchanged (within 5 minutes), `applyPlanEffects` has nothing new to do.
    private func planEffectsKey(now: Date) -> Int {
        var h = Hasher()
        h.combine(Int(now.timeIntervalSince1970 / 300))
        h.combine(cal.timeZone.identifier)
        h.combine(state.plan)
        h.combine(state.entries)
        h.combine(state.items)
        h.combine(state.prefs)
        h.combine(state.integrations)
        h.combine(state.policy)
        h.combine(state.dayRules)
        h.combine(state.categories)
        h.combine(state.snoozed)
        h.combine(state.paused)
        h.combine(state.prompts)
        h.combine(state.inference.pending)
        h.combine(currentPlaceId)
        h.combine(RunningActivity.showing)
        h.combine(RunningActivity.showingUntil)
        return h.finalize()
    }

    func applyPlanEffects() {
        guard canAct else { return }
        let now = Date()
        guard planEffectsKey(now: now) != lastEffects else { return }
        defer { lastEffects = planEffectsKey(now: now) }
        let plan = state.plan
        let nudges = nudgeInput(now: now)
        if state.integrations.notifications {
            state.prompts.roll(now: now)
            let buttons = startButtons(now: now).top.map(\.title)
            var planned = NudgePlanner.plan(nudges)
            // D4: "What are you up to?" timed by the 30-minute goal; A7: the morning sleep check. v1.8: both only when set
            // to notify, and no repeating running-entry notification (the Live Activity and Today show it).
            var promptInput = TrackPromptInput(now: now, calendar: cal, entries: state.entries, plan: plan,
                                               book: state.dayRules, log: state.prompts, buttons: buttons)
            let prompts = TrackPrompts.plan(promptInput)
            planned += prompts
            if let q = TrackPrompts.sleepQuestion(entries: state.entries, now: now, log: state.prompts, book: state.dayRules, calendar: cal) {
                planned.append(q)
            }
            if let check = realityCheckNudge(now: now) { planned.append(check) }
            let filtered = NudgeFilter.apply(planned, prompts: state.prefs.prompts, paused: state.paused, plan: plan, running: running,
                                             tree: state.categories, alarmsAllowed: state.integrations.alarms,
                                             liveActivity: RunningActivity.showing, liveUntil: RunningActivity.showingUntil,
                                             delivered: (now, state.prompts.delivered(on: now, now: now, calendar: cal)), calendar: cal)
            planned = filtered.kept
            // Only prompts that are really sent count as asked (and against the back-off).
            let sentIds = Set(planned.map(\.id))
            state.prompts.scheduled = prompts.filter { sentIds.contains($0.id) }.map {
                PromptLog.Asked(at: $0.at, stretchStart: $0.window?.start ?? $0.at, past: $0.id == "track.past")
            }
            state.prompts.noteSent(planned, now: now)
            let dropped = filtered.dropped
            promptAlarms = filtered.alarms
            let quiet = NudgePlanner.isWorking(running, tree: state.categories)
            var h = Hasher()
            h.combine(buttons)
            h.combine(planned)
            h.combine(quiet)
            let key = h.finalize()
            // Most replans change nothing that's scheduled; only a different set is handed to iOS.
            if key != lastScheduled {
                lastScheduled = key
                NotificationService.register(buttons: buttons)
                log(.notification, "scheduled", ["count": "\(planned.count)", "prompts": "\(prompts.count)",
                                                 "dropped": dropped.map { "\($0.kind.rawValue) \($0.title) at \($0.at.hm)" }.joined(separator: " | "),
                                                 "next": planned.min { $0.at < $1.at }.map { "\($0.title) at \($0.at)" } ?? "none"]
                    .filter { !$0.value.isEmpty })
                NotificationService.schedule(planned, quietWhileWorking: quiet)
                NotificationService.scheduleHousekeeping()
            }
        } else if lastScheduled != 0 {
            lastScheduled = 0
            promptAlarms = []
            NotificationService.clearScheduled()
        }
        let n = state.prefs.nudges
        LocalStore.defaults.set(state.prefs.prompts.notifies(.scrollCheckIns) && state.integrations.notifications ? n.level.scrollCheckIns : [],
                                  forKey: LocalStore.Key.scrollCheckIns)
        syncAlarms(nudges)
        if state.integrations.calendarExport { CalendarService.shared.export(plan: plan) }
    }

    /// Both alarm toggles feed one wanted list; an off toggle means its alarms are cancelled, not left behind.
    func syncAlarms(_ input: NudgeInput? = nil) {
        guard canAct else { return }
        // O4: the wake alarm is the planned Sleep's alert; your own alarms are entries' alerts (approved only, J).
        let entryAlarms = AlarmPlanner.entryAlarms(state.entries, now: Date(), allowed: state.integrations.alarms,
                                                   wake: state.prefs.prompts[.wake] == .alarm, book: state.dayRules, calendar: cal)
        AlarmService.sync(AlarmPlanner.desired(input ?? nudgeInput(), entryAlarms: entryAlarms + promptAlarms))
    }

    func nudgeInput(now: Date = Date()) -> NudgeInput {
        let answered = Sessions.worked(plan: state.plan, entries: state.entries, now: now)
        let snoozed = Set(state.snoozed.filter { $0.value > now }.map(\.key))
        var input = NudgeInput(now: now, calendar: cal, plan: state.plan, items: state.items, settings: state.prefs.nudges,
                               startedBlockId: Sessions.block(for: running, in: state.plan, now: now)?.id, answeredBlockIds: answered, snoozedBlockIds: snoozed,
                               running: running, timeLabel: { $0.hm },
                               policy: state.policy, dayRules: state.dayRules, prompts: state.prefs.prompts,
                               alarmsAllowed: state.integrations.alarms, liveActivity: RunningActivity.showing, tree: state.categories)
        input.entries = state.entries
        input.freeNowAt = state.prompts.freeNowAt
        input.liveUntil = RunningActivity.showingUntil
        input.dismissed = state.dismissed
        // v1.8: Sunday's review uses the same work total as Review, over the 7 finished days before today.
        if NudgePlanner.weeklyReviewAt(now: now, calendar: cal) != nil {
            let today = cal.startOfDay(for: now)
            input.weekWorkMinutes = (1...7).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
                .reduce(0) { $0 + (state.ledger.days[DayKeys.key($1, cal)]?.work ?? 0) }
        }
        return input
    }
}
