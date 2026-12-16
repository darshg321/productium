import Foundation

/// v2.1: DeepSeek through Vercel AI Gateway (Token Pass), served by claude-server under the `deepseek` alias on the
/// same `/v1/messages`. The request is the one Claude gets with the model swapped and thinking on (without it the
/// box evals pass 30/48, with it 42/48), so the box, the conversation history and the ledger work the same.
///
/// Its constrained decoding only writes required keys, so schemas are rewritten: an object whose keys are all
/// optional becomes a free object that lists its keys, and other optional keys become required and nullable
/// (`AIResponse.candidates` drops the nulls).
public enum DeepSeekAI {
    public static let model = "deepseek"
    public static let title = "DeepSeek"
    /// Room for thinking on top of each call's max_tokens: a box turn thinks ~500 tokens, the weekly review ~4000.
    public static let thinkingTokens = 8000
    /// Past this much in a day, calls go to Claude on the same server instead. An average day is about $0.10.
    public static let dailyDollars = 3.0
    /// Dollars per million tokens (Token Pass list prices): input, cache read, output.
    static let prices = (input: 0.15, cacheRead: 0.003, output: 0.60)

    public static func request(_ req: AIRequest) -> AIRequest {
        var out = req
        out.model = model
        out.thinking = ["type": "enabled", "budget_tokens": .number(Double(thinkingTokens))]
        out.max_tokens = req.max_tokens + thinkingTokens
        if req.system == BoxPrompt.system() { out.system += "\n\n" + boxNotes }
        out.tools = req.tools?.map { t in AITool(name: t.name, description: t.description, inputSchema: schema(t.input_schema)) }
        if let s = req.output_config?.format?.schema { out.output_config?.format?.schema = schema(s) }
        return out
    }

    /// Added to the box's prompt for DeepSeek only (Claude's stays byte-identical and under its budget): where the box
    /// evals found it reading messages differently.
    static let boxNotes = """
        More on how to say things:
        - Timetable: title each period with its number ("P2 Spare"), numbering every block in the order given from P1, \
        spares and lunch included, all under School (School › Lunch, School › Spare). Limit each A/B or odd/even series to the school weekdays ({"all":[…]}). Swapped \
        periods keep their own numbers and lengths: lay them out again from the day's start in the new order. \
        Example: "math p1 8:00-9:00, spare until 10:30, lunch until 11:00, art until 12:00; even dates p1 and p2 swap \
        and p3 and p4 swap" is odd dates P1 Math 8:00–9:00, P2 Spare 9:00–10:30, P3 Lunch 10:30–11:00, P4 Art \
        11:00–12:00; even dates P2 Spare 8:00–9:30, P1 Math 9:30–10:30, P4 Art 10:30–11:30, P3 Lunch 11:30–12:00.
        - Seeing someone "in period 2 tomorrow / on Friday": entry add (not a task) over that date's occurrence of P2 \
        from the context, with start and end as "yyyy-MM-dd HH:mm".
        - weekdays count from Sunday: 1 Sun, 2 Mon, 3 Tue, 4 Wed, 5 Thu, 6 Fri, 7 Sat.
        - "Done X" when X is an open task: task done only (it stops its running session itself), never also entry stop.
        - A past time without am/pm is the latest one that has passed ("10 till 11:30" said at 14:00 is this morning).
        - "Don't plan anything after 10 tonight": rule add for today with limits {"noStudyAfter":"22:00"}, not entry changes.
        - A follow-up that only adds a detail ("it's due in my data period") changes what the last turn made (its ref); \
        it isn't a revision.
        - "School was normal": entry confirm (ref@date) for each of that day's school entries, spares and lunch included.
        - queries: "homework" is titles ["homework"].
        """

    public static func isDeepSeek(_ model: String) -> Bool { model.lowercased().contains("deepseek") }

    /// What a call cost; nil for calls that didn't go to DeepSeek.
    public static func dollars(model: String, tokens t: TokenCount) -> Double? {
        guard isDeepSeek(model) else { return nil }
        return (Double(t.input + t.cacheWrite) * prices.input + Double(t.cacheRead) * prices.cacheRead
                + Double(t.output) * prices.output) / 1_000_000
    }

    public static func schema(_ s: JSONValue) -> JSONValue {
        guard case .object(var o) = s else { return s }
        if let items = o["items"] { o["items"] = schema(items) }
        guard case .object(let props)? = o["properties"], !props.isEmpty else { return .object(o) }
        let required = requiredKeys(o)
        if required.isEmpty {
            let keys = props.keys.sorted().map { "\($0): \(shape(props[$0]!))" }.joined(separator: ", ")
            let said = o["description"]?.stringValue.map { $0 + " " } ?? ""
            return ["type": "object", "description": .string(said + "Only the keys that apply: " + keys)]
        }
        var fitted: [String: JSONValue] = [:]
        for (k, p) in props { fitted[k] = required.contains(k) ? schema(p) : nullable(schema(p)) }
        o["properties"] = .object(fitted)
        o["required"] = .array(props.keys.sorted().map { .string($0) })
        return .object(o)
    }

    static func requiredKeys(_ o: [String: JSONValue]) -> Set<String> {
        guard case .array(let r)? = o["required"] else { return [] }
        return Set(r.compactMap(\.stringValue))
    }

    static func nullable(_ s: JSONValue) -> JSONValue {
        guard case .object(var o) = s, case .string(let t)? = o["type"] else { return ["anyOf": [s, ["type": "null"]]] }
        o["type"] = [.string(t), "null"]
        if case .array(let e)? = o["enum"] { o["enum"] = .array(e + [.null]) }
        return .object(o)
    }

    /// A schema in a few words for a free object's description: `string`, `a|b`, `[{title: string, minutes?: integer}]`.
    static func shape(_ s: JSONValue) -> String {
        guard case .object(let o) = s else { return "any" }
        if case .array(let e)? = o["enum"] { return e.compactMap(\.stringValue).joined(separator: "|") }
        if let items = o["items"] { return "[\(shape(items))]" }
        if case .object(let props)? = o["properties"], !props.isEmpty {
            let required = requiredKeys(o)
            return "{" + props.keys.sorted().map { "\($0)\(required.contains($0) ? "" : "?"): \(shape(props[$0]!))" }
                .joined(separator: ", ") + "}"
        }
        return o["type"]?.stringValue ?? "any"
    }
}

extension JSONValue {
    /// Objects without their null keys: a nullable key the model left null wasn't given.
    var droppingNulls: JSONValue {
        switch self {
        case .object(let o): return .object(o.compactMapValues { $0 == .null ? nil : $0.droppingNulls })
        case .array(let a): return .array(a.map(\.droppingNulls))
        default: return self
        }
    }
}
