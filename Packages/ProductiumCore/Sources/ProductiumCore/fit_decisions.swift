import Foundation

/// v1.8: work that doesn't fit before its deadline, as one decision per deadline (a project and its steps are one),
/// in place of a Heads Up per step and per wording. Acknowledged per severity band: it comes back only when worse.
public struct FitDecision: Hashable, Identifiable, Sendable {
    /// The top-level task (a step's project).
    public var id: UUID
    public var title: String
    /// The earliest due date among the short items.
    public var deadline: Date
    /// Shortfall in your terms (estimate minus done), summed over the short items.
    public var minutes: Int
    /// Short items, most short first.
    public var items: [UUID]
    public var critical: Bool

    public var band: Int { FitDecisions.band(minutes) }
    public var acknowledgeKey: String { "fit:\(id.uuidString):\(band)" }
    public func snoozeKey(on day: DayKey) -> String { "fit:\(id.uuidString):snooze:\(day)" }

    public func message(now: Date, calendar: Calendar) -> String {
        "At the current estimate, you're \(minutesLabel(minutes)) short for “\(title)” by \(FitDecisions.dayName(deadline, now: now, calendar: calendar))."
    }
}

public enum FitDecisions {
    /// Shortfalls under this many minutes aren't worth a decision.
    public static let threshold = 15
    static let bandEdges = [30, 90, 180]

    public static func band(_ minutes: Int) -> Int { bandEdges.filter { minutes >= $0 }.count }

