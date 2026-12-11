import XCTest
@testable import ProductiumCore

final class InferenceEntriesTests: XCTestCase {
    private func inference(_ ops: [BoxOp]) -> Inference {
        Inference(id: "walk|1", kind: .walk, interval: DateInterval(start: Fx.mon(16), end: Fx.mon(16, 30)), evidence: ["steps"],
                  confidence: 0.9, proposal: ops, question: nil, answers: [])
    }

    func testAddsBecomeSensorEntriesOnceAndTheRestGoToTheBox() {
        let add = BoxOp(.entry, .add, BoxFields(title: "Walk", start: "2026-11-16T16:00", end: "2026-11-16T16:30", category: "Health › Walk"))
        let short = BoxOp(.entry, .add, BoxFields(title: "Blip", start: "2026-11-16T17:00", end: "2026-11-16T17:00", category: "Health"))
        let skip = BoxOp(.entry, .skip, ref: "e1")
        let i = inference([add, short, skip])
        var tree = CategoryTree()
        let (entries, rest) = InferenceEntries.split(i.proposal, of: i, tree: &tree, existing: [], now: Fx.mon(17),
                                                    timeZone: Fx.cal.timeZone)
        XCTAssertEqual(entries.map(\.title), ["Walk"])
        XCTAssertEqual(entries.first?.source, .sensor)
        XCTAssertEqual(entries.first?.note, "steps")
        XCTAssertEqual(entries.first?.start, Fx.mon(16))
        XCTAssertEqual(entries.first.map { tree.path($0.category).map(\.name) }, ["Health", "Walk"])
        XCTAssertEqual(rest, [skip])
        let again = InferenceEntries.split(i.proposal, of: i, tree: &tree, existing: entries, now: Fx.mon(17), timeZone: Fx.cal.timeZone)
        XCTAssertTrue(again.entries.isEmpty)
    }
}
