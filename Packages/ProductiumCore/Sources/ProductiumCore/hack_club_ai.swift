import Foundation

/// v1.7.4: Hack Club AI (https://docs.ai.hackclub.com), an OpenAI-style chat API, as the other place Claude can run.
/// Requests are built as for claude-server (Anthropic Messages) and translated here, and replies are translated back,
/// so the box, the conversation history and the ledger work the same on either.
public enum HackClubAI {
    public static let chatURL = URL(string: "https://ai.hackclub.com/proxy/v1/chat/completions")!
    public static let statsURL = URL(string: "https://ai.hackclub.com/proxy/v1/stats")!
    public static let upURL = URL(string: "https://ai.hackclub.com/up")!
    public static let docsURL = URL(string: "https://docs.ai.hackclub.com")!
    /// Spending is counted in dollars here, not tokens (Hack Club's own cap is $3 a day).
    public static let dailyDollars = 1.0
    /// Reasoning counts toward max_tokens here; claude-server adds the same (CLAUDE_SERVER_THINKING_HEADROOM).
    public static let thinkingHeadroom = 4096
    /// The 5-minute cache the prices assume; every breakpoint uses it (a 1-hour one can't follow a 5-minute one).
    static let cache: JSONValue = ["type": "ephemeral"]

    /// The same model as on claude-server, whose family aliases mean the newest model of that family.
    public static func model(for requested: String) -> String {
        let r = requested.lowercased()
        if r.hasPrefix("anthropic/") { return requested }
        if r.contains("opus") { return "anthropic/claude-opus-5.5" }
        if r.contains("haiku") { return "anthropic/claude-haiku-5.5" }
        if r.contains("fable") { return "anthropic/claude-fable-5.2" }
        return "anthropic/claude-sonnet-5.5"
    }

    /// Dollars per million tokens: input, output, cache read, cache write (Hack Club's `/models` list).
    static let prices: [(family: String, input: Double, output: Double, cacheRead: Double, cacheWrite: Double)] = [
        ("haiku", 0.1, 0.5, 0.01, 0.125),
        ("sonnet", 2, 10, 0.1, 2.5),
        ("opus", 4, 20, 0.2, 5),
        ("fable", 8, 40, 0.2, 10),
    ]

    /// What a call cost; nil for calls that didn't go through Hack Club AI.
    public static func dollars(model: String, tokens t: TokenCount) -> Double? {
        let m = model.lowercased()
        guard m.hasPrefix("anthropic/") || m.hasPrefix("~anthropic/"),
              let p = prices.first(where: { m.contains($0.family) }) else { return nil }
        return (Double(t.input) * p.input + Double(t.output) * p.output
                + Double(t.cacheRead) * p.cacheRead + Double(t.cacheWrite) * p.cacheWrite) / 1_000_000
    }

    // MARK: Anthropic request → OpenAI chat body

    public static func body(_ req: AIRequest) -> JSONValue {
        let encoded = JSONValue.encoding(req)
        var out: [String: JSONValue] = [
            "model": .string(model(for: req.model)),
            "max_tokens": .number(Double(req.max_tokens + thinkingHeadroom)),
            "usage": ["include": true],
        ]
        var messages: [JSONValue] = [[
            "role": "system",
            "content": .array([["type": "text", "text": .string(req.system), "cache_control": cache]]),
        ]]
        if case .object(let o)? = encoded, case .array(let ms)? = o["messages"] {
            // Earlier turns' screenshots aren't sent again: there's no live session here to read them from.
            for (i, m) in ms.enumerated() {
                guard case .object(let mo) = m, case .string(let role)? = mo["role"] else { continue }
                let content = mo["content"] ?? .string("")
                messages += translate(role: role, content: i < ms.count - 1 ? ConversationArchive.withoutImages(content) : content)
            }
        }
        // A conversation that caches its context also caches up to the newest message, for the next turn to read.
        if messages.dropFirst().contains(where: hasCacheControl) { markLastUserPart(&messages) }
        out["messages"] = .array(messages)
        if let schema = req.output_config?.format?.schema {
            out["response_format"] = ["type": "json_schema", "json_schema": ["name": "answer", "schema": schema]]
        }
        if let effort = req.output_config?.effort { out["reasoning"] = ["effort": .string(effort)] }
        if let tools = req.tools {
            out["tools"] = .array(tools.map { t in
                ["type": "function", "function": ["name": .string(t.name), "description": .string(t.description),
                                                  "parameters": t.input_schema]]
            })
        }
        // Forcing a tool is refused for these models ("tool_choice … not supported"): with one tool, auto calls it.
        if req.tool_choice != nil { out["tool_choice"] = "auto" }
        return .object(out)
    }

