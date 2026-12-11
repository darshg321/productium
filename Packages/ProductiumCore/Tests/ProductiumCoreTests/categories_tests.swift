import XCTest
@testable import ProductiumCore

final class CategoriesTests: XCTestCase {
    func testAnErrandNeedsAnErrandKindNotJustAVerb() {
        func purpose(_ title: String, _ kind: TaskKind) -> TaskPurpose { TaskPurpose(WorkItem(title: title, kind: kind, due: Fx.mon(20))) }
        XCTAssertEqual(purpose("Book report", .essay), .project)
        XCTAssertEqual(purpose("Text analysis", .assignment), .study)
        XCTAssertEqual(purpose("Return of the Native reading", .reading), .study)
        XCTAssertEqual(purpose("Email Ms. Lee", .other), .errand)
        XCTAssertEqual(purpose("Laundry", .chore), .errand)
    }
}
