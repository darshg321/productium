import XCTest
@testable import ProductiumCore

// v1.2 O6 / O8: the box's operations, approval instead of refusal, and Undo.
final class BoxRiskTests: XCTestCase {
    func testConfirmingYourOwnTimeIsNeverHeld() {
        let e = Entry(title: "Reviews", start: Fx.mon(15), end: Fx.mon(16, 5), category: CategoryTree.unlabelled, source: .you, createdAt: Fx.mon(16, 5))
        var s = BoxState(entries: [e])
        let r = BoxApplier.apply([BoxOp(.entry, .change, ref: EntryRef.entry(e.id), BoxFields(end: "16:12")),
                                  BoxOp(.entry, .confirm, ref: EntryRef.entry(e.id, occurrence: "2026-11-16"))], to: &s, now: Fx.mon(16, 12), calendar: Fx.cal)
        XCTAssertTrue(r.held.isEmpty, "\(r.held.map(\.why))")
        XCTAssertEqual(s.entries[0].marks["2026-11-16"], .confirmed)
        let gone = BoxApplier.apply([BoxOp(.entry, .skip, ref: EntryRef.entry(e.id))], to: &s, now: Fx.mon(16, 12), calendar: Fx.cal)
        XCTAssertEqual(gone.held.count, 1, "skipping over an hour you logged still asks")
    }

    func testConfirmingAPlannedRoutine() {
        let p = Entry(title: "Dinner", start: Fx.mon(18), end: Fx.mon(18, 30), category: CategoryTree.unlabelled, source: .plan, createdAt: Fx.mon(8))
        var s = BoxState()
        s.planned = [p]
        let r = BoxApplier.apply([BoxOp(.entry, .confirm, ref: EntryRef.entry(p.id))], to: &s, now: Fx.mon(19), calendar: Fx.cal, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.planned[0].marks["2026-11-16"], .confirmed)
    }
}

final class BoxOpsTests: XCTestCase {
    let cal = Fx.cal
    let now = Fx.mon(18)

    func apply(_ ops: [BoxOp], _ s: inout BoxState, at: Date? = nil, approved: Bool = false) -> BoxReceipt {
        BoxApplier.apply(ops, to: &s, now: at ?? now, calendar: cal, approved: approved)
    }