    /// One Anthropic message as OpenAI messages: tool results become `tool` messages (before the rest of the turn),
    /// tool calls become `tool_calls`, images become data URLs.
    static func translate(role: String, content: JSONValue) -> [JSONValue] {
        guard case .array(let blocks) = content else { return [["role": .string(role), "content": content]] }
        var parts: [JSONValue] = [], calls: [JSONValue] = [], results: [JSONValue] = []
        for b in blocks {
            guard case .object(let o) = b, case .string(let type)? = o["type"] else { continue }
            switch type {
            case "text":
                var part: [String: JSONValue] = ["type": "text", "text": o["text"] ?? .string("")]
                if o["cache_control"] != nil { part["cache_control"] = cache }
                parts.append(.object(part))
            case "image":
                if case .object(let src)? = o["source"], case .string(let mt)? = src["media_type"], case .string(let data)? = src["data"] {
                    parts.append(["type": "image_url", "image_url": ["url": .string("data:\(mt);base64,\(data)")]])
                }
            case "tool_use":
                let args = o["input"].flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                calls.append(["id": o["id"] ?? .string("call"), "type": "function",
                              "function": ["name": o["name"] ?? .string("answer"), "arguments": .string(args)]])
            case "tool_result":
                results.append(["role": "tool", "tool_call_id": o["tool_use_id"] ?? .string("call"),
                                "content": .string(AIMessage.text(of: o["content"] ?? .string("")))])
            default: break
            }
        }
        var out = results
        if role == "assistant" {
            guard !calls.isEmpty || !parts.isEmpty else { return out }
            let text = parts.compactMap { p -> String? in if case .object(let o) = p { return o["text"]?.stringValue }; return nil }
                .joined(separator: "\n")
            var m: [String: JSONValue] = ["role": "assistant", "content": text.isEmpty ? .null : .string(text)]
            if !calls.isEmpty { m["tool_calls"] = .array(calls) }
            out.append(.object(m))
        } else if !parts.isEmpty {
            out.append(["role": .string(role), "content": .array(parts)])
        }
        return out
    }

    static func hasCacheControl(_ message: JSONValue) -> Bool {
        guard case .object(let m) = message, case .array(let parts)? = m["content"] else { return false }
        return parts.contains { if case .object(let p) = $0 { return p["cache_control"] != nil }; return false }
    }

    static func markLastUserPart(_ messages: inout [JSONValue]) {
        guard let i = messages.lastIndex(where: { if case .object(let m) = $0 { return m["role"] == "user" }; return false }),
              case .object(var m) = messages[i], case .array(var parts)? = m["content"],
              let j = parts.lastIndex(where: { if case .object(let p) = $0 { return p["type"] == "text" }; return false }),
              case .object(var part) = parts[j] else { return }
        part["cache_control"] = cache
        parts[j] = .object(part)
        m["content"] = .array(parts)
        messages[i] = .object(m)
    }

    // MARK: OpenAI chat reply → Anthropic message

