import Foundation

public enum SleepSource: String, Codable, Sendable {
    case health, checkIns, motion, plan

    public var label: String {
        switch self {
        case .health: return "from Health"
        case .checkIns: return "from your check-ins"
        case .motion: return "from phone stillness"
        case .plan: return "assumed from the plan"
        }
    }
}

public struct SleepNight: Hashable, Sendable {
    public var day: Date
    public var bedtime: Date
    public var wake: Date
    public var source: SleepSource
    /// Time awake in the night (steps or phone use between bed and wake), taken off the total.
    public var awakeMinutes: Int = 0
    public var phoneGap = false
    public var minutes: Int { max(0, Int(wake.timeIntervalSince(bedtime) / 60) - awakeMinutes) }
}

public enum SleepEstimator {
    static let bedWords: Set<String> = ["sleep", "inbed", "bed", "goingtobed", "bedtime", "asleep", "nightnap"]
    static let wakeWords: Set<String> = ["wake", "woke", "wokeup", "wakeup", "up", "awake", "gotup"]

    /// "in_bed" start → sleep start, "woke" → sleep end; nil when it isn't about sleep.
    public static func normalised(activity: String, phase: MarkerPhase) -> (String, MarkerPhase)? {
        let k = activity.plainKey
        if wakeWords.contains(k) || (bedWords.contains(k) && phase == .end) { return ("sleep", .end) }
        if (bedWords.contains(k) || k.contains("bed")) && phase != .end { return ("sleep", .start) }
        return nil
    }

    public static func isBedtime(_ m: CheckIn) -> Bool { normalised(activity: m.activity, phase: m.phase)?.1 == .start }
    public static func isWake(_ m: CheckIn) -> Bool { normalised(activity: m.activity, phase: m.phase)?.1 == .end }


    public static func night(morningOf day: Date, health: HealthDay?, markers: [CheckIn], motion: [MotionSpan] = [],
                             phoneUse: [Date] = [], plannedWake: Date?, sleepNeedMinutes: Int,
                             calendar cal: Calendar, firstPickup: Date? = nil, charging: Date? = nil,
                             awakeBursts: [Date] = [], awake: [Date] = []) -> SleepNight? {
        var n = nightBase(morningOf: day, health: health, markers: markers, motion: motion, phoneUse: phoneUse, plannedWake: plannedWake,
                          sleepNeedMinutes: sleepNeedMinutes, calendar: cal, firstPickup: firstPickup, charging: charging, awake: awake)
        // Steps or phone use in the middle of the night mean you were up: the gaps come off, one 10 minute block per burst.
        if var night = n, night.source == .motion || night.source == .plan || night.source == .checkIns {
            var blocks = 0
            var last: Date?
            for t in (awakeBursts.isEmpty ? phoneUse : awakeBursts).sorted() where t > night.bedtime.addingTimeInterval(20 * 60) && t < night.wake.addingTimeInterval(-20 * 60) {
                if let l = last, t.timeIntervalSince(l) < 15 * 60 { continue }
                blocks += 1
                last = t
            }
            night.awakeMinutes = min(blocks * 10, 120)
            n = night
        }
        return n
    }

    static func nightBase(morningOf day: Date, health: HealthDay?, markers: [CheckIn], motion: [MotionSpan],
                          phoneUse: [Date], plannedWake: Date?, sleepNeedMinutes: Int, calendar cal: Calendar,
                          firstPickup: Date?, charging: Date?, awake: [Date] = []) -> SleepNight? {
        let dayStart = cal.startOfDay(for: day)
        if let n = fromHealth(health, dayStart) { return n }
        let c = NightClues(dayStart: dayStart, markers: markers, still: MotionTimeline.overnightStill(motion, morningOf: dayStart, calendar: cal),
                           phoneUse: phoneUse, firstPickup: firstPickup, charging: charging, awake: awake, sleepNeedMinutes: sleepNeedMinutes,
                           calendar: cal)
        if let n = c.fromCheckIns() ?? c.fromWakeCheckIn() ?? c.fromPhoneGap() ?? c.fromStillness() ?? c.fromFirstPickup() { return n }
        guard let w = plannedWake else { return nil }
        return SleepNight(day: dayStart, bedtime: w.addingTimeInterval(-Double(sleepNeedMinutes) * 60), wake: w, source: .plan)
    }

