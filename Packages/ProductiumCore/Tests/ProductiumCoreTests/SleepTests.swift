import XCTest
@testable import ProductiumCore

/// v1.2 A5 / A6: nights from Health's raw samples, and reads that never wipe a night.
final class SleepNightTests: XCTestCase {
    let cal = Fx.cal
    /// Tuesday morning's night: Monday 22:00 onwards.
    let tue = Fx.mon(0, plusDays: 1)

    func s(_ h: Int, _ m: Int, _ h2: Int, _ m2: Int, _ stage: SleepSample.Stage, _ src: String, evening: Bool = true) -> SleepSample {
        let a = evening && h >= 18 ? Fx.mon(h, m) : Fx.mon(h, m, plusDays: 1)
        let b = evening && h2 >= 18 ? Fx.mon(h2, m2) : Fx.mon(h2, m2, plusDays: 1)
        return SleepSample(start: a, end: b, stage: stage, source: src)
    }

    func testWatchOnlyUsesAsleepStages() {
        let n = SleepNights.build([s(22, 40, 23, 0, .inBed, "watch"), s(23, 0, 3, 0, .asleep, "watch"), s(3, 0, 3, 20, .awake, "watch"),
                                   s(3, 20, 6, 50, .asleep, "watch")], day: tue, calendar: cal)!
        XCTAssertEqual(n.bed, Fx.mon(23))
        XCTAssertEqual(n.wake, Fx.mon(6, 50, plusDays: 1))
        XCTAssertEqual(n.minutes, 4 * 60 + 210, "the 20 minutes awake don't count")
        XCTAssertTrue(n.stagesKnown)
    }

    func testPhoneOnlyFallsBackToInBed() {
        let n = SleepNights.build([s(22, 30, 7, 0, .inBed, "iphone")], day: tue, calendar: cal)!
        XCTAssertEqual(n.minutes, 510)
        XCTAssertFalse(n.stagesKnown, "in bed (no stages)")
        XCTAssertEqual(n.source, "iphone")
    }

    func testBothSourcesPickTheBestOneNotTheUnion() {
        // The phone's in-bed runs late into the morning; the Watch has stages, so the Watch's night is used alone.
        let n = SleepNights.build([s(21, 0, 9, 30, .inBed, "iphone"), s(23, 10, 6, 40, .asleep, "watch"),
                                   s(23, 30, 1, 0, .asleep, "sleepapp")], day: tue, calendar: cal)!
        XCTAssertEqual(n.source, "watch")
        XCTAssertEqual(n.bed, Fx.mon(23, 10))
        XCTAssertEqual(n.wake, Fx.mon(6, 40, plusDays: 1))
    }

    func testNapIsSeparate() {
        let n = SleepNights.build([s(23, 0, 7, 0, .asleep, "watch"), s(13, 10, 13, 55, .asleep, "watch"),
                                   s(11, 0, 11, 10, .asleep, "watch")], day: tue, calendar: cal)!
        XCTAssertEqual(n.wake, Fx.mon(7, plusDays: 1), "the nap doesn't stretch the night")
        XCTAssertEqual(n.naps, [DateInterval(start: Fx.mon(13, 10, plusDays: 1), end: Fx.mon(13, 55, plusDays: 1))], "a 10-minute doze isn't a nap")
    }

    func testOvernightGapStaysOneNight() {
        let n = SleepNights.build([s(23, 0, 2, 0, .asleep, "watch"), s(2, 45, 7, 0, .asleep, "watch")], day: tue, calendar: cal)!
        XCTAssertEqual(n.bed, Fx.mon(23))
        XCTAssertEqual(n.wake, Fx.mon(7, plusDays: 1))
        XCTAssertEqual(n.minutes, 3 * 60 + 255)
        XCTAssertTrue(n.naps.isEmpty)
    }

