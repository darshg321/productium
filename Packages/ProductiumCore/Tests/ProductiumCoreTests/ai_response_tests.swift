import XCTest
@testable import ProductiumCore

final class AIResponseTests: XCTestCase {
    func response(_ json: String) throws -> AIResponse { try JSONDecoder().decode(AIResponse.self, from: Data(json.utf8)) }

    func testAResponseReadsTextToolInputAndUsage() throws {
        let r = try response(#"{"id":"m1","content":[{"type":"text","text":"Hi "},{"type":"tool_use","input":{"a":1}},"there"],"#
                             + #""stop_reason":"max_tokens","usage":{"input_tokens":5,"output_tokens":7,"cache_read_input_tokens":2}}"#)
        XCTAssertEqual(r.text, "Hi there")
        XCTAssertTrue(r.isTruncated)
        XCTAssertEqual(r.structured, .object(["a": 1]))
        XCTAssertEqual(r.tokens, TokenCount(input: 5, output: 7, cacheRead: 2, cacheWrite: 0))
    }

    func testAResponseIsLenient() throws {
        let plain = try response(#"{"content":"plain","usage":"junk","model":7}"#)
        XCTAssertEqual(plain.text, "plain")
        XCTAssertNil(plain.usage)
        XCTAssertNil(plain.model)
        XCTAssertEqual(try response(#"{"content":{"x":1}}"#).structured, .object(["x": 1]))
        XCTAssertTrue(try response("{}").content.isEmpty)
    }

    func testRepairFindsJSONInProse() {
        XCTAssertEqual(StructuredRepair.parse("Sure! ```json\n{\"a\": 1}\n``` done"), .object(["a": 1]))
        XCTAssertEqual(StructuredRepair.parse(#""{\"a\":1}""#), .object(["a": 1]), "a JSON string holding JSON")
        XCTAssertEqual(StructuredRepair.parse("{a: 'x', b: [1, 2,],}"), .object(["a": "x", "b": [1, 2]]))
        XCTAssertEqual(StructuredRepair.parse(#"{"a": "x", "b": [1, 2"#), .object(["a": "x", "b": [1, 2]]), "cut off")
        XCTAssertNil(StructuredRepair.parse("no json here"))
        XCTAssertNil(StructuredRepair.parse("42"))
    }

    func testCoerceFitsTheSchema() {
        let schema = Schemas.obj(["n": Schemas.int, "ok": .object(["type": "boolean"]), "tags": Schemas.arr(Schemas.str),
                                  "kind": Schemas.strEnum(["essay", "test"])], required: ["n", "ok"])
        let fitted = StructuredRepair.coerce(.object(["N": "~45 min", "ok": "yes", "tags": "a, b", "kind": "ESSAY", "x": 1]), to: schema)
        XCTAssertEqual(fitted, .object(["n": 45, "ok": true, "tags": ["a", "b"], "kind": "essay"]))
        XCTAssertEqual(StructuredRepair.coerce(.object([:]), to: schema), .object(["n": 0, "ok": false]), "required fields get empties")
        XCTAssertEqual(StructuredRepair.coerce(.array([.object(["n": 3, "ok": false])]), to: schema), .object(["n": 3, "ok": false]))
    }

    func testDecodedTriesEachCandidate() throws {
        struct N: Decodable { var n: Int }
        let r = try response(#"{"content":[{"type":"tool_use","input":{"n":1}},{"type":"text","text":"{\"n\": 2}"}]}"#)
        let schema = Schemas.obj(["n": Schemas.int], required: ["n"])
        XCTAssertEqual(r.decoded(N.self, schema: schema)?.n, 1)
        XCTAssertEqual(r.decoded(N.self, schema: schema, accept: { $0.n > 1 })?.n, 2)
        XCTAssertNil(r.decoded(N.self, schema: schema, accept: { $0.n > 2 }))
    }
}
