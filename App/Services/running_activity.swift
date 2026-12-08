import ActivityKit
import UIKit
import ProductiumCore

@MainActor
enum RunningActivity {
    /// Live Activities allowed in Settings; when off, notifications (and the passive running one, D6) are the fallback.
    static var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// The Now activity is on the Lock Screen, so prompts set to Live Activity aren't also sent as notifications (B2).
    static var showing: Bool { enabled && !Activity<NowAttributes>.activities.isEmpty }

    private static var visibilityRetry: Task<Void, Never>?
    static let startedKey = "now.activityStartedAt"
    /// iOS ends an activity after 8 hours; one older than this is replaced while the app is open.
    static let renewAfter: TimeInterval = 7 * 3600

    /// When the showing activity will be gone (8 hours after it started) unless the app is opened before then.
    static var showingUntil: Date? {
        showing ? Date(timeIntervalSince1970: LocalStore.defaults.double(forKey: startedKey) + 8 * 3600) : nil
    }

    /// One activity for whatever's now: updated in place, started when there's none, ended when there's nothing to show.
    static func sync(_ now: NowState?, rings: DayRings?, busy: String? = nil, streak: Int? = nil, foreground: Bool, retryVisibility: Bool) {
        var current = Activity<NowAttributes>.activities
        guard enabled, let now else {
            for a in current { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let state = NowAttributes.ContentState(card: card(now.card), then: now.then.map(card), rings: rings.map(mirror), busy: busy,
                                                    streak: streak.flatMap { $0 > 0 ? $0 : nil })
        let content = ActivityContent(state: state, staleDate: now.until)
        var started = LocalStore.defaults.double(forKey: startedKey)
        // An activity from before this was saved (a restore, an older build) counts from now, not from 1970.
        if started == 0, !current.isEmpty {
            started = Date().timeIntervalSince1970
            LocalStore.defaults.set(started, forKey: startedKey)
        }
        if foreground, !current.isEmpty, Date().timeIntervalSince1970 - started > renewAfter {
            for a in current { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            current = []
        }
        if let a = current.first {
            for extra in current.dropFirst() { Task { await extra.end(nil, dismissalPolicy: .immediate) } }
            if a.content.state != state || a.content.staleDate != now.until { Task { await a.update(content) } }
            return
        }
        guard foreground else { return }
        do {
            _ = try Activity.request(attributes: NowAttributes(), content: content, pushType: nil)
            LocalStore.defaults.set(Date().timeIntervalSince1970, forKey: startedKey)
            AppModel.shared.log(.notification, "live_activity_started", ["kind": now.card.kind.rawValue])
        } catch {
            var retrying = false
            if retryVisibility, visibilityRetry == nil, case .visibility? = error as? ActivityAuthorizationError { retrying = true }
            AppModel.shared.log(.notification, "live_activity_failed", level: retrying ? .debug : .error,
                                ["error": "\(error)", "foreground": "\(foreground)", "retrying": "\(retrying)"])
            if retrying {
                visibilityRetry = Task {
                    defer { visibilityRetry = nil }
                    try? await Task.sleep(for: .milliseconds(250))
                    guard UIApplication.shared.applicationState == .active else { return }
                    AppModel.shared.syncNowActivity(retryVisibility: false)
                }
            }
        }
    }

    static func card(_ c: NowCard) -> NowAttributes.Card {
        NowAttributes.Card(kind: c.kind.rawValue, title: c.title, subtitle: c.subtitle, since: c.since,
                           buttons: c.buttons.map { NowAttributes.Button(action: $0.action, label: $0.label, symbol: $0.symbol) },
                           other: c.other, ends: c.ends, detail: c.detail, mood: c.mood ? true : nil,
                           starts: c.starts.isEmpty ? nil : c.starts.map { NowAttributes.Button(action: $0.action, label: $0.label, symbol: $0.symbol) })
    }

    static func mirror(_ r: DayRings) -> NowAttributes.Rings {
        NowAttributes.Rings(work: r.work, tracked: r.tracked, limit: r.limit, workLabel: r.workLabel, trackedLabel: r.trackedLabel,
                            limitLabel: r.limitLabel)
    }
}
