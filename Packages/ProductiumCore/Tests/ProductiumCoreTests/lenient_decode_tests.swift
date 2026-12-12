import XCTest
@testable import ProductiumCore

final class LenientDecodeTests: XCTestCase {
    struct Thing: Decodable {
        var n: Int
        var s: String?
        var unread: [String] = []
        enum CodingKeys: String, CodingKey { case n, s }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var unread: [String] = []
            n = c.lenient(.n, 7) { unread.append($0.stringValue) }
            s = c.lenient(.s)
            self.unread = unread
        }
    }

    func thing(_ json: String) throws -> Thing { try JSONDecoder().decode(Thing.self, from: Data(json.utf8)) }

    func testMissingOrUnreadableFallsBackAndIsReported() throws {
        let bad = try thing(#"{"n":"x","s":3}"#)
        XCTAssertEqual(bad.n, 7)
        XCTAssertNil(bad.s)
        XCTAssertEqual(bad.unread, ["n"])
        let missing = try thing("{}")
        XCTAssertEqual(missing.n, 7)
        XCTAssertEqual(missing.unread, [], "missing isn't unreadable")
        let good = try thing(#"{"n":2,"s":"a"}"#)
        XCTAssertEqual(good.n, 2)
        XCTAssertEqual(good.s, "a")
    }

    struct Things: Decodable {
        var xs: [Int]
        var unread: [String]
        enum CodingKeys: String, CodingKey { case xs }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var unread: [String] = []
            xs = c.lossy(.xs, [9]) { unread.append($0) }
            self.unread = unread
        }
    }

    func testLossyArrayKeepsTheReadableElements() throws {
        func things(_ json: String) throws -> Things { try JSONDecoder().decode(Things.self, from: Data(json.utf8)) }
        let mixed = try things(#"{"xs":[1,"two",null,{"n":3},[4],5]}"#)
        XCTAssertEqual(mixed.xs, [1, 5])
        XCTAssertEqual(mixed.unread, ["xs (4 of 6 dropped)"])
        let clean = try things(#"{"xs":[1,2]}"#)
        XCTAssertEqual(clean.xs, [1, 2])
        XCTAssertEqual(clean.unread, [])
        XCTAssertEqual(try things("{}").xs, [9])
        XCTAssertEqual(try things("{}").unread, [])
        let notAList = try things(#"{"xs":{"a":1}}"#)
        XCTAssertEqual(notAList.xs, [9])
        XCTAssertEqual(notAList.unread, ["xs"])
    }

    func testStoredTypesUseIt() throws {
        let l = try JSONDecoder().decode(DayLedger.self, from: Data(#"{"closed":"yes","freezes":2}"#.utf8))
        XCTAssertTrue(l.closed.isEmpty)
        XCTAssertEqual(l.freezes, 2)
        let b = try JSONDecoder().decode(BackupState.self, from: Data(#"{"folderName":4,"lastFile":"a.json"}"#.utf8))
        XCTAssertNil(b.folderName)
        XCTAssertEqual(b.lastFile, "a.json")
    }
}