    static func fromHealth(_ health: HealthDay?, _ dayStart: Date) -> SleepNight? {
        guard let h = health, let wake = h.wake, let mins = h.sleepMinutes, h.sleepSource == nil || h.sleepSource == .health else { return nil }
        return SleepNight(day: dayStart, bedtime: h.bedtime ?? wake.addingTimeInterval(-Double(mins) * 60), wake: wake, source: .health)
    }

    /// What a night without Health is estimated from, one source per method, tried in order.
    struct NightClues {
        let dayStart: Date
        /// 18:00 the evening before to 14:00 on the clock; a wake from 3:00, a first pickup 3:00–12:00.
        let from: Date, to: Date, earliestWake: Date, latestPickup: Date
        let wakes: [CheckIn], beds: [CheckIn]
        let still: MotionSpan?
        let phoneUse: [Date]
        let firstPickup: Date?
        let charging: Date?
        let awake: [Date]
        let sleepNeedMinutes: Int

        init(dayStart: Date, markers: [CheckIn], still: MotionSpan?, phoneUse: [Date], firstPickup: Date?, charging: Date?,
             awake: [Date], sleepNeedMinutes: Int, calendar cal: Calendar) {
            self.dayStart = dayStart
            let from = Days.clock(dayStart, hours: -6, cal), to = Days.clock(dayStart, hours: 14, cal)
            self.from = from
            self.to = to
            earliestWake = Days.clock(dayStart, hours: 3, cal)
            latestPickup = Days.clock(dayStart, hours: 12, cal)
            let window = markers.filter { $0.at >= from && $0.at < to }.sorted { $0.at < $1.at }
            wakes = window.filter(SleepEstimator.isWake)
            beds = window.filter(SleepEstimator.isBedtime)
            self.still = still
            self.phoneUse = phoneUse
            self.firstPickup = firstPickup
            self.charging = charging
            self.awake = awake
            self.sleepNeedMinutes = sleepNeedMinutes
        }

        /// A bedtime check-in and the wake one after it.
        func fromCheckIns() -> SleepNight? {
            guard let wake = wakes.first(where: { w in beds.contains { $0.at < w.at } }),
                  let bed = beds.last(where: { $0.at < wake.at }), wake.at.timeIntervalSince(bed.at) <= 16 * 3600 else { return nil }
            return SleepNight(day: dayStart, bedtime: bed.at, wake: wake.at, source: .checkIns)
        }

        /// A wake check-in alone: the night starts with the stillness, else a full night before it.
        func fromWakeCheckIn() -> SleepNight? {
            guard let w = wakes.first, w.at > dayStart else { return nil }
            let bed = still.map { min($0.start, w.at) } ?? w.at.addingTimeInterval(-Double(sleepNeedMinutes) * 60)
            return SleepNight(day: dayStart, bedtime: bed, wake: w.at, source: still == nil ? .plan : .checkIns)
        }

        /// The longest overnight gap between phone uses (3–14 h) that nothing shows you awake in.
        func fromPhoneGap() -> SleepNight? {
            let uses = Array(Set(phoneUse + (firstPickup.map { [$0] } ?? []))).sorted()
            var gap: (Date, Date)?
            var longest: TimeInterval = 0
            for (bed, wake) in zip(uses, uses.dropFirst()) {
                let duration = wake.timeIntervalSince(bed)
                guard bed >= from, wake > earliestWake, wake < to, duration >= 10_800, duration <= 50_400,
                      duration > longest, !awake.contains(where: { $0 > bed && $0 < wake }) else { continue }
                if let still, abs(still.end.timeIntervalSince(wake)) > 90 * 60 { continue }
                gap = (bed, wake)
                longest = duration
            }
            guard let (bed, wake) = gap else { return nil }
            var night = SleepNight(day: dayStart, bedtime: bed, wake: wake, source: .motion)
            night.phoneGap = true
            return night
        }