    func testDoneClosesLastStepAndParentAndUndoRestoresBoth() {
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(21))
        let step = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(20), parentId: parent.id)
        let running = Entry(title: step.title, start: Fx.mon(17, 40), end: nil, category: CategoryTree.studying,
                            taskId: step.id, source: .you, createdAt: Fx.mon(17, 40))
        let plan = Entry(title: step.title, start: Fx.mon(19), end: Fx.mon(19, 30), category: CategoryTree.studying,
                         taskId: step.id, source: .plan, createdAt: Fx.mon(8))
        let done = BoxOp(.task, .done, ref: Ref.task(step.id))
        for approved in [false, true] {
            var s = BoxState(entries: [running], items: [parent, step])
            s.planned = [plan]
            let r = apply([done], &s, approved: approved)
            XCTAssertTrue(r.problems.isEmpty)
            XCTAssertTrue(s.items.allSatisfy(\.isDone))
            XCTAssertEqual(Set(s.taskHistory.records.map(\.id)), Set([step.id, parent.id]))
            XCTAssertEqual(s.entries.first?.end, now)
            XCTAssertTrue(s.planned.isEmpty)
            _ = apply([done], &s, approved: approved)
            BoxApplier.undo(r, in: &s)
            XCTAssertEqual(Set(s.items), Set([parent, step]))
            XCTAssertEqual(s.entries, [running])
            XCTAssertEqual(s.planned, [plan])
            XCTAssertTrue(s.taskHistory.records.isEmpty)
        }
    }

    func testDroppingStopsWorkAndReopeningRemovesHistory() {
        let item = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(20))
        let running = Entry(title: item.title, start: Fx.mon(17, 40), end: nil, category: CategoryTree.studying,
                            taskId: item.id, source: .you, createdAt: Fx.mon(17, 40))
        var s = BoxState(entries: [running], items: [item])
        let ref = Ref.task(item.id)
        _ = apply([BoxOp(.task, .drop, ref: ref, BoxFields(note: "No longer needed"))], &s)
        XCTAssertEqual(s.items.first?.state, .dropped)
        XCTAssertEqual(s.entries.first?.end, now)
        XCTAssertEqual(s.taskHistory.records.first?.outcome, .partly)
        XCTAssertEqual(s.taskHistory.records.first?.why, "No longer needed")

        let r = apply([BoxOp(.task, .change, ref: ref, BoxFields(text: "reopen"))], &s)
        XCTAssertEqual(s.items, [item])
        XCTAssertTrue(s.taskHistory.records.isEmpty)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.items.first?.state, .dropped)
        XCTAssertEqual(s.taskHistory.records.first?.why, "No longer needed")
    }

    func testLogPastTimeIntoANewLeaf() {
        var s = BoxState()
        let r = apply([BoxOp(.entry, .add, BoxFields(title: "Volleyball", start: "15:00", end: "17:00",
                                                     category: "Work › Extracurricular › Volleyball"))], &s)
        XCTAssertEqual(s.categories.pathText(s.entries[0].category), "Work › Extracurricular › Volleyball")
        XCTAssertEqual(s.entries[0].minutes(), 120)
        XCTAssertTrue(r.lines.contains("New category Work › Extracurricular › Volleyball"), r.lines.description)
        _ = apply([BoxOp(.entry, .add, BoxFields(title: "x", start: "10:00", end: "10:30", category: "A › B › C › D"))], &s)
        XCTAssertEqual(s.categories.depth(s.entries.last!.category), 3, "no fourth level")
    }

    func testPastIsEditableAndBigLossesAskFirst() {
        var s = BoxState()
        _ = apply([BoxOp(.entry, .add, BoxFields(title: "Homework", start: "13:00", end: "16:00"))], &s)
        let ref = EntryRef.entry(s.entries[0].id)
        // A small correction just happens.
        _ = apply([BoxOp(.entry, .change, ref: ref, BoxFields(start: "13:30", end: "16:00"))], &s)
        XCTAssertEqual(s.entries[0].start, Fx.mon(13, 30))
        // Removing 2.5 hours you logged waits for Approve.
        let r = apply([BoxOp(.entry, .remove, ref: ref)], &s)
        XCTAssertEqual(r.held.count, 1)
        XCTAssertEqual(s.entries.count, 1)
        _ = apply(r.held.map(\.op), &s, approved: true)
        XCTAssertTrue(s.entries.isEmpty)
    }

    func testBareTimeInAChangeKeepsTheEntrysDay() {
        var s = BoxState()
        _ = apply([BoxOp(.entry, .add, BoxFields(title: "See Mr B", start: "09:38", end: "10:00", day: DayKeys.key(Fx.mon(0, plusDays: 1), cal)))], &s)
        let ref = EntryRef.entry(s.entries[0].id)
        let r = apply([BoxOp(.entry, .change, ref: ref, BoxFields(end: "09:53"))], &s)
        XCTAssertTrue(r.problems.isEmpty, r.problems.description)
        XCTAssertEqual(s.entries[0].end, Fx.mon(9, 53, plusDays: 1))
    }

    func testCalendarChangeBecomesYourOwnEntry() {
        let club = Entry(id: Entry.calendarId("ek1"), title: "CS Club", start: Fx.mon(11, 10, plusDays: 1), end: Fx.mon(12, plusDays: 1),
                         category: CategoryTree.unlabelled, source: .calendar)
        var s = BoxState(entries: [club])
        let ref = EntryRef.entry(club.id)
        _ = apply([BoxOp(.entry, .change, ref: ref, BoxFields(start: "2026-11-17 12:00"))], &s)
        XCTAssertEqual(s.entries[0].marks["2026-11-17"], .skipped)
        XCTAssertEqual(s.entries.count, 2)
        XCTAssertEqual(s.entries[1].source, .you)
        XCTAssertEqual(s.entries[1].start, Fx.mon(12, plusDays: 1))
        var t = BoxState(entries: [club])
        let r = apply([BoxOp(.entry, .remove, ref: ref)], &t)
        XCTAssertEqual(t.entries[0].marks["2026-11-17"], .skipped, "removing a calendar event hides it")
        XCTAssertTrue(r.lines[0].contains("still in Calendar"))
    }

    func testOneOccurrenceOfASeries() {
        let school = Entry(title: "School", start: Fx.mon(8, 30), end: Fx.mon(15), category: CategoryTree.school,
                           repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        var s = BoxState(entries: [school])
        _ = apply([BoxOp(.entry, .change, ref: EntryRef.entry(school.id, occurrence: "2026-11-19"), BoxFields(start: "2026-11-19 10:00"))], &s)
        XCTAssertEqual(s.entries[0].marks["2026-11-19"], .skipped)
        XCTAssertEqual(s.entries[1].start, Fx.mon(10, plusDays: 3))
        XCTAssertEqual(s.entries[1].end, Fx.mon(16, 30, plusDays: 3), "a move keeps the length")
        _ = apply([BoxOp(.entry, .skip, BoxFields(day: "2026-11-20", category: "School"))], &s)
        XCTAssertEqual(s.dayRules.labels[Days.noSchoolLabel], ["2026-11-20"])
        let r = apply([BoxOp(.entry, .remove, ref: EntryRef.entry(school.id))], &s)
        XCTAssertEqual(r.held.first?.why, "Removes “School” every time it repeats")
    }

    func testAlarmsWaitForApproval() {
        var s = BoxState()
        let r = apply([BoxOp(.entry, .add, BoxFields(title: "Bus", start: "07:40", end: "08:00", day: "2026-11-17", alert: "alarm:15"))], &s)
        XCTAssertTrue(s.entries.isEmpty)
        XCTAssertEqual(r.held.count, 1)
        _ = apply(r.held.map(\.op), &s, approved: true)
        XCTAssertEqual(s.entries[0].alert?.approved, true)
    }

    func testUndo() {
        let school = Entry(title: "School", start: Fx.mon(8, 30), end: Fx.mon(15), category: CategoryTree.school,
                           repeats: .weekly([2, 3, 4, 5, 6]), source: .you)
        var s = BoxState(entries: [school], items: [WorkItem(title: "Essay", kind: .essay, due: Fx.mon(20, plusDays: 3))])
        let before = s
        let r = apply([
            BoxOp(.rule, .add, BoxFields(repeats: .weekdays([1, 2, 3, 4, 5]), text: "Mum takes the phone at 10 on school nights",
                                         limits: PlannerLimits(noStudyAfter: TimeOfDay(21, 45)))),
            BoxOp(.entry, .skip, BoxFields(day: "2026-11-20", category: "school")),
            BoxOp(.entry, .add, BoxFields(title: "Trip", start: "2026-11-20 09:00", end: "2026-11-20 17:00", category: "Free Time › Trips")),
            BoxOp(.task, .change, ref: Ref.task(before.items[0].id), BoxFields(minutes: 15)),
            BoxOp(.task, .add, BoxFields(title: "Read", due: "2026-11-19 23:59", minutes: 30)),
        ], &s)
        XCTAssertTrue(r.problems.isEmpty, r.problems.description)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.rules, before.rules)
        XCTAssertEqual(s.entries, before.entries)
        XCTAssertEqual(s.items, before.items)
        XCTAssertEqual(s.categories, before.categories)
        XCTAssertEqual(s.dayRules, before.dayRules)
    }

    // MARK: Every prompt in the 2026-11-18 backup, as the ops Sonnet should send

    /// Wed 18 Nov 2026 in Toronto, where the backup was made.
    func at(_ h: Int, _ m: Int = 0, day: Int = 18) -> Date {
        Fx.toronto.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
    }

    func testBackupPromptsAreExpressible() {
        let cal = Fx.toronto
        var s = BoxState(entries: [Entry(id: Entry.calendarId("cs"), title: "CS Club Meeting", start: at(11, 10, day: 19),
                                         end: at(12, day: 19), category: CategoryTree.unlabelled, source: .calendar)])
        func run(_ t: Date, _ ops: [BoxOp], approved: Bool = false) -> BoxReceipt {
            let r = BoxApplier.apply(ops, to: &s, now: t, calendar: cal, approved: approved)
            XCTAssertTrue(r.problems.isEmpty, "\(ops): \(r.problems)")
            XCTAssertTrue(r.held.isEmpty, "\(ops): held \(r.held.map(\.why))")
            return r
        }
        func task(_ title: String) -> String {
            guard let t = s.items.first(where: { $0.title.hasPrefix(title) }) else { XCTFail("no task \(title): \(s.items.map(\.title))"); return "t0000" }
            return Ref.task(t.id)
        }
        func entry(_ title: String) -> String {
            guard let e = s.entries.first(where: { $0.title.hasPrefix(title) }) else { XCTFail("no entry \(title)"); return "e0000" }
            return EntryRef.entry(e.id)
        }

        // "today add task make brag sheet for physics teacher rec, write claim for english practice"
        _ = run(at(13, 40), [BoxOp(.task, .add, BoxFields(title: "Brag sheet for physics teacher rec", due: "23:59", minutes: 45)),
                             BoxOp(.task, .add, BoxFields(title: "English claim", due: "23:59", minutes: 30))])
        // "dinner 7:30": time, not a setting.
        _ = run(at(13, 40), [BoxOp(.entry, .add, BoxFields(title: "Dinner", start: "19:30", end: "20:00", category: "Essentials › Meals",
                                                           repeats: .weekdays(Set(1...7))))])
        // "change english to full practice essay today 1.5h, 1h valorant at night with a friend, 30m frankenstein"
        _ = run(at(13, 56), [BoxOp(.task, .change, ref: task("English claim"), BoxFields(title: "English practice essay", minutes: 90)),
                             BoxOp(.entry, .add, BoxFields(title: "Valorant with friend", start: "21:30", end: "22:30", category: "Free Time › Gaming")),
                             BoxOp(.task, .add, BoxFields(title: "Read Frankenstein", due: "23:59", minutes: 30, kind: "reading", difficulty: 1))])
        // "do dayoneof video reviews today, about 15 mins" (and the rename after)
        _ = run(at(13, 58), [BoxOp(.task, .add, BoxFields(title: "Dayoneof video reviews", due: "23:59", minutes: 15, difficulty: 1))])
        // The timetable, odd and even dates, in one turn: what took v1.1 three turns and failed once.
        let odd = DayRule.all([.weekdays([2, 3, 4, 5, 6]), .dateParity(odd: true)])
        let even = DayRule.all([.weekdays([2, 3, 4, 5, 6]), .dateParity(odd: false)])
        func period(_ t: String, _ a: String, _ b: String, _ r: DayRule, open: Bool = false) -> BoxOp {
            BoxOp(.entry, .add, BoxFields(title: t, start: a, end: b, day: "2026-11-18", category: "School › \(t)", repeats: r, open: open))
        }
        _ = run(at(14, 4), [period("Math", "08:26", "09:38", odd), period("Spare", "09:38", "10:58", odd, open: true),
                            period("Lunch", "10:58", "12:13", odd, open: true), period("English", "12:13", "13:26", odd),
                            period("Data", "13:26", "14:46", odd),
                            period("Spare", "08:26", "09:46", even, open: true), period("Math", "09:46", "10:58", even),
                            period("English", "10:58", "12:11", even), period("Lunch", "12:11", "13:26", even, open: true),
                            period("Data", "13:26", "14:46", even)])
        XCTAssertEqual(s.categories.children(CategoryTree.school).count, 5)
        // "english presentation on 25th: finish frankenstein (pg 30), annotated bibliography, presentation, practice"
        // + "no more than 45m reading a day" + "bibliography can be done without finishing reading": one reading task.
        _ = run(at(14, 19), [BoxOp(.task, .change, ref: task("Read Frankenstein"),
                                   BoxFields(title: "Finish Frankenstein (from pg 30)", due: "2026-11-24 23:59", minutes: 225, maxMinutesPerDay: 45)),
                             BoxOp(.task, .add, BoxFields(title: "Annotated bibliography", due: "2026-11-23 23:59", minutes: 120)),
                             BoxOp(.task, .add, BoxFields(title: "Create English presentation", due: "2026-11-24 23:59", minutes: 120)),
                             BoxOp(.task, .add, BoxFields(title: "Practice English presentation", due: "2026-11-25 08:00", minutes: 60))])
        // "data quiz monday, 6.1-6.3, 2h" + "you already have data period time so that's when it is": due at the class.
        let dataMonday = Days.on(at(0, day: 23), s.entries, now: at(14, 22), calendar: cal).first { $0.title == "Data" }!
        _ = run(at(14, 22), [BoxOp(.task, .add, BoxFields(title: "Data quiz 6.1–6.3", topics: ["6.1", "6.2", "6.3"],
                                                         due: ISO8601DateFormatter().string(from: dataMonday.start), minutes: 120, kind: "quiz"))])
        XCTAssertEqual(s.items.last?.due, at(13, 26, day: 23))
        // "spare periods should be used for easy work": already true (open time takes light work); mark the easy ones.
        _ = run(at(14, 23), [BoxOp(.task, .change, ref: task("Finish Frankenstein"), BoxFields(difficulty: 1))])
        // "no cs club meeting tomorrow": a calendar event, skipped.
        _ = run(at(14, 24), [BoxOp(.entry, .skip, ref: entry("CS Club"))])
        // "need to see mr barnhardt period 2 tomorrow in portable 8" then "only 15 mins"
        _ = run(at(14, 50), [BoxOp(.entry, .add, BoxFields(title: "See Mr Barnhardt, portable 8", start: "09:38", end: "09:53", day: "2026-11-19"))])
        // "back home log my end of school to now as usual walk time"
        _ = run(at(15, 5), [BoxOp(.entry, .add, BoxFields(title: "Walk home", start: "14:46", end: "15:05", category: "travel"))])
        // "starting dayoneof review" … "done dayoneof review" … "actually i just finished just now"
        _ = run(at(15, 7), [BoxOp(.task, .start, ref: task("Dayoneof"))])
        _ = run(at(15, 57), [BoxOp(.task, .done, ref: task("Dayoneof"))])
        let review = s.entries.first { $0.title.hasPrefix("Dayoneof") }!
        _ = run(at(16, 12), [BoxOp(.entry, .change, ref: EntryRef.entry(review.id), BoxFields(end: "16:12"))])
        XCTAssertEqual(s.entries.first { $0.id == review.id }?.end, at(16, 12))
        // "starting brag sheet" at 21:59: Valorant (said ahead) is trimmed to 21:30–21:59.
        _ = run(at(21, 59), [BoxOp(.task, .start, ref: task("Brag"))])
        // "brag sheet can be due tomorrow and move my other tasks to tomorrow"
        _ = run(at(23, 56), [BoxOp(.task, .change, ref: task("Brag"), BoxFields(due: "2026-11-19 23:59")),
                             BoxOp(.task, .change, ref: task("English practice"), BoxFields(notBefore: "2026-11-19")),
                             BoxOp(.entry, .stop)])
        // "didn't do valorant today" / "why can't you edit it": the past is editable.
        _ = run(at(23, 59), [BoxOp(.entry, .skip, ref: entry("Valorant"))])
        let day = TimeLog.past(.plain(s.entries), in: Days.dayInterval(at(12), cal), now: at(23, 59), calendar: cal)
        XCTAssertFalse(day.contains { $0.entry?.title.hasPrefix("Valorant") == true })
        XCTAssertTrue(day.contains { $0.entry?.title.hasPrefix("Brag") == true && $0.minutes == 117 })
        // "brag sheet today is only 15 mins", "frankenstein readings are ordered wrong and too many": one task now,
        // with stable numbering; nothing to fix by hand.
        _ = run(at(0, 1, day: 19), [BoxOp(.task, .change, ref: task("Brag"), BoxFields(minutes: 15))])
    }

    func testReplyFollowsTheReceipt() {
        var r = BoxReceipt()
        XCTAssertEqual(r.honest("Done, wake is now 7:30.", asked: 1), "Done, wake is now 7:30.")
        r.problems = ["No setting called \"wake\"."]
        XCTAssertEqual(r.honest("Done, wake is now 7:30.", asked: 1), "That didn't work: No setting called \"wake\".")
        r.lines = ["Added a rule"]
        XCTAssertTrue(r.honest("Done.", asked: 2).hasPrefix("Done. But this didn't work: No setting"))
    }

    func testReopenUndoesDone() {
        var item = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(9, plusDays: 2))
        item.state = .done
        var s = BoxState(items: [item])
        let r = BoxApplier.apply([BoxOp(.task, .change, ref: Ref.task(item.id), BoxFields(text: "reopen"))], to: &s, now: Fx.mon(18), calendar: Fx.cal)
        XCTAssertEqual(r.lines, ["Reopened: Essay"])
        XCTAssertEqual(s.items[0].state, .open)
    }

    func testShorteningRecentLogDoesNotRequireApprovalButOldLogDoes() {
        let dinner = Entry(title: "Dinner", start: Fx.mon(16), end: Fx.mon(19), category: CategoryTree.meals, source: .you, createdAt: Fx.mon(16))
        let shorten = BoxOp(.entry, .change, ref: EntryRef.entry(dinner.id), BoxFields(end: "17:10"))
        var recent = BoxState(entries: [dinner])
        XCTAssertTrue(BoxApplier.apply([shorten], to: &recent, now: Fx.mon(20), calendar: cal).held.isEmpty)
        XCTAssertEqual(recent.entries.first?.end, Fx.mon(17, 10))
        var old = BoxState(entries: [dinner])
        let held = BoxApplier.apply([shorten], to: &old, now: Fx.mon(22), calendar: cal)
        XCTAssertEqual(held.held.count, 1)
        XCTAssertTrue(held.honest("Done", asked: 1).hasPrefix("Waiting for your approval"))
    }

    func testCategoryMoveAndCategoryStartButton() throws {
        let now = Fx.mon(17)
        let e = Entry(title: "Psych", start: Fx.mon(16), end: now, category: CategoryTree.unlabelled, source: .you, createdAt: now)
        var s = BoxState(entries: [e])
        let receipt = BoxApplier.apply([BoxOp(.category, .move, ref: "Psych", BoxFields(category: "Studying")),
                                        BoxOp(.category, .add, BoxFields(title: "Chatting", category: "free"))], to: &s, now: now, calendar: cal)
        XCTAssertTrue(receipt.problems.isEmpty)
        XCTAssertTrue(s.categories.isUnder(s.entries[0].category, CategoryTree.work))
        XCTAssertEqual(s.categories.nodes.filter { $0.parentId == nil && $0.name.plainKey == "free" }.count, 0)
        var state = AppState()
        state.categories = s.categories
        var me = AboutMe.empty
        _ = BoxSideOps.apply([BoxOp(.quick_start, .add, BoxFields(category: "Psych"))], to: &state, aboutMe: &me, now: now, calendar: cal)
        XCTAssertEqual(state.quickStarts.live.first?.title, "Psych")
        XCTAssertEqual(state.quickStarts.live.first?.category, s.entries[0].category)
        let tile = state.quickStarts.ranked(entries: [], now: now, covered: ["psych"], calendar: cal)
        XCTAssertEqual(tile.row.map(\.title), ["Psych"])
    }

    func testSubtasksAndAccidentalDone() throws {
        let now = Fx.mon(17)
        var s = BoxState()
        _ = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Applications", due: "20:00",
                              subtasks: [BoxSubtask(title: "Waterloo"), BoxSubtask(title: "Toronto")]))], to: &s, now: now, calendar: cal)
        let parent = try XCTUnwrap(s.items.first)
        let child = try XCTUnwrap(s.items.first { $0.parentId == parent.id })
        _ = BoxApplier.apply([BoxOp(.task, .change, ref: Ref.task(parent.id), BoxFields(subtaskMinutes: 120)),
                              BoxOp(.task, .start, ref: Ref.task(child.id))], to: &s, now: now, calendar: cal)
        _ = BoxApplier.apply([BoxOp(.task, .done, ref: Ref.task(child.id))], to: &s, now: now.addingTimeInterval(5), calendar: cal)
        XCTAssertEqual(s.items.filter { $0.parentId == parent.id }.map(\.estimateMinutes), [120, 120])
        XCTAssertTrue(s.items.allSatisfy(\.isOpen))
        XCTAssertNil(TimeLog.running(s.entries))
        XCTAssertTrue(s.taskHistory.records.isEmpty)
        _ = BoxApplier.apply([BoxOp(.task, .start, ref: Ref.task(child.id))], to: &s, now: now, calendar: cal)
        let stop = now.addingTimeInterval(90)
        _ = BoxApplier.apply([BoxOp(.task, .done, ref: Ref.task(child.id))], to: &s, now: stop, calendar: cal)
        XCTAssertTrue(s.items.first { $0.id == child.id }?.isDone == true)
        XCTAssertEqual(s.entries.first { $0.taskId == child.id }?.end, stop)
    }

    func testStudyingForACalendarTestIsAddedToIt() {
        var cal = WorkItem(title: "Data Test", kind: .test, due: Fx.mon(13, 30, plusDays: 1), estimateMinutes: 180, source: .calendar)
        cal.externalId = "cal:x"
        let quiz = WorkItem(title: "Math Quiz", kind: .quiz, due: Fx.mon(9, 40, plusDays: 2), source: .calendar)
        var s = BoxState(items: [cal, quiz])
        let r = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Study for Data test", due: "2026-11-17 13:28", minutes: 120, kind: "test")),
                                  BoxOp(.task, .add, BoxFields(title: "Study for Advanced Functions quiz", due: "2026-11-18 09:46", minutes: 60, kind: "quiz"))],
                                 to: &s, now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.items.count, 2, "\(s.items.map(\.title))")
        XCTAssertEqual(s.items[0].estimateMinutes, 120, "your estimate replaces the calendar's guess")
        XCTAssertTrue(r.lines.first?.hasPrefix("Added to Data Test") ?? false, "\(r.lines)")
        let other = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Lab report", due: "2026-11-17 23:59", minutes: 60))],
                                     to: &s, now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.items.count, 3, "\(other.lines)")
    }

    func testStepsAddedTogetherAreNotTwins() {
        var s = BoxState()
        let r = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Annotated bibliography for English presentation", due: "2026-11-24 23:59", minutes: 120)),
                                  BoxOp(.task, .add, BoxFields(title: "Practice English presentation", due: "2026-11-24 23:59", minutes: 45))],
                                 to: &s, now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.items.map(\.title), ["Annotated bibliography for English presentation", "Practice English presentation"], "\(r.lines)")
    }

    func testTasksThatShareOneWordAreNotTwins() {
        let icey = WorkItem(title: "Film Icey reel", kind: .project, due: Fx.mon(23, 59), estimateMinutes: 90)
        var s = BoxState(items: [icey])
        _ = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "ASIC reel", due: "2026-11-16 23:59", minutes: 60))],
                             to: &s, now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.items.map(\.title).sorted(), ["ASIC reel", "Film Icey reel"])
        XCTAssertEqual(s.items.first { $0.id == icey.id }?.estimateMinutes, 90)
    }

    func testTaskWorkIsFiledUnderStudying() {
        var tree = CategoryTree()
        let english = tree.add("English", under: CategoryTree.school)!.id
        var s = BoxState(categories: tree)
        _ = BoxApplier.apply([BoxOp(.task, .add, BoxFields(title: "Hamlet write prep", category: english, due: "2026-11-20 12:13", minutes: 90))],
                             to: &s, now: Fx.mon(13), calendar: Fx.cal)
        XCTAssertEqual(s.categories.pathText(s.items[0].category!), "Work › Studying › English")
        _ = BoxApplier.apply([BoxOp(.task, .start, ref: Ref.task(s.items[0].id))], to: &s, now: Fx.mon(14), calendar: Fx.cal)
        XCTAssertEqual(s.categories.pathText(TimeLog.running(s.entries)!.category), "Work › Studying › English")
        _ = BoxApplier.apply([BoxOp(.entry, .start, BoxFields(title: "Hanging out"))], to: &s, now: Fx.mon(15), calendar: Fx.cal)
        XCTAssertEqual(TimeLog.running(s.entries)?.category, CategoryTree.unlabelled, "not a task: no study filing")
    }
}

