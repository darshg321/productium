import XCTest
@testable import ProductiumCore

final class PlanChangeTests: XCTestCase {
    func testOnlyMaterialMovesCount() {
        let id = UUID()
        func block(_ h: Int, _ m: Int) -> PlannedBlock {
            PlannedBlock(kind: .work, start: Fx.mon(h, m), end: Fx.mon(h + 1, m), title: "HW", itemId: id)
        }
        func plan(_ bs: [PlannedBlock]) -> Plan {
            Plan(generatedAt: Fx.mon(9), blocks: bs, warnings: [], shortfalls: [:], sleepTradeoffMinutes: 0, loadFactor: 1)
        }
        XCTAssertEqual(PlanChange.moved(from: plan([block(16, 0)]), to: plan([block(16, 10)]), now: Fx.mon(9)), 0)
        XCTAssertEqual(PlanChange.moved(from: plan([block(16, 0)]), to: plan([block(18, 0)]), now: Fx.mon(9)), 2)
        XCTAssertEqual(PlanChange.moved(from: plan([]), to: plan([block(18, 0)]), now: Fx.mon(9)), 1)
    }
}