    func testDaylightSavingNight() {
        // Fall back on Sunday 1 November 2026 in Vancouver: 23:00 to 7:00 is nine hours.
        let sun = cal.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let bed = cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23))!
        let wake = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 7))!
        let n = SleepNights.build([SleepSample(start: bed, end: wake, stage: .asleep, source: "watch")], day: sun, calendar: cal)!
        XCTAssertEqual(n.minutes, 540)
    }

    func testNothingUsableIsNil() {
        XCTAssertNil(SleepNights.build([], day: tue, calendar: cal))
        XCTAssertNil(SleepNights.build([s(23, 0, 23, 40, .asleep, "watch")], day: tue, calendar: cal), "under an hour isn't a night")
    }

    func testAReadThatComesBackEmptyNeverWipesANight() {
        let night = HealthDay(day: tue, steps: 900, sleepMinutes: 470, bedtime: Fx.mon(23), wake: Fx.mon(7, plusDays: 1),
                              sleepSource: .health)
        // Locked phone: steps read, sleep didn't.
        let merged = [night].merging(fresh: [HealthDay(day: tue, steps: 1500)], calendar: cal)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].sleepMinutes, 470)
        XCTAssertEqual(merged[0].steps, 1500)
        // A late Watch sync updates the night.
        let later = merged.merging(fresh: [HealthDay(day: tue, sleepMinutes: 480, bedtime: Fx.mon(22, 50), wake: Fx.mon(7, plusDays: 1))], calendar: cal)
        XCTAssertEqual(later[0].sleepMinutes, 480)
        XCTAssertEqual(later[0].bedtime, Fx.mon(22, 50))
        // Steps never go down within a day (a read before the Watch synced).
        XCTAssertEqual(later.merging(fresh: [HealthDay(day: tue, steps: 200)], calendar: cal)[0].steps, 1500)
    }

    func testNightsBecomeSleepEntriesThatOutrankThePlan() {
        let night = HealthDay(day: tue, sleepMinutes: 470, bedtime: Fx.mon(23, 30), wake: Fx.mon(7, 20, plusDays: 1), sleepSource: .health,
                              sleepDevice: "Apple Watch",
                              naps: [DateInterval(start: Fx.mon(14, plusDays: 1), end: Fx.mon(14, 40, plusDays: 1))])
        let planned = Entry(title: "Sleep", start: Fx.mon(22, 30), end: Fx.mon(7, plusDays: 1), category: CategoryTree.sleep,
                            alert: .wake, source: .plan)
        var es = [planned]
        let ids = EntryBuilder.sleep([night], entries: &es, now: Fx.mon(18, plusDays: 1), calendar: cal)
        XCTAssertEqual(ids.count, 2)
        es[es.firstIndex { $0.id == ids[0] }!].marks["2026-11-16"] = .confirmed
        EntryBuilder.sleep([night], entries: &es, now: Fx.mon(18, plusDays: 1), calendar: cal)
        XCTAssertEqual(es.count, 3, "a re-read replaces, it doesn't add")
        XCTAssertEqual(es.first { $0.id == ids[0] }?.marks["2026-11-16"], .confirmed, "marks survive a re-read")
        let slices = TimeLog.past(.plain(es), in: DateInterval(start: Fx.mon(22), end: Fx.mon(8, plusDays: 1)), now: Fx.mon(18, plusDays: 1), calendar: cal)
        XCTAssertEqual(slices.first { $0.entry?.source == .health }?.start, Fx.mon(23, 30))
        XCTAssertFalse(slices.contains { $0.entry?.source == .plan }, "v1.6 A5: the measured night replaces the planned Sleep")
    }

    func testEstimatedNightIsASensorEntryAndCheckInNightsArentDuplicated() {
        let est = HealthDay(day: tue, sleepMinutes: 450, bedtime: Fx.mon(23), wake: Fx.mon(6, 30, plusDays: 1), sleepSource: .motion)
        let told = HealthDay(day: Fx.mon(0, plusDays: 2), sleepMinutes: 450, bedtime: Fx.mon(23, plusDays: 1), wake: Fx.mon(6, 30, plusDays: 2),
                             sleepSource: .checkIns)
        var es: [Entry] = []
        EntryBuilder.sleep([est, told], entries: &es, now: Fx.mon(12, plusDays: 2), calendar: cal)
        XCTAssertEqual(es.map(\.source), [.sensor])
    }
    /// Pins each way `nightBase` finds a night, in order (v1.9 split).
    func testEachNightSourceInOrder() {
        func mark(_ at: Date, _ activity: String, _ phase: MarkerPhase) -> CheckIn {
            CheckIn(at: at, phrase: activity, activity: activity, category: .sleep, phase: phase)
        }
        let still = [MotionSpan(start: Fx.mon(23, plusDays: -1), end: Fx.mon(7, 10), kind: .stationary, confidence: 2)]
        func night(_ markers: [CheckIn] = [], motion: [MotionSpan] = [], phone: [Date] = [], awake: [Date] = [],
                   pickup: Date? = nil, charging: Date? = nil, planned: Date? = nil) -> String {
            guard let n = SleepEstimator.nightBase(morningOf: Fx.mon(0), health: nil, markers: markers, motion: motion, phoneUse: phone,
                                                   plannedWake: planned, sleepNeedMinutes: 540, calendar: cal, firstPickup: pickup,
                                                   charging: charging, awake: awake) else { return "nil" }
            return "\(n.source) \(TimeText.clock(n.bedtime, cal))-\(TimeText.clock(n.wake, cal)) \(n.phoneGap)"
        }
        let bed = mark(Fx.mon(22, 30, plusDays: -1), "bed", .start), woke = mark(Fx.mon(6, 50), "woke", .start)
        let out = [
            night([bed, woke], motion: still),
            night([woke], motion: still),
            night([woke]),
            night(phone: [Fx.mon(23, plusDays: -1), Fx.mon(6, 30)], awake: [Fx.mon(10)]),
            night(phone: [Fx.mon(23, plusDays: -1), Fx.mon(6, 30)], awake: [Fx.mon(3)]),
            night(motion: still, phone: [Fx.mon(23, 20, plusDays: -1), Fx.mon(6, 55)], awake: [Fx.mon(23, 10, plusDays: -1)]),
            night(motion: still, phone: [Fx.mon(23, 20, plusDays: -1), Fx.mon(7)], awake: [Fx.mon(3)]),
            night(motion: still, phone: [Fx.mon(23, plusDays: -1), Fx.mon(4)]),
            night(motion: still, pickup: Fx.mon(6, 40), charging: Fx.mon(22, 45, plusDays: -1)),
            night(pickup: Fx.mon(7), charging: Fx.mon(22, plusDays: -1)),
            night(pickup: Fx.mon(7, 30)),
            night(planned: Fx.mon(7)),
            night(),
        ]
        XCTAssertEqual(out.joined(separator: "\n"), """
        checkIns 22:30-6:50 false
        checkIns 23:00-6:50 false
        plan 21:50-6:50 false
        motion 23:00-6:30 true
        nil
        motion 23:20-6:55 true
        motion 3:00-7:00 false
        motion 23:00-7:10 false
        motion 23:00-6:40 false
        motion 22:00-7:00 false
        motion 22:30-7:30 false
        plan 22:00-7:00 false
        nil
        """)
    }

    func testPhoneGapLogsWithoutSleepQuestion() throws {
        let day = Fx.mon(0)
        let now = Fx.mon(9)
        let bed = Fx.mon(23, 30, plusDays: -1), wake = Fx.mon(7, 30)
        let health = SleepEstimator.fill([], days: [day], markers: [], motion: [], phoneUse: [bed, wake], sleepNeedMinutes: 540, calendar: cal)
        var entries: [Entry] = []
        EntryBuilder.sleep(health, entries: &entries, now: now, calendar: cal)
        XCTAssertEqual(entries.first?.start, bed)
        XCTAssertEqual(entries.first?.end, wake)
        XCTAssertNil(TrackPrompts.sleepQuestion(entries: entries, now: now, log: PromptLog(), calendar: cal))
    }

    func testTheEstimatedNightStartsAfterYouStoppedBeingUp() {
        let cal = Fx.cal
        let morning = Fx.mon(0, plusDays: 1)
        let still = MotionSpan(start: Fx.mon(22, 55), end: Fx.mon(7, 33, plusDays: 1), kind: .stationary, confidence: 2)
        let uses = [Fx.mon(0, 19, plusDays: 1), Fx.mon(1, 7, plusDays: 1), Fx.mon(1, 12, plusDays: 1)]
        let n = SleepEstimator.night(morningOf: morning, health: nil, markers: [], motion: [still], phoneUse: uses, plannedWake: nil,
                                     sleepNeedMinutes: 450, calendar: cal, awake: [Fx.mon(1, 5, plusDays: 1)])
        XCTAssertEqual(n?.bedtime, Fx.mon(1, 12, plusDays: 1), "after the work tracked until 1:05 and the phone at 1:12")
        let plain = SleepEstimator.night(morningOf: morning, health: nil, markers: [], motion: [still], phoneUse: uses, plannedWake: nil,
                                         sleepNeedMinutes: 450, calendar: cal)
        XCTAssertEqual(plain?.bedtime, Fx.mon(22, 55), "a pickup alone is a wake-up, not a later bedtime")
    }
}