    /// The reply in the shape claude-server sends, or nil when it isn't a chat completion.
    public static func reply(_ data: Data, requestedModel: String) -> AIResponse? {
        guard case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .array(let choices)? = o["choices"], case .object(let choice)? = choices.first,
              case .object(let msg)? = choice["message"] else { return nil }
        var content: [JSONValue] = []
        if case .string(let t)? = msg["content"], !t.isEmpty { content.append(["type": "text", "text": .string(t)]) }
        if case .array(let calls)? = msg["tool_calls"] {
            for c in calls {
                guard case .object(let co) = c, case .object(let f)? = co["function"] else { continue }
                let raw = f["arguments"]?.stringValue ?? "{}"
                if let input = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)) {
                    content.append(["type": "tool_use", "id": co["id"] ?? .string("call"), "name": f["name"] ?? .string("answer"),
                                    "input": input])
                } else {
                    content.append(["type": "text", "text": .string(raw)])
                }
            }
        }
        let stop: String
        switch choice["finish_reason"]?.stringValue {
        case "length"?: stop = "max_tokens"
        case "tool_calls"?: stop = "tool_use"
        default: stop = "end_turn"
        }
        var usage: [String: JSONValue] = [:]
        if case .object(let u)? = o["usage"] {
            func n(_ v: JSONValue?) -> Int { if case .number(let d)? = v { return Int(d) }; return 0 }
            var cached = n(u["cache_read_input_tokens"]), written = n(u["cache_creation_input_tokens"])
            if case .object(let d)? = u["prompt_tokens_details"] {
                cached = max(cached, n(d["cached_tokens"]))
                written = max(written, n(d["cache_write_tokens"]), n(d["cache_creation_input_tokens"]))
            }
            usage = ["input_tokens": .number(Double(max(0, n(u["prompt_tokens"]) - cached - written))),
                     "output_tokens": .number(Double(n(u["completion_tokens"]))),
                     "cache_read_input_tokens": .number(Double(cached)),
                     "cache_creation_input_tokens": .number(Double(written))]
        }
        let anthropic: JSONValue = .object([
            "id": o["id"] ?? .null,
            "model": o["model"] ?? .string(model(for: requestedModel)),
            "content": .array(content),
            "stop_reason": .string(stop),
            "usage": .object(usage),
        ])
        return (try? JSONEncoder().encode(anthropic)).flatMap { try? JSONDecoder().decode(AIResponse.self, from: $0) }
    }
}

public struct DailyDollars: Hashable, Sendable {
    public var day: Date
    public var dollars: Double
}

public struct FeatureDollars: Hashable, Sendable {
    public var feature: AIFeature
    public var dollars: Double
    public var requests: Int
}

extension UsageRecord {
    /// What the call cost on Hack Club AI or DeepSeek; nil on the Claude server.
    public var dollars: Double? { HackClubAI.dollars(model: model, tokens: tokens) ?? DeepSeekAI.dollars(model: model, tokens: tokens) }
}

extension UsageLedger {
    /// Dollars spent through Hack Club AI or DeepSeek on `day`.
    public func dollars(on day: Date, calendar: Calendar) -> Double {
        records(on: day, calendar: calendar).reduce(0) { $0 + ($1.dollars ?? 0) }
    }

    public func dailyDollars(lastDays n: Int, now: Date, calendar: Calendar) -> [DailyDollars] {
        let today = calendar.startOfDay(for: now)
        return (0..<n).reversed().compactMap { i in
            calendar.date(byAdding: .day, value: -i, to: today).map { DailyDollars(day: $0, dollars: dollars(on: $0, calendar: calendar)) }
        }
    }

    public func dollarsByFeature(on day: Date, calendar: Calendar) -> [FeatureDollars] {
        let todays = records(on: day, calendar: calendar)
        return AIFeature.allCases.compactMap { f in
            let rs = todays.filter { $0.feature == f }
            return rs.isEmpty ? nil : FeatureDollars(feature: f, dollars: rs.reduce(0) { $0 + ($1.dollars ?? 0) },
                                                     requests: rs.count)
        }
        .sorted { $0.dollars > $1.dollars }
    }
}

public func dollarsLabel(_ d: Double) -> String {
    d > 0 && d < 0.01 ? "<$0.01" : String(format: "$%.2f", d)
}