    public static func make(plan: Plan, items: [WorkItem], now: Date) -> [FitDecision] {
        let byId = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var groups: [UUID: [(WorkItem, Int)]] = [:]
        for (id, planned) in plan.shortfalls where planned > 0 {
            guard let item = byId[id], item.isOpen, item.due > now else { continue }
            groups[item.parentId ?? item.id, default: []].append((item, Planner.shownMinutes(planned, for: item)))
        }
        return groups.compactMap { root, short -> FitDecision? in
            let minutes = short.reduce(0) { $0 + $1.1 }
            guard minutes >= threshold else { return nil }
            let sorted = short.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.due < $1.0.due }
            return FitDecision(id: root, title: byId[root]?.title ?? sorted[0].0.title,
                               deadline: short.map(\.0.due).min()!, minutes: minutes, items: sorted.map(\.0.id),
                               critical: short.contains { $0.0.importance >= 4 } || (byId[root]?.importance ?? 0) >= 4)
        }
        .sorted { $0.deadline != $1.deadline ? $0.deadline < $1.deadline : $0.id.uuidString < $1.id.uuidString }
    }

    /// Not acknowledged at this band or a worse one, and not snoozed today.
    public static func showing(_ all: [FitDecision], dismissed: Set<String>, today: DayKey) -> [FitDecision] {
        all.filter { d in
            !dismissed.contains(d.snoozeKey(on: today))
                && !(d.band...bandEdges.count).contains { dismissed.contains("fit:\(d.id.uuidString):\($0)") }
        }
    }

    /// What can make room, in the order to consider them. Free time is already used before a shortfall is reported.
    /// A deadline from a source (a teacher's sheet, the calendar) isn't moved by the app: you can ask for an extension.
    public enum Option: String, CaseIterable, Sendable {
        case shorten, moveDue, askExtension, meals, sleep

        public var title: String {
            switch self {
            case .shorten: return "Cut Scope"
            case .moveDue: return "Move Due a Day"
            case .askExtension: return "Ask for an Extension"
            case .meals: return "Shorter Meals"
            case .sleep: return "Sleep Less"
            }
        }
    }

    public struct Outcome: Hashable, Sendable {
        public var option: Option
        /// Minutes still short for this decision after choosing it.
        public var remaining: Int
        public var restores: Bool { remaining < threshold }

        public var detail: String {
            let what: String
            switch option {
            case .shorten: what = "Plan less of it"
            case .moveDue: what = "Due one day later"
            case .askExtension:
                return "Draft a note to your teacher in the Box; the date moves only once it's granted"
                    + (restores ? " · a day more would fit" : " · a day more still leaves \(minutesLabel(remaining)) short")
            case .meals: what = "Meals \(mealMinutes) min until it's due"
            case .sleep: what = "Up to \(sleepCutMinutes) min less sleep, never under 5.5 h"
            }
            return what + (restores ? " · fits" : " · still \(minutesLabel(remaining)) short")
        }
    }

    public static let mealMinutes = 15
    public static let sleepCutMinutes = 60

    /// Applies an option to the decision's items.
    public static func apply(_ option: Option, to d: FitDecision, items: inout [WorkItem], shortfalls: [UUID: Int],
                             entries: [Entry], now: Date, calendar: Calendar) {
        for i in items.indices where d.items.contains(items[i].id) {
            switch option {
            case .shorten:
                let cut = Planner.shownMinutes(shortfalls[items[i].id] ?? 0, for: items[i])
                guard cut > 0 else { continue }
                let left = TaskProgress.remaining(items[i], entries: entries, now: now)
                TaskProgress.answer(&items[i], left: max(5, left - cut), entries: entries, now: now)
            case .moveDue:
                items[i].due = calendar.date(byAdding: .day, value: 1, to: items[i].due) ?? items[i].due
            case .askExtension: continue
            case .meals: items[i].mealMinutes = mealMinutes
            case .sleep: items[i].sleepCutMinutes = sleepCutMinutes
            }
        }
    }

    /// The options for a decision: a sourced deadline gets Ask for an Extension in place of Move Due a Day.
    public static func options(for d: FitDecision, items: [WorkItem]) -> [Option] {
        let sourced = items.contains { ($0.id == d.id || d.items.contains($0.id)) && $0.hasSourcedDeadline }
        return Option.allCases.filter { sourced ? $0 != .moveDue : $0 != .askExtension }
    }

    /// Re-plans once per option to say which ones actually make it fit (an extension: if it were a day).
    public static func outcomes(for d: FitDecision, input: PlannerInput, shortfalls: [UUID: Int]) -> [Outcome] {
        options(for: d, items: input.items).compactMap { option in
            if option == .sleep && input.preferences.sleepNeedMinutes <= SleepPolicy.hardFloorMinutes { return nil }
            var trial = input
            apply(option == .askExtension ? .moveDue : option, to: d, items: &trial.items, shortfalls: shortfalls,
                  entries: input.entries, now: input.now, calendar: input.calendar)
            let plan = Planner.plan(trial)
            let left = make(plan: plan, items: trial.items, now: input.now).first { $0.id == d.id }?.minutes ?? 0
            return Outcome(option: option, remaining: left)
        }
    }

    /// What goes in the Box for Claude to draft: a short note asking for an extension. Nothing changes until you
    /// say it was granted (`grantExtension`).
    public static func extensionRequest(for d: FitDecision, items: [WorkItem], now: Date, calendar: Calendar) -> String {
        let due = items.first { $0.id == d.id }?.due ?? d.deadline
        return "Draft a short, polite note to my teacher asking for an extension on “\(d.title)”, due "
            + "\(dayName(due, now: now, calendar: calendar)). Just the note; don't change the task."
    }

    /// "Got the Extension": the task and its steps due on the old date move to `newDue`; the sourced deadline stays as
    /// provenance (`WorkItem.extendedFrom`). false when there's nothing to move.
    @discardableResult
    public static func grantExtension(_ id: UUID, to newDue: Date, items: inout [WorkItem]) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isOpen, newDue > items[i].due else { return false }
        let old = items[i].due
        for k in items.indices where k == i || (items[k].parentId == id && items[k].isOpen && items[k].due == old) {
            items[k].due = newDue
        }
        return true
    }

    static func dayName(_ d: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "today" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "tomorrow" }
        return DateFormatter.local(d.timeIntervalSince(now) < 6 * 86400 ? "EEEE" : "EEE d MMM", calendar).string(from: d)
    }
}

public extension WorkItem {
    /// Its deadline came from a source (a quote, a file, a calendar event), not from you typing a date.
    var hasSourcedDeadline: Bool { deadline.map { $0.quote != nil || $0.fileId != nil || $0.sourceKey != nil } ?? false }

    /// The source's date when the due date has since moved (an extension), kept as provenance.
    var extendedFrom: Date? {
        guard hasSourcedDeadline, let d = deadline, d.date != due else { return nil }
        return d.date
    }
}