final class RealNightTests: XCTestCase {
    func night(_ title: String = "Sleep", hours: Double, source: EntrySource = .you) -> Entry {
        Entry(title: title, start: Fx.mon(23), end: Fx.mon(23).addingTimeInterval(hours * 3600), category: CategoryTree.sleep,
              source: source, createdAt: Fx.mon(23))
    }

    func testOneFilterForARealNight() {
        let now = Fx.mon(12, plusDays: 1)
        XCTAssertTrue(SleepNights.isRealNight(night(hours: 8), now: now, calendar: Fx.cal))
        XCTAssertFalse(SleepNights.isRealNight(night(hours: 8), now: Fx.mon(23, 30), calendar: Fx.cal), "not over yet")
        XCTAssertFalse(SleepNights.isRealNight(night(hours: 8, source: .plan), now: now, calendar: Fx.cal))
        XCTAssertFalse(SleepNights.isRealNight(night("Nap", hours: 4), now: now, calendar: Fx.cal))
        XCTAssertFalse(SleepNights.isRealNight(night(hours: 2), now: now, calendar: Fx.cal))
        XCTAssertTrue(SleepNights.isRealNight(night(hours: 2), now: now, calendar: Fx.cal, titledAnyLength: true))
        var skipped = night(hours: 8)
        skipped.marks[DayKeys.key(skipped.start, Fx.cal)] = .skipped
        XCTAssertFalse(SleepNights.isRealNight(skipped, now: now, calendar: Fx.cal))
        XCTAssertEqual(SleepEstimator.yours([night(hours: 8), night(hours: 8, source: .health)], calendar: Fx.cal, now: now).count, 1)
    }
}

