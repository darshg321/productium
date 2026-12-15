import XCTest
@testable import ProductiumCore

final class AppServiceLogicTests: XCTestCase {
    func testNotificationActionIdsAreTheRegisteredOnes() {
        let ids = NotificationAction.fixed.map(\.id) + [NotificationAction.track(2).id, NotificationAction.mood(5).id,
                                                        NotificationAction.feel(.drained).id]
        XCTAssertEqual(ids, ["focus.start", "focus.snooze", "task.notToday", "scroll.yes", "scroll.stop", "scroll.gap", "item.focus",
                             "item.done", "end.tomorrow", "run.pause", "sleep.yes", "sleep.reply", "reply", "track.reply", "q.yes",
                             "q.sick", "q.noSchool", "q.skipped", "q.reply", "track.2", "mood5", "feel.drained"])
        XCTAssertNil(NotificationAction(id: "feel.sleepy"))
        for id in ids { XCTAssertEqual(NotificationAction(id: id)?.id, id) }
        XCTAssertEqual(NotificationAction(id: "track.reply"), .trackReply)
        XCTAssertNil(NotificationAction(id: "com.apple.UNNotificationDefaultActionIdentifier"))
        XCTAssertNil(NotificationAction(id: "track.x"))
        XCTAssertTrue(NotificationAction.questionNoSchool.isQuestion)
        XCTAssertFalse(NotificationAction.sleepReply.isQuestion)
    }

    func testNowActionRoundTrips() {
        XCTAssertEqual(NowAction("stop"), NowAction(.stop))
        XCTAssertEqual(NowAction(.stop).raw, "stop")
        XCTAssertEqual(NowAction(.start, "Homework").raw, "start:Homework")
        XCTAssertEqual(NowAction("start:Bio: chapter 3"), NowAction(.start, "Bio: chapter 3"))
        XCTAssertEqual(NowAction("mood:3"), NowAction(.mood, "3"))
        XCTAssertNil(NowAction("extend:x:10"))
        let a = NowAction(NowAction.answer("q1", "No school: holiday").raw)?.answer
        XCTAssertEqual(a?.questionId, "q1")
        XCTAssertEqual(a?.text, "No school: holiday")
        XCTAssertEqual(NowButton(NowAction(.done, "abc"), "Done").action, "done:abc")
    }

    func testCalendarDeadlineKindFromTitle() {
        XCTAssertEqual(CalendarDeadlines.kind(title: "Chem Midterm"), .test)
        XCTAssertEqual(CalendarDeadlines.kind(title: "Test: Unit 4"), .test)
        XCTAssertEqual(CalendarDeadlines.kind(title: "Bio quiz"), .quiz)
        XCTAssertEqual(CalendarDeadlines.kind(title: "English essay due"), .essay)
        XCTAssertEqual(CalendarDeadlines.kind(title: "UBC application deadline"), .application)
        XCTAssertEqual(CalendarDeadlines.kind(title: "Science project due"), .project)
        XCTAssertEqual(CalendarDeadlines.kind(title: "Math worksheet due"), .assignment)
        XCTAssertNil(CalendarDeadlines.kind(title: "Dentist"))
        XCTAssertNil(CalendarDeadlines.kind(title: "Contest prep"), "\"test\" inside a word isn't a test")
    }

    func testFreeDayMidpointsSkipSchoolDaysAndWrapBeforeMidnight() {
        let cal = Fx.cal
        let days = [
            HealthDay(day: cal.startOfDay(for: Fx.mon(0)), bedtime: Fx.mon(23, plusDays: -1), wake: Fx.mon(7)),
            HealthDay(day: cal.startOfDay(for: Fx.mon(0, plusDays: 5)), bedtime: Fx.mon(23, plusDays: 4), wake: Fx.mon(7, plusDays: 5)),
            HealthDay(day: cal.startOfDay(for: Fx.mon(0, plusDays: 6)), bedtime: Fx.mon(21, plusDays: 5), wake: Fx.mon(1, plusDays: 6)),
            HealthDay(day: cal.startOfDay(for: Fx.mon(0, plusDays: 6)), sleepMinutes: 480),
        ]
        XCTAssertEqual(LearnedModel.freeDaySleepMidpoints(days, schoolDays: [2, 3, 4, 5, 6], calendar: cal), [3, -1])
    }
}