extension BoxOpsTests {
    func testCorrectingAStartToLaterKeepsTheTimeTracked() {
        let task = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(21, plusDays: 2))
        let logged = Entry(title: "Essay", start: Fx.mon(16), end: Fx.mon(17), category: CategoryTree.studying, taskId: task.id,
                           source: .you, createdAt: Fx.mon(16))
        var s = BoxState(entries: [logged], items: [task])
        _ = apply([BoxOp(.entry, .change, ref: EntryRef.entry(logged.id), BoxFields(start: "16:10"))], &s)
        let d = Days.on(Fx.mon(12), s.entries, now: now, calendar: cal).first { $0.entry.id == logged.id }
        XCTAssertEqual(d?.start, Fx.mon(16, 10))
        XCTAssertEqual(d?.isPlannedSession, false, "it started ten minutes later; it didn't become a plan")
        XCTAssertEqual(d?.assumed, false)
    }

    func testANewTaskAlwaysHasACategory() {
        var s = BoxState()
        _ = apply([BoxOp(.task, .add, BoxFields(title: "asic", due: "2026-11-25", kind: "project",
                                                subtasks: [.init(title: "Floorplan", minutes: 60)]))], &s)
        XCTAssertEqual(s.items.count, 2)
        XCTAssertEqual(Set(s.items.map(\.category)), [s.categories.find("Projects", under: CategoryTree.work)?.id])
    }

    func testChangingAOneOffWithADateEditsThatEntry() {
        let a = Entry(title: "Essay", start: Fx.mon(10), end: Fx.mon(11), category: CategoryTree.studying, source: .you, createdAt: Fx.mon(8))
        let b = Entry(title: "Piano", start: Fx.mon(12), end: Fx.mon(13), category: CategoryTree.free, source: .you, createdAt: Fx.mon(8))
        var s = BoxState(entries: [a, b])
        let r = apply([BoxOp(.entry, .change, ref: EntryRef.entry(a.id, occurrence: "2026-11-16"), BoxFields(title: "Essay plan"))], &s)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.entries.first { $0.id == a.id }?.title, "Essay plan")
        XCTAssertEqual(s.entries.first { $0.id == b.id }?.title, "Piano")
    }

    func testAFailedChangeLeavesAPlannedBlockPlanned() {
        let p = Entry(title: "Reading", start: Fx.mon(19), end: Fx.mon(20), category: CategoryTree.studying, source: .plan, createdAt: Fx.mon(8))
        var s = BoxState()
        s.planned = [p]
        let r = apply([BoxOp(.entry, .change, ref: EntryRef.entry(p.id), BoxFields(start: "2026-11-16 21:00", end: "2026-11-16 20:30"))], &s)
        XCTAssertFalse(r.problems.isEmpty)
        XCTAssertEqual(s.planned, [p])
        XCTAssertTrue(s.entries.isEmpty)
    }

    func testABareEndBeforeTheStartIsTheNextMorning() {
        var s = BoxState()
        let r = apply([BoxOp(.entry, .add, BoxFields(title: "Sleep", start: "23:00", end: "07:00", day: "2026-11-15", category: "Sleep"))], &s)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.entries.first?.end, Fx.mon(7))
    }

    func testRemovingATaskTakesItsStepsAndPlannedSessions() {
        let parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(21))
        let step = WorkItem(title: "Draft", kind: .essay, due: Fx.mon(20), parentId: parent.id)
        let plan = Entry(title: step.title, start: Fx.mon(19), end: Fx.mon(19, 30), category: CategoryTree.studying,
                         taskId: step.id, source: .plan, createdAt: Fx.mon(8))
        var s = BoxState(items: [parent, step])
        s.planned = [plan]
        let r = apply([BoxOp(.task, .remove, ref: Ref.task(parent.id))], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertTrue(s.items.isEmpty)
        XCTAssertTrue(s.planned.isEmpty)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(Set(s.items), Set([parent, step]))
        XCTAssertEqual(s.planned, [plan])
    }

    func testSubtasksAreChainedStepsThatInheritTheParent() {
        var parent = WorkItem(title: "Essay", kind: .essay, due: Fx.mon(21, plusDays: 3), topics: ["hamlet"])
        parent.notBefore = Fx.mon(8, plusDays: 1)
        var s = BoxState(items: [parent])
        let subtasks = [BoxSubtask(title: "Outline"), BoxSubtask(title: "Draft", minutes: 60)]
        let r = apply([BoxOp(.task, .change, ref: Ref.task(parent.id), BoxFields(subtasks: subtasks))], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        let steps = s.items.filter { $0.parentId == parent.id }.sorted(by: WorkItem.stepOrder)
        XCTAssertEqual(steps.map(\.title), ["Outline", "Draft"])
        XCTAssertNil(steps[0].prerequisiteStep)
        XCTAssertEqual(steps[1].prerequisiteStep, steps[0].id)
        XCTAssertEqual(steps.map(\.notBefore), [parent.notBefore, parent.notBefore])
        XCTAssertEqual(steps[1].topics, ["hamlet"])
        _ = apply([BoxOp(.task, .change, ref: Ref.task(parent.id), BoxFields(subtasks: [BoxSubtask(title: "Edit")]))], &s, approved: true)
        XCTAssertEqual(s.items.first { $0.title == "Edit" }?.prerequisiteStep, steps[1].id, "a later subtask follows the last one")
    }

    func testACategoryPathIsFoundBeforeAnyNodeIsMade() {
        var s = BoxState()
        let path = "Free Time › Board games › Chess"
        for h in [10, 12] {
            let r = apply([BoxOp(.entry, .add, BoxFields(title: "Chess", start: "\(h):00", end: "\(h):30", category: path))], &s, approved: true)
            XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        }
        XCTAssertEqual(s.categories.nodes.filter { $0.name == "Board games" }.count, 1)
        let chess = s.categories.resolve(path)
        XCTAssertEqual(chess?.parentId.flatMap(s.categories.node)?.parentId, CategoryTree.free)
        XCTAssertEqual(Set(s.entries.map(\.category)), [chess?.id])
    }

    func testChangingAnEntrysCategoryAndTitleUndoes() {
        let e = Entry(title: "Walk", start: Fx.mon(15), end: Fx.mon(15, 30), category: CategoryTree.free, source: .you, createdAt: Fx.mon(15, 30))
        var s = BoxState(entries: [e])
        let r = apply([BoxOp(.entry, .change, ref: EntryRef.entry(e.id), BoxFields(title: "Run", category: CategoryTree.travel))], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.entries.map(\.title), ["Run"])
        XCTAssertEqual(s.entries.map(\.category), [CategoryTree.travel])
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.entries, [e])
    }

    func testRemovingACategoryMovesTasksButtonsGoalsAndRules() {
        var tree = CategoryTree()
        let chess = tree.add("Chess", under: CategoryTree.free)!
        var item = WorkItem(title: "Chess puzzles", kind: .other, due: Fx.mon(21))
        item.category = chess.id
        var s = BoxState(entries: [Entry(title: "Chess", start: Fx.mon(10), end: Fx.mon(11), category: chess.id, source: .you, createdAt: Fx.mon(8))],
                         items: [item], categories: tree)
        s.quickStarts.buttons = [QuickStart(title: "Chess", category: chess.id, createdAt: Fx.mon(8))]
        s.goals = [Goal(title: "Chess", measure: .category(chess.id), period: .day, target: 30, createdAt: Fx.mon(8))]
        s.categoryRules.learn("Chess", chess.id, byYou: false, at: Fx.mon(8))
        let r = apply([BoxOp(.category, .remove, ref: chess.id)], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertNil(s.categories.node(chess.id))
        XCTAssertEqual(s.entries[0].category, CategoryTree.free)
        XCTAssertEqual(s.items[0].category, CategoryTree.free)
        XCTAssertEqual(s.quickStarts.buttons[0].category, CategoryTree.free)
        XCTAssertEqual(s.goals[0].measure, .category(CategoryTree.free))
        XCTAssertEqual(s.categoryRules.learned[CategoryRules.key("Chess")]?.category, CategoryTree.free)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.items[0].category, chess.id)
        XCTAssertEqual(s.quickStarts.buttons[0].category, chess.id)
    }
}