final class SleepTests: XCTestCase {
    let cal = Fx.cal

    func testStillnessThenPlanAndHealthWins() {
        let still = MotionTimeline.spans([MotionSample(at: Fx.mon(0, -60), kind: .stationary, confidence: 2),
                                          MotionSample(at: Fx.mon(7, 10), kind: .walking, confidence: 2)], until: Fx.mon(8))
        let phone = [Fx.mon(0, -30), Fx.mon(7)]
        let n = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, phoneUse: phone,
                                     plannedWake: nil, sleepNeedMinutes: 540, calendar: cal)
        XCTAssertEqual(n?.source, .motion)
        XCTAssertEqual(n?.bedtime, Fx.mon(0, -30), "the last scroll before the stillness")
        XCTAssertEqual(n?.wake, Fx.mon(7))
        let measured = HealthDay(day: Fx.mon(0), sleepMinutes: 480, wake: Fx.mon(7, 30))
        XCTAssertEqual(SleepEstimator.night(morningOf: Fx.mon(0), health: measured, markers: [], plannedWake: nil,
                                            sleepNeedMinutes: 540, calendar: cal)?.source, .health)
        XCTAssertEqual(SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], plannedWake: Fx.mon(7),
                                            sleepNeedMinutes: 540, calendar: cal)?.source, .plan)
        XCTAssertNil(SleepEstimator.fill([], days: [Fx.mon(0)], markers: [], motion: [], phoneUse: [], sleepNeedMinutes: 540,
                                         calendar: cal).first?.sleepMinutes)
    }
}

/// v1.1 H4: first pickup, charging and night activity feed the sleep estimate.
final class SleepSignalTests: XCTestCase {
    let cal = Fx.cal
    var still: [MotionSpan] {
        MotionTimeline.spans([MotionSample(at: Fx.mon(0, -90), kind: .stationary, confidence: 2),
                              MotionSample(at: Fx.mon(7, 40), kind: .walking, confidence: 2)], until: Fx.mon(9))
    }

