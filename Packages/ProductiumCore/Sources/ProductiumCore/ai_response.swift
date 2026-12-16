import Foundation

public struct AIResponse: Decodable, Sendable {
    public struct Block: Sendable {
        public var type: String
        public var text: String?
        public var input: JSONValue?
    }
    public struct Usage: Codable, Hashable, Sendable {
        public var input_tokens: Int?
        public var output_tokens: Int?
        public var cache_creation_input_tokens: Int?
        public var cache_read_input_tokens: Int?
    }

    public var id: String?
    public var model: String?
    public var content: [Block]
    public var stop_reason: String?
    public var usage: Usage?
    public var rawContent: JSONValue?

    public init(model: String?, text: String, usage: Usage?, stopReason: String? = nil) {
        self.model = model
        self.content = [Block(type: "text", text: text, input: nil)]
        self.rawContent = .array([.object(["type": .string("text"), "text": .string(text)])])
        self.usage = usage
        self.stop_reason = stopReason
    }

    enum CodingKeys: String, CodingKey { case id, model, content, stop_reason, usage }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient(.id)
        model = c.lenient(.model)
        stop_reason = c.lenient(.stop_reason)
        usage = c.lenient(.usage)
        rawContent = c.lenient(.content)
        if case .array(let blocks)? = rawContent {
            rawContent = .array(blocks.filter { b in
                if case .object(let o) = b, case .string(let t)? = o["type"] { return !["thinking", "redacted_thinking"].contains(t) }
                return true
            })
        }
        switch rawContent {
        case .array(let blocks)?:
            content = blocks.compactMap { b in
                switch b {
                case .string(let s): return Block(type: "text", text: s, input: nil)
                case .object(let o):
                    var type = "text", text: String?
                    if case .string(let t)? = o["type"] { type = t }
                    if case .string(let t)? = o["text"] { text = t }
                    return Block(type: type, text: text, input: o["input"])
                default: return nil
                }
            }
        case .string(let s)?: content = [Block(type: "text", text: s, input: nil)]
        case .object(let o)?: content = [Block(type: "tool_use", text: nil, input: .object(o))]
        default: content = []
        }
    }

    public var text: String { content.filter { $0.type == "text" }.compactMap(\.text).joined() }

    public var isTruncated: Bool { stop_reason == "max_tokens" }

    var candidates: [JSONValue] {
        (content.compactMap { b -> JSONValue? in
            guard b.type == "tool_use", let input = b.input else { return nil }
            if case .object(let o) = input, o.isEmpty { return nil }
            return input
        } + [StructuredRepair.parse(text)].compactMap { $0 }).map(\.droppingNulls)
    }

    public var structured: JSONValue? { candidates.first }

    public func decoded<T: Decodable>(_ type: T.Type, schema: JSONValue, accept: (T) -> Bool = { _ in true }) -> T? {
        for c in candidates {
            if let v = try? StructuredRepair.coerce(c, to: schema).decode(T.self), accept(v) { return v }
        }
        return nil
    }

    public var tokens: TokenCount {
        TokenCount(input: usage?.input_tokens ?? 0, output: usage?.output_tokens ?? 0,
                   cacheRead: usage?.cache_read_input_tokens ?? 0, cacheWrite: usage?.cache_creation_input_tokens ?? 0)
    }
}
