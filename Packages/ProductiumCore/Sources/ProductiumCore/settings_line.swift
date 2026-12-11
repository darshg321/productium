import Foundation

extension Preferences {
    /// "school days Mon–Fri, sleep need 8h, …": the settings line the Box reads.
    public func settingsLine(buttons: [String], calendar cal: Calendar) -> String {
        let names = cal.shortWeekdaySymbols
        let days = schoolDays.sorted()
        func name(_ d: Int) -> String { names[(d - 1) % 7] }
        var contiguous = days.count > 2
        for (x, y) in zip(days, days.dropFirst()) where y != x + 1 { contiguous = false }
        let school = days.isEmpty ? "none" : contiguous ? "\(name(days.first!))–\(name(days.last!))" : days.map(name).joined(separator: ", ")
        func hours(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)h" : String(format: "%.1fh", Double(m) / 60) }
        return "school days \(school), sleep need \(hours(sleepNeedMinutes)), sleep floor \(hours(sleepFloorMinutes)), "
            + "wake \(autoWake ? "worked back from the first class, else " : "")\(schoolDayWake.label) on school days, \(freeDayWake.label) on free days, "
            + "assumeRoutines \(assumeRoutines != false), planSleep \(planSleep != false), notifications \(nudges.level.rawValue), "
            + "start buttons: " + buttons.joined(separator: ", ")
    }
}