    func testFirstPickupPullsTheWakeEarlierButNeverLater() {
        let a = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, plannedWake: nil,
                                     sleepNeedMinutes: 540, calendar: cal, firstPickup: Fx.mon(6, 45))
        XCTAssertEqual(a?.wake, Fx.mon(6, 45))
        let b = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, plannedWake: nil,
                                     sleepNeedMinutes: 540, calendar: cal, firstPickup: Fx.mon(9))
        XCTAssertEqual(b?.wake, Fx.mon(7, 40), "a later pickup says nothing about waking")
    }

    func testFirstPickupAloneMakesAnEstimateAndChargingStartsTheNight() {
        let a = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: [], plannedWake: nil,
                                     sleepNeedMinutes: 540, calendar: cal, firstPickup: Fx.mon(7), charging: Fx.mon(22, plusDays: -1))
        XCTAssertEqual(a?.source, .motion)
        XCTAssertEqual(a?.bedtime, Fx.mon(22, plusDays: -1))
        XCTAssertEqual(a?.minutes, 540)
        let none = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: [], plannedWake: nil,
                                        sleepNeedMinutes: 540, calendar: cal, firstPickup: Fx.mon(14))
        XCTAssertNil(none, "an afternoon pickup isn't a wake")
        let plug = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, plannedWake: nil,
                                        sleepNeedMinutes: 540, calendar: cal, charging: Fx.mon(0, -100))
        XCTAssertEqual(plug?.bedtime, Fx.mon(0, -90), "stillness started after the plug-in")
    }

    func testNightActivityTakesTimeOffTheNight() {
        let burstsAtTwo = [Fx.mon(2, 0), Fx.mon(2, 5), Fx.mon(4, 30)]
        let n = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, phoneUse: burstsAtTwo, plannedWake: nil,
                                     sleepNeedMinutes: 540, calendar: cal)
        let plain = SleepEstimator.night(morningOf: Fx.mon(0), health: nil, markers: [], motion: still, plannedWake: nil,
                                         sleepNeedMinutes: 540, calendar: cal)
        XCTAssertEqual(n?.awakeMinutes, 20, "two bursts (2:00 and 2:05 are one)")
        XCTAssertEqual((plain?.minutes ?? 0) - (n?.minutes ?? 0), 20 + 0)
    }
}

final class DSTSleepTests: XCTestCase {
    let cal = Fx.cal

    func night(_ morning: Date, phone: [Date] = [], pickup: Date? = nil, motion: [MotionSpan] = []) -> SleepNight? {
        SleepEstimator.nightBase(morningOf: morning, health: nil, markers: [], motion: motion, phoneUse: phone, plannedWake: nil,
                                 sleepNeedMinutes: 540, calendar: cal, firstPickup: pickup, charging: nil)
    }

    /// A night's window is 18:00 the evening before to 14:00 on the clock, a wake from 3:00, a first pickup before 12:00.
    func testNightWindowsStayOnTheClock() {
        XCTAssertEqual(night(Fx.at(2026, 11, 1), pickup: Fx.at(2026, 11, 1, 11, 30))?.wake, Fx.at(2026, 11, 1, 11, 30))
        XCTAssertNil(night(Fx.at(2026, 3, 8), pickup: Fx.at(2026, 3, 8, 12, 30)))
        XCTAssertEqual(night(Fx.at(2026, 3, 8), phone: [Fx.at(2026, 3, 7, 22), Fx.at(2026, 3, 8, 3, 30)])?.wake, Fx.at(2026, 3, 8, 3, 30))
        let still = MotionSpan(start: Fx.at(2026, 11, 1, 11, 30), end: Fx.at(2026, 11, 1, 14, 40), kind: .stationary, confidence: 2)
        XCTAssertEqual(MotionTimeline.overnightStill([still], morningOf: Fx.at(2026, 11, 1), calendar: cal), still)
        XCTAssertEqual(Days.clock(Fx.at(2026, 3, 8, 12), hours: -6, cal), Fx.at(2026, 3, 7, 18))
        XCTAssertEqual(Days.clock(Fx.at(2026, 3, 8, 12), hours: 14, cal), Fx.at(2026, 3, 8, 14))
        XCTAssertEqual(Days.clock(Fx.at(2026, 10, 31, 12), hours: 27, cal), Fx.at(2026, 11, 1, 3))
    }
}