        func fromStillness() -> SleepNight? {
            guard let s = still else { return nil }
            // v1.6 A5: lying still while tracking work isn't asleep: the night starts after the last thing you tracked
            // in its first half, and after any phone use up to 30 min past it.
            let mid = s.start.addingTimeInterval(s.end.timeIntervalSince(s.start) / 2)
            let upUntil = awake.filter { $0 > s.start && $0 < mid }.max() ?? s.start
            let lastUse = phoneUse.filter { $0 <= upUntil.addingTimeInterval(30 * 60) && $0 > s.start.addingTimeInterval(-3 * 3600) }.max()
                .map { max($0, upUntil) } ?? (upUntil > s.start ? upUntil : nil)
            let firstUse = phoneUse.filter { $0 >= s.end.addingTimeInterval(-30 * 60) && $0 < s.end.addingTimeInterval(3 * 3600) }.min()
            // The phone going on the charger is another sign the night began (v1.1 H4).
            let plug = charging.flatMap { $0 > s.start.addingTimeInterval(-3 * 3600) && $0 < s.start.addingTimeInterval(3600) ? $0 : nil }
            let bed = max(s.start, lastUse ?? plug ?? s.start)
            // The first pickup of the day is never before you woke, so it can only pull the wake time earlier.
            let pickup = firstPickup.flatMap { $0 > bed ? $0 : nil }
            let wake = min(s.end, firstUse ?? s.end, pickup ?? s.end)
            return wake > bed ? SleepNight(day: dayStart, bedtime: bed, wake: wake, source: .motion) : nil
        }

        /// A morning first pickup: the night started at the charger, else a full night before it.
        func fromFirstPickup() -> SleepNight? {
            guard let p = firstPickup, p > earliestWake, p < latestPickup else { return nil }
            let bed = charging.flatMap { $0 < p.addingTimeInterval(-4 * 3600) && $0 > p.addingTimeInterval(-14 * 3600) ? $0 : nil }
                ?? p.addingTimeInterval(-Double(sleepNeedMinutes) * 60)
            return SleepNight(day: dayStart, bedtime: bed, wake: p, source: .motion)
        }
    }

    /// Nights you logged or corrected yourself, by the morning they end on. They beat Health and every estimate.
    public static func yours(_ entries: [Entry], calendar cal: Calendar, now: Date) -> [Date: DateInterval] {
        var out: [Date: DateInterval] = [:]
        for e in entries where e.source == .you && SleepNights.isRealNight(e, now: now, calendar: cal) {
            guard let end = e.end else { continue }
            let day = cal.startOfDay(for: end)
            if let o = out[day], o.duration >= end.timeIntervalSince(e.start) { continue }
            out[day] = DateInterval(start: e.start, end: end)
        }
        return out
    }

    /// A phone-only estimate shorter than this is a wake-up in the night read as the morning, not a night.
    static let minEstimateMinutes = 4 * 60

    public static func fill(_ health: [HealthDay], days: [Date], markers: [CheckIn], motion: [MotionSpan],
                            phoneUse: [Date], sleepNeedMinutes: Int, calendar cal: Calendar,
                            firstPickups: [Date: Date] = [:], charging: [Date: Date] = [:], awake: [Date] = [],
                            yours: [Date: DateInterval] = [:]) -> [HealthDay] {
        var byDay = Dictionary(health.map { (cal.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { $1 })
        for d in days.map({ cal.startOfDay(for: $0) }) {
            var h = byDay[d] ?? HealthDay(day: d)
            if let n = yours[d] {
                h.sleepMinutes = Int(n.duration / 60)
                h.bedtime = n.start
                h.wake = n.end
                h.sleepSource = .checkIns
                h.sleepDevice = nil
                byDay[d] = h
                continue
            }
            if h.sleepMinutes != nil && (h.sleepSource == nil || h.sleepSource == .health) { continue }
            guard let n = night(morningOf: d, health: nil, markers: markers, motion: motion, phoneUse: phoneUse,
                                plannedWake: nil, sleepNeedMinutes: sleepNeedMinutes, calendar: cal,
                                firstPickup: firstPickups[d], charging: charging[d], awake: awake), n.source != .plan,
                  n.source != .motion || n.minutes >= minEstimateMinutes else {
                if h.sleepSource != nil && h.sleepSource != .health {
                    h.sleepMinutes = nil; h.bedtime = nil; h.wake = nil; h.sleepSource = nil
                    byDay[d] = h
                }
                continue
            }
            h.sleepMinutes = n.minutes
            h.bedtime = n.bedtime
            h.wake = n.wake
            h.sleepSource = n.source
            h.sleepDevice = n.phoneGap ? "estimated from last phone use and first pickup" : nil
            byDay[d] = h
        }
        return byDay.values.sorted { $0.day < $1.day }
    }
}
