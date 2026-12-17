import Foundation

/// v2.0 §5.4 #4: the one offer once today's budget is met. It is optional and worth bonus XP: a good day raises
/// what's offered, never what's owed.
public struct AheadOffer: Hashable, Sendable {
    public enum Kind: String, Sendable { case getAhead, openWork }
    public var kind: Kind
    public var itemId: UUID
    public var title: String
    public var minutes: Int
    /// What it buys: "Friday drops to 40 min".
    public var buys: String?

    /// "Get ahead: Outline the presentation (35 min)" / "asic?"
    public var line: String {
        kind == .getAhead ? "Get ahead: \(title) (\(minutesLabel(minutes)))" : "\(title)?"
    }
}

/// v2.0 §5.4 #3–#5, #10: where today stands, for Today's one line.
public struct DayStanding: Hashable, Sendable {
    public var share: Int
    public var done: Int
    public var left: Int { max(0, share - done) }
    public var isMet: Bool { left == 0 }
    /// "Still on pace", or exactly what slipped.
    public var line: String
    public var onPace: Bool
    /// The queue at your pace: when today's would be done. A forecast, never a time to be at.
    public var doneBy: Date?
    public var offer: AheadOffer?
    /// Open work was started while required work is behind: what is waiting.
    public var waiting: String?

    public func forecast(_ cal: Calendar) -> String? { doneBy.map { "At this pace: done by \(TimeText.clock(($0), cal))" } }
}

public enum DayStandings {
    /// A day counts as tight when it asks for this share of its cap or more.
    static let tight = 0.85

    /// `slipped`: what yesterday asked for and didn't get, by task (it has already been spread over the days left).
    /// `energy`: today's latest, 1–5; a high one makes the offer bigger.
    public static func make(plan: Plan, input: PlannerInput, running: Entry? = nil, slipped: [UUID: Int] = [:],
                            energy: Int? = nil) -> DayStanding {
        let now = input.now, cal = input.calendar
        let byId = Dictionary(input.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let today = plan.budget(on: now, calendar: cal) ?? DayBudget(day: cal.startOfDay(for: now), share: 0, cap: 0, queue: [])
        let decisions = FitDecisions.make(plan: plan, items: input.items, now: now)
        let dayEnd = Days.dayInterval(now, cal).end
        var s = DayStanding(share: today.share, done: today.done, line: "", onPace: decisions.isEmpty)
        if let d = decisions.first {
            s.line = "\(d.title) is \(minutesLabel(d.minutes)) short, due \(FitDecisions.dayName(d.deadline, now: now, calendar: cal))"
                + (decisions.count > 1 ? ", and \(decisions.count - 1) more" : "")
        } else if today.moved >= 10 {
            s.line = "Less free time today than planned: \(minutesLabel(today.moved)) moved to the days ahead"
        } else if let worst = slipped.filter({ $0.value >= 10 && byId[$0.key]?.isOpen == true }).max(by: { ($0.value, $1.key.uuidString) < ($1.value, $0.key.uuidString) }),
                  let item = byId[worst.key] {
            let days = (plan.days ?? []).filter { ($0.asks[worst.key] ?? 0) > 0 }.count
            s.line = "Still on pace: yesterday's \(minutesLabel(worst.value)) of \(item.title) is spread over "
                + (days > 1 ? "\(days) days" : "the time left")
        } else {
            s.line = today.isMet && today.share > 0 ? "Today's queue is done" : "Still on pace"
        }
        if !today.queue.isEmpty {
            s.doneBy = plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < dayEnd && !($0.sourceId?.hasPrefix("entry:") ?? false) }
                .map(\.end).max()
        }
        if let task = running?.taskId, let item = byId[task], !item.isRequired, !today.isMet {
            s.waiting = "Waiting today: \(minutesLabel(today.left)) of required work"
                + (today.queue.first.map { ", \($0.title) first" } ?? "")
        }
        if today.isMet { s.offer = offer(plan: plan, input: input, energy: energy) }
        return s
    }

    /// Required work tight (a day near its cap, or anything short): the next thing off the heaviest day, with what
    /// doing it buys. Comfortable: the top open item.
    static func offer(plan: Plan, input: PlannerInput, energy: Int?) -> AheadOffer? {
        let now = input.now, cal = input.calendar
        let later = (plan.days ?? []).filter { $0.day > now && !$0.queue.isEmpty }
        let session = (energy ?? 3) >= 4 ? 75 : 45
        let isTight = !plan.shortfalls.isEmpty || later.contains { $0.cap > 0 && Double($0.share) >= tight * Double($0.cap) }
        if isTight, let heavy = later.max(by: { load($0) < load($1) }), let q = heavy.queue.first(where: { !$0.isReview }) ?? heavy.queue.first {
            let minutes = min(q.minutes, session)
            var ahead = input
            ahead.entries.append(Entry(title: q.title, start: now.addingTimeInterval(-Double(minutes) * 60), end: now, category: CategoryTree.work,
                                       taskId: q.itemId, source: .you, createdAt: now))
            let after = Planner.plan(ahead)
            let drop = later.compactMap { d -> (DayBudget, Int)? in
                guard let a = after.budget(on: d.day, calendar: cal), a.share < d.share else { return nil }
                return (a, d.share - a.share)
            }.max { $0.1 < $1.1 }
            let buys = drop.map { "\(DateFormatter.local("EEEE", cal).string(from: $0.0.day)) drops to \(minutesLabel($0.0.share))" }
            return AheadOffer(kind: .getAhead, itemId: q.itemId, title: q.title, minutes: minutes, buys: buys)
        }
        guard let open = plan.open?.first else { return nil }
        return AheadOffer(kind: .openWork, itemId: open.itemId, title: open.title, minutes: max(open.minutes, (energy ?? 3) >= 4 ? 60 : 0))
    }

    static func load(_ d: DayBudget) -> Double { d.cap > 0 ? Double(d.share) / Double(d.cap) : Double(d.share) }
}
