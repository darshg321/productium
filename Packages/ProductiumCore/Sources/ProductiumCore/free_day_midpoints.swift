import Foundation

extension LearnedModel {
    /// Sleep midpoints on non-school days in hours (before midnight is negative), for `chronotype`.
    public static func freeDaySleepMidpoints(_ days: [HealthDay], schoolDays: Set<Int>, calendar cal: Calendar) -> [Double] {
        days.compactMap { d in
            guard let bed = d.bedtime, let wake = d.wake, !schoolDays.contains(cal.component(.weekday, from: d.day)) else { return nil }
            let mid = bed.addingTimeInterval(wake.timeIntervalSince(bed) / 2)
            let comps = cal.dateComponents([.hour, .minute], from: mid)
            var h = Double(comps.hour ?? 0) + Double(comps.minute ?? 0) / 60
            if h > 18 { h -= 24 }
            return h
        }
    }
}
