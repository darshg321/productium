import Foundation

public enum StructuredRepair {
    public static func parse(_ raw: String) -> JSONValue? { parse(raw, depth: 0) }

    static func parse(_ raw: String, depth: Int) -> JSONValue? {
        let t = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !t.isEmpty, depth < 4 else { return nil }
        if let v = decode(t) {
            switch v {
            case .object, .array: return v
            case .string(let inner): return parse(inner, depth: depth + 1)
            default: return nil
            }
        }
        let chars = Array(t)
        for open in ["{", "["] as [Character] {
            var best: (value: JSONValue, weight: Int)?
            var i = 0
            while i < chars.count {
                guard chars[i] == open else { i += 1; continue }
                var reader = LooseJSON(chars, at: i)
                if let v = reader.value(.arrayItem) {
                    let w = weight(v)
                    if w > (best?.weight ?? 0) { best = (v, w) }
                }
                i = max(reader.i, i + 1)
            }
            if let best { return best.value }
        }
        return nil
    }

    static func decode(_ s: String) -> JSONValue? {
        guard let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: d)
    }

    static func weight(_ v: JSONValue) -> Int {
        switch v {
        case .object(let o): return o.reduce(0) { $0 + 1 + weight($1.value) }
        case .array(let a): return a.reduce(0) { $0 + weight($1) }
        case .null: return 0
        default: return 1
        }
    }

    public static func coerce(_ v: JSONValue, to schema: JSONValue) -> JSONValue {
        fit(v, schema, depth: 0) ?? empty(schema)
    }

    static func type(of schema: JSONValue) -> (type: String, schema: [String: JSONValue])? {
        guard case .object(let sc) = schema, case .string(let type)? = sc["type"] else { return nil }
        return (type, sc)
    }

    static func empty(_ schema: JSONValue) -> JSONValue {
        guard let (type, sc) = type(of: schema) else { return .null }
        switch type {
        case "string": return .string("")
        case "integer", "number": return .number(0)
        case "boolean": return .bool(false)
        case "array": return .array([])
        case "object":
            guard case .object(let props)? = sc["properties"] else { return .object([:]) }
            return .object(Dictionary(uniqueKeysWithValues: required(sc).compactMap { k in props[k].map { (k, empty($0)) } }))
        default: return .null
        }
    }

    static func required(_ sc: [String: JSONValue]) -> [String] {
        guard case .array(let r)? = sc["required"] else { return [] }
        return r.compactMap { if case .string(let k) = $0 { return k }; return nil }
    }


    static func fit(_ v: JSONValue, _ schema: JSONValue, depth: Int) -> JSONValue? {
        guard let (type, sc) = type(of: schema) else { return v }
        guard depth < 24 else { return nil }
        switch type {
        case "object": return fitObject(v, schema, sc, depth: depth)
        case "array":
            let items = sc["items"]
            switch v {
            case .array(let a):
                guard let items else { return v }
                return .array(a.compactMap { $0 == .null ? nil : fit($0, items, depth: depth + 1) })
            case .string(let s):
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.hasPrefix("[") || t.hasPrefix("{"), let parsed = parse(t) { return fit(parsed, schema, depth: depth + 1) }
                return fit(.array(splitList(s)), schema, depth: depth + 1)
            case .null: return nil
            default: return fit(.array([v]), schema, depth: depth + 1)
            }
        case "integer", "number":
            var n: Double
            switch v {
            case .number(let x): n = x
            case .string(let s): guard let x = number(in: s) else { return nil }; n = x
            case .array(let a) where a.count == 1: return fit(a[0], schema, depth: depth + 1)
            default: return nil
            }
            guard n.isFinite else { return nil }
            if type == "integer" { n = max(-1e9, min(1e9, n.rounded())) }
            return .number(n)
        case "boolean":
            switch v {
            case .bool: return v
            case .number(let n): return .bool(n != 0)
            case .string(let s):
                switch s.lowercased().trimmingCharacters(in: .whitespaces) {
                case "true", "yes", "y", "1": return .bool(true)
                case "false", "no", "n", "0": return .bool(false)
                default: return nil
                }
            default: return nil
            }
        case "string":
            switch v {
            case .string(let s):
                guard case .array(let options)? = sc["enum"], !options.contains(v) else { return v }
                let match = options.first { if case .string(let o) = $0 { return o.plainKey == s.plainKey }; return false }
                return match ?? v
            case .number(let n): return .string(n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n))
            case .bool(let b): return .string(b ? "true" : "false")
            case .array(let a):
                let parts = a.compactMap { fit($0, schema, depth: depth + 1) }.compactMap { p -> String? in
                    if case .string(let s) = p { return s }; return nil
                }
                return parts.isEmpty ? nil : .string(parts.joined(separator: " "))
            default: return nil
            }
        default:
            return v
        }
    }

    static func fitObject(_ v: JSONValue, _ schema: JSONValue, _ sc: [String: JSONValue], depth: Int) -> JSONValue? {
        guard case .object(let props)? = sc["properties"] else {
            if case .object = v { return v }
            return nil
        }
        let byPlain = Dictionary(props.keys.map { ($0.plainKey, $0) }, uniquingKeysWith: { a, _ in a })
        switch v {
        case .object(let raw):
            var o: [String: JSONValue] = [:]
            for (k, val) in raw {
                guard let name = props[k] != nil ? k : byPlain[k.plainKey] else { continue }
                if props[k] != nil || o[name] == nil { o[name] = val }
            }
            if o.isEmpty {
                let inner = raw.values.compactMap { val -> JSONValue? in
                    switch val {
                    case .object, .array: return holds(val, byPlain) ? fit(val, schema, depth: depth + 1) : nil
                    case .string(let s):
                        guard let p = parse(s), holds(p, byPlain) else { return nil }
                        return fit(p, schema, depth: depth + 1)
                    default: return nil
                    }
                }
                if let best = inner.max(by: { weight($0) < weight($1) }) { return best }
            }
            for (k, val) in o {
                if let ps = props[k], val != .null, let fitted = fit(val, ps, depth: depth + 1) { o[k] = fitted } else { o[k] = nil }
            }
            for k in required(sc) where o[k] == nil { if let ps = props[k] { o[k] = empty(ps) } }
            return .object(o)
        case .string(let s):
            guard let parsed = parse(s) else { return nil }
            return fit(parsed, schema, depth: depth + 1)
        case .array(let a):
            if a.count == 1, holds(a[0], byPlain) { return fit(a[0], schema, depth: depth + 1) }
            let lists = props.filter { StructuredRepair.type(of: $0.value)?.type == "array" }
            guard lists.count == 1, let (key, ls) = lists.first, let fitted = fit(v, ls, depth: depth + 1) else { return nil }
            var o: [String: JSONValue] = [key: fitted]
            for k in required(sc) where o[k] == nil { if let ps = props[k] { o[k] = empty(ps) } }
            return .object(o)
        default:
            return nil
        }
    }

    static func holds(_ v: JSONValue, _ byPlain: [String: String]) -> Bool {
        switch v {
        case .object(let o): return o.keys.contains { byPlain[$0.plainKey] != nil }
        case .array(let a): return a.count == 1 && holds(a[0], byPlain)
        default: return false
        }
    }

    static func number(in s: String) -> Double? {
        var t = Substring(s.trimmingCharacters(in: .whitespaces))
        while let f = t.first, "~≈+".contains(f) { t = t.dropFirst() }
        let digits = t.prefix { "0123456789.-".contains($0) }
        guard let n = Double(digits) else { return nil }
        let rest = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).lowercased()
        return ["", "m", "min", "mins", "minute", "minutes", "%"].contains(rest) ? n : nil
    }

    static func splitList(_ s: String) -> [JSONValue] {
        s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { .string($0) }
    }
}