extension BoxOpsTests {
    func testTermsFromAnUploadedCalendarReplaceOverlapsAndUndo() {
        var s = BoxState()
        s.terms = [Term(name: "Fall", start: Fx.mon(0, plusDays: -60), end: Fx.mon(0, plusDays: 30))]
        let r = apply([BoxOp(.term, .add, BoxFields(title: "Semester 1", start: "2026-09-03", end: "2027-01-29")),
                       BoxOp(.term, .add, BoxFields(title: "Semester 2", start: "2027-02-01", end: "2027-06-25"))], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.terms.map(\.name), ["Semester 1", "Semester 2"], "an overlapping term is replaced")
        XCTAssertEqual(s.terms[0].end, DayKeys.date("2027-01-30", cal), "its last day counts")
        let c = apply([BoxOp(.term, .change, ref: "semester 2", BoxFields(end: "2027-06-28"))], &s, approved: true)
        XCTAssertEqual(s.terms[1].end, DayKeys.date("2027-06-29", cal))
        XCTAssertEqual(apply([BoxOp(.term, .add, BoxFields(title: "Summer"))], &s, approved: true).problems.count, 1)
        BoxApplier.undo(c, in: &s)
        BoxApplier.undo(r, in: &s)
        XCTAssertEqual(s.terms.map(\.name), ["Fall"])
    }

    func testADateOnlyDueIsTheEndOfThatDay() {
        var s = BoxState()
        let r = apply([BoxOp(.task, .add, BoxFields(title: "Essay", due: "2026-11-18"))], &s, approved: true)
        XCTAssertTrue(r.problems.isEmpty, "\(r.problems)")
        XCTAssertEqual(s.items.first?.due, Fx.mon(23, 59, plusDays: 2))
        XCTAssertEqual(AIMapper.parseDate("2026-11-18", timeZone: cal.timeZone), Fx.mon(23, 59, plusDays: 2))
    }
}
