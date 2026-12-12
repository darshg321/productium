import XCTest
@testable import ProductiumCore

final class TomorrowBriefTests: XCTestCase {
    let tue = Fx.day(1)

    func plan(windDown: Bool = true) -> Plan {
        var blocks = [PlannedBlock(kind: .sleep, start: Fx.mon(22, 30), end: Fx.mon(6, 30, plusDays: 1), title: "Sleep"),
                      PlannedBlock(kind: .commitment, start: Fx.mon(8, 30, plusDays: 1), end: Fx.mon(15, plusDays: 1), title: "School"),
                      PlannedBlock(kind: .work, start: Fx.mon(16, plusDays: 1), end: Fx.mon(16, 45, plusDays: 1), title: "Essay", itemId: UUID()),
                      PlannedBlock(kind: .review, start: Fx.mon(19, plusDays: 1), end: Fx.mon(19, 30, plusDays: 1), title: "Bio", itemId: UUID())]
        if windDown { blocks.insert(PlannedBlock(kind: .windDown, start: Fx.mon(22), end: Fx.mon(22, 30), title: "Wind down"), at: 0) }
        let wake = WakePlan(day: tue, wake: Fx.mon(6, 55, plusDays: 1), leaveBy: Fx.mon(8, 10, plusDays: 1),
                            firstCommitment: Fx.mon(8, 30, plusDays: 1), reason: "")
        return Plan(generatedAt: Fx.mon(15), blocks: blocks, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1,
                    wakePlans: [wake])
    }

    var items: [WorkItem] {
        let essay = WorkItem(title: "History essay", kind: .essay, due: Days.endOfDay(tue, Fx.cal))
        let test = WorkItem(title: "Chem test", kind: .test, due: Fx.mon(9, plusDays: 1))
        var done = WorkItem(title: "Worksheet", kind: .assignment, due: Fx.mon(9, plusDays: 1)); done.isDone = true
        let step = WorkItem.step(of: essay, title: "History essay: Edit", minutes: 30, after: nil, createdAt: Fx.mon(8))
        let later = WorkItem(title: "Lab", kind: .assignment, due: Fx.mon(9, plusDays: 2))
        return [essay, test, done, step, later]
    }

    func testFromWindDownOnly() {
        XCTAssertNil(TomorrowBrief.make(plan: plan(), items: items, windDownMinutes: 30, now: Fx.mon(21, 59), calendar: Fx.cal))
        XCTAssertNotNil(TomorrowBrief.make(plan: plan(), items: items, windDownMinutes: 30, now: Fx.mon(22, 5), calendar: Fx.cal))
        XCTAssertNil(TomorrowBrief.make(plan: plan(), items: items, windDownMinutes: 30, now: Fx.mon(0, 30, plusDays: 1), calendar: Fx.cal),
                     "after midnight it's today's plan")
        XCTAssertNil(TomorrowBrief.make(plan: plan(windDown: false), items: items, windDownMinutes: 30, now: Fx.mon(21, 50), calendar: Fx.cal))
        XCTAssertNotNil(TomorrowBrief.make(plan: plan(windDown: false), items: items, windDownMinutes: 30, now: Fx.mon(22), calendar: Fx.cal),
                        "without a wind-down block: bedtime minus the wind-down setting")
    }

    func testWhatTomorrowHolds() throws {
        let b = try XCTUnwrap(TomorrowBrief.make(plan: plan(), items: items, windDownMinutes: 30, now: Fx.mon(22, 5), calendar: Fx.cal))
        XCTAssertEqual(b.morning, "Up 6:55 · leave by 8:10")
        XCTAssertEqual(b.first, "School 8:30")
        XCTAssertEqual(b.due.map(\.title), ["Chem test", "History essay"], "tests first; steps, done and later tasks aren't listed")
        XCTAssertEqual(b.due.map(\.isTest), [true, false])
        XCTAssertEqual(b.due.map(\.when), ["test at 9:00", "due by the end of the day"])
        XCTAssertEqual(b.morningLine, "Up 6:55 · leave by 8:10 · School 8:30")
        XCTAssertEqual(b.workLine, "1 hr 15 min of work planned")
    }

    func testARealPlansWindDown() throws {
        let plan = Planner.plan(Fx.input(now: Fx.mon(15, 30), items: items))
        let wind = try XCTUnwrap(plan.blocks.first { $0.kind == .windDown && Fx.cal.isDate($0.start, inSameDayAs: Fx.mon(12)) })
        XCTAssertNil(TomorrowBrief.make(plan: plan, items: items, windDownMinutes: 30, now: wind.start.addingTimeInterval(-60), calendar: Fx.cal))
        let b = try XCTUnwrap(TomorrowBrief.make(plan: plan, items: items, windDownMinutes: 30, now: wind.start.addingTimeInterval(60), calendar: Fx.cal))
        XCTAssertEqual(b.first, "School 8:30")
        XCTAssertTrue(b.morning.contains("leave by"), b.morning)
    }
}
