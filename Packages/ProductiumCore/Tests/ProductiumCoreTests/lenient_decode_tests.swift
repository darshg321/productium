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

    func testStoredTypesUseIt() throws {
        let r = try JSONDecoder().decode(RewardSettings.self, from: Data(#"{"level":"loud","sound":true}"#.utf8))
        XCTAssertEqual(r.level, .full)
        XCTAssertTrue(r.sound)
        let b = try JSONDecoder().decode(BackupState.self, from: Data(#"{"folderName":4,"lastFile":"a.json"}"#.utf8))
        XCTAssertNil(b.folderName)
        XCTAssertEqual(b.lastFile, "a.json")
    }
}
