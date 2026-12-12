import AppIntents
import ProductiumCore

enum Friction {
    static let graceMinutes = ScrollFriction.graceMinutes

    static var inGrace: Bool {
        ScrollFriction.inGrace(until: LocalStore.defaults.double(forKey: LocalStore.Key.frictionGraceUntil), now: Date())
    }

    static func opened(_ app: String, kind: AppKind = .scrolling) -> Bool {
        let pause = !inGrace
        let wasOpen = log.open?.isScrolling ?? false
        let measures = update { $0.opened(app, at: Date(), paused: pause, calendar: .current, kind: kind); return $0.measuresClosing }
        if ScrollFriction.startsCheckIns(paused: pause, measuresClosing: measures, wasScrolling: wasOpen) { scheduleNextCheckIn() }
        return pause
    }

    static func grant(minutes: Int = graceMinutes) {
        LocalStore.defaults.set(Date().addingTimeInterval(Double(minutes) * 60).timeIntervalSince1970,
                                  forKey: LocalStore.Key.frictionGraceUntil)
        LocalStore.defaults.set(0, forKey: LocalStore.Key.scrollCheckInIndex)
        scheduleNextCheckIn()
    }

    @discardableResult
    static func closed(_ app: String? = nil) -> Int {
        let mins = update { $0.closed(app, at: Date()) }
        NotificationService.cancelScrollCheckIns()
        return mins
    }

    @discardableResult
    static func closed(_ kind: AppKind, app: String?) -> Int {
        let mins = update { $0.closed(kind, app: app, at: Date()) }
        if kind.isScrolling { NotificationService.cancelScrollCheckIns() }
        return mins
    }

    /// v1.6 G7: when the pause automation last opened Productium; that opening doesn't end the session it paused.
    nonisolated(unsafe) static var pausedAt = Date.distantPast

    static func ended(by source: ScrollSession.EndSource) {
        guard update({ $0.ended(by: source, at: Date()) }) != nil else { return }
        NotificationService.cancelScrollCheckIns()
    }

    static func scheduleNextCheckIn() {
        let i = LocalStore.defaults.integer(forKey: LocalStore.Key.scrollCheckInIndex)
        guard let next = ScrollFriction.nextCheckIn(index: i, steps: checkInMinutes) else { return }
        NotificationService.scheduleScrollCheckIn(after: next.wait, total: next.total, last: next.last)
        update { $0.checkInSent(at: Date().addingTimeInterval(Double(next.wait) * 60)) }
        LocalStore.defaults.set(next.nextIndex, forKey: LocalStore.Key.scrollCheckInIndex)
    }

    static func answered(stillScrolling: Bool) {
        let open = update { $0.checkInAnswered(stillScrolling: stillScrolling, at: Date()) }
        if ScrollFriction.continuesCheckIns(open: open, stillScrolling: stillScrolling) { scheduleNextCheckIn() } else { NotificationService.cancelScrollCheckIns() }
    }

    @discardableResult
    static func update<T>(_ change: (inout ScrollLog) -> T) -> T {
        var l = log
        let result = change(&l)
        log = l
        return result
    }

    static var checkInMinutes: [Int] {
        LocalStore.defaults.array(forKey: LocalStore.Key.scrollCheckIns) as? [Int] ?? NudgeLevel.standard.scrollCheckIns
    }

    static var log: ScrollLog {
        get {
            guard let d = LocalStore.defaults.data(forKey: LocalStore.Key.scrollLog),
                  let l = try? JSONDecoder().decode(ScrollLog.self, from: d) else { return ScrollLog() }
            return l
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { LocalStore.defaults.set(d, forKey: LocalStore.Key.scrollLog) }
        }
    }
}
