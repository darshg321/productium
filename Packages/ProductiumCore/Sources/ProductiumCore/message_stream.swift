import Foundation

/// v2.0 §5.5: the Messages API's event stream, put back together. Feed it the stream's `data:` lines: `reply` is
/// the words so far (a text block, or the `reply` field of the tool call as it is being written), and once the
/// stream ends `response` is the message a call without `stream` returns.
public struct MessageStream: Sendable {
    public private(set) var reply = ""
    public private(set) var error: String?
    public private(set) var finished = false
    var message: [String: JSONValue] = [:]
    var blocks: [Int: [String: JSONValue]] = [:]
    var partial: [Int: String] = [:]
    var usage: [String: JSONValue] = [:]

    public init() {}

    /// One line of the stream. True when `reply` grew.
    @discardableResult
    public mutating func feed(_ line: String) -> Bool {
        guard line.hasPrefix("data:") else { return false }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)),
              case .string(let type)? = o["type"] else { return false }
        var index = 0
        if case .number(let n)? = o["index"] { index = Int(n) }
        switch type {
        case "message_start":
            if case .object(let m)? = o["message"] {
                message = m
                if case .object(let u)? = m["usage"] { usage = u }
            }
        case "content_block_start":
            if case .object(let b)? = o["content_block"] { blocks[index] = b }
        case "content_block_delta":
            guard case .object(let d)? = o["delta"] else { return false }
            if case .string(let t)? = d["text"] {
                var block = blocks[index] ?? ["type": .string("text")]
                block["text"] = .string((block["text"]?.stringValue ?? "") + t)
                blocks[index] = block
            } else if case .string(let j)? = d["partial_json"] {
                partial[index, default: ""] += j
            } else {
                return false
            }
            return refresh()
        case "content_block_stop":
            if let json = partial[index],
               let v = try? JSONDecoder().decode(JSONValue.self, from: Data((json.isEmpty ? "{}" : json).utf8)) {
                blocks[index]?["input"] = v
            }
        case "message_delta":
            if case .object(let d)? = o["delta"] { for (k, v) in d { message[k] = v } }
            if case .object(let u)? = o["usage"] { for (k, v) in u { usage[k] = v } }
        case "message_stop":
            finished = true
        case "error":
            if case .object(let e)? = o["error"], case .string(let m)? = e["message"] { error = m } else { error = "The reply stopped" }
        default: break
        }
        return false
    }

    mutating func refresh() -> Bool {
        let order = blocks.keys.sorted()
        var text = order.compactMap { blocks[$0]?["type"] == .string("text") ? blocks[$0]?["text"]?.stringValue : nil }.joined()
        // DeepSeek writes a blank text block before its tool call.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = "" }
        if text.isEmpty, let i = order.first(where: { partial[$0] != nil }), let json = partial[i] {
            text = Self.partialString(named: "reply", in: json) ?? ""
        }
        guard text != reply else { return false }
        reply = text
        return true
    }

    /// The whole message, as a call without `stream` returns it.
    public var response: Data? {
        guard finished, error == nil else { return nil }
        var m = message
        m["content"] = .array(blocks.keys.sorted().compactMap { blocks[$0].map(JSONValue.object) })
        m["usage"] = .object(usage)
        return try? JSONEncoder().encode(JSONValue.object(m))
    }

    /// The value of a top-level string field of a JSON object that is still being written, as far as it has got.
    static func partialString(named key: String, in json: String) -> String? {
        let chars = Array(json.unicodeScalars)
        var i = 0, depth = 0
        var last: String?, valueOf: String?
        while i < chars.count {
            let c = chars[i]
            i += 1
            switch c {
            case "{", "[": depth += 1
            case "}", "]": depth -= 1
            case ":": if depth == 1 { valueOf = last }
            case ",": if depth == 1 { valueOf = nil; last = nil }
            case "\"":
                var out = String.UnicodeScalarView(), closed = false
                while i < chars.count {
                    let s = chars[i]
                    if s == "\"" { closed = true; i += 1; break }
                    if s == "\\" {
                        guard i + 1 < chars.count else { break }
                        let e = chars[i + 1]
                        if e == "u" {
                            guard i + 5 < chars.count, let v = UInt32(String(String.UnicodeScalarView(chars[(i + 2)...(i + 5)])), radix: 16) else { break }
                            if let u = Unicode.Scalar(v) { out.append(u) }
                            i += 6
                            continue
                        }
                        switch e {
                        case "n": out.append("\n")
                        case "t": out.append("\t")
                        case "r": out.append("\r")
                        case "b", "f": break
                        default: out.append(e)
                        }
                        i += 2
                        continue
                    }
                    out.append(s)
                    i += 1
                }
                if depth == 1, valueOf == key { return String(out) }
                guard closed else { return nil }
                if depth == 1 { last = String(out) }
            default: break
            }
        }
        return nil
    }
}

/// v2.0 §5.5: which model a Box message goes to. Sonnet at low effort reads plain lines fast; Opus at medium takes
/// screenshots, timetables and long messages, and the retry after Sonnet's answer couldn't be used.
public enum BoxRouting {
    public static let longMessage = 600

    public static func route(text: String, images: Int, retry: Bool = false, hackClub: Bool = false) -> AIRoute {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let long = t.count >= longMessage || t.split(whereSeparator: \.isNewline).count >= 8
        guard images > 0 || long || retry else { return AIFeature.box.route(hackClub: hackClub) }
        return AIRoute(model: AIModel.opus, effort: "medium")
    }

    /// Sonnet's turn asked for changes and none of them worked (or it couldn't be read): worth one retry on Opus.
    /// Nothing was applied, so nothing has to be undone first.
    public static func shouldEscalate(route: AIRoute, asked: Int, receipt: BoxReceipt, unreadable: Int = 0) -> Bool {
        guard route.model != AIModel.opus else { return false }
        if unreadable > 0 && receipt.lines.isEmpty { return true }
        return asked > 0 && receipt.lines.isEmpty && receipt.held.isEmpty && !receipt.problems.isEmpty
    }

    /// What the retry is told about the first try.
    public static func retryNote(_ receipt: BoxReceipt) -> String {
        "(A first attempt at this message changed nothing: " + receipt.problems.prefix(4).joined(separator: "; ") + ". Read it again.)"
    }
}
