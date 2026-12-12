import XCTest
@testable import ProductiumCore

final class RefTests: XCTestCase {
    func testOneParserForEveryPrefix() throws {
        let id = UUID()
        let hex = String(Ref.task(id).dropFirst())
        let p = try XCTUnwrap(Ref.parse("T\(hex)", prefixes: ["t"]))
        XCTAssertEqual(p.id, hex)
        XCTAssertTrue(Ref.matches(p, full: id.uuidString))
        XCTAssertNil(Ref.parse("t\(hex)", prefixes: ["g"]), "a prefix not asked for")
        XCTAssertNil(Ref.parse("t\(hex)@2026-11-20", prefixes: ["t"]), "only occurring prefixes take a day")
        XCTAssertEqual(Ref.parse("e\(hex)@2026-11-20", prefixes: ["e"], occurring: ["e"])?.occurrence, "2026-11-20")
        XCTAssertNil(Ref.parse("e\(hex)@monday", prefixes: ["e"], occurring: ["e"]))
        XCTAssertTrue(Ref.matches(Ref.Parsed(prefix: "t", id: String(hex.prefix(4))), full: id.uuidString))
        XCTAssertFalse(Ref.matches(Ref.Parsed(prefix: "t", id: String(hex.prefix(3))), full: id.uuidString), "3 digits is too loose")
        XCTAssertEqual(EntryRef.parse("u\(hex)")?.kind, .rule)
        XCTAssertTrue(EntryRef.matches(try XCTUnwrap(EntryRef.parse("t\(hex)")), id))
    }

    func testTheLenientFormTakesBareHexAndFullIds() {
        let id = UUID()
        let hex = String(Ref.task(id).dropFirst())
        XCTAssertTrue(Ref.matches("g\(hex)", prefix: "g", full: id.uuidString))
        XCTAssertTrue(Ref.matches(hex, prefix: "g", full: id.uuidString), "the hex without its prefix")
        XCTAssertTrue(Ref.matches(" \(id.uuidString) ", prefix: "g", full: id.uuidString))
        XCTAssertFalse(Ref.matches("", prefix: "g", full: id.uuidString))
        XCTAssertFalse(Ref.matches("g\(hex)", prefix: "g", full: UUID().uuidString))
    }
}
