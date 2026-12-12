import Foundation

struct LooseJSON {
    enum Context { case key, objectValue, arrayItem }

    let c: [Character]
    var i: Int
    var cut = false

    static let quotes: [Character: [Character]] = [
        "\"": ["\""], "'": ["'"], "“": ["”", "“", "\""], "”": ["”", "\""], "‘": ["’", "'"], "`": ["`"],
    ]
    static let maxDepth = 48

    init(_ chars: [Character], at start: Int) { c = chars; i = start }

    mutating func skipSpace() {
        while i < c.count {
            if c[i].isWhitespace { i += 1 }
            else if c[i] == "/", i + 1 < c.count, c[i + 1] == "/" {
                while i < c.count, !c[i].isNewline { i += 1 }
            } else if c[i] == "/", i + 1 < c.count, c[i + 1] == "*" {
                i += 2
                while i < c.count, !(c[i] == "*" && i + 1 < c.count && c[i + 1] == "/") { i += 1 }
                i = min(c.count, i + 2)
            } else { break }
        }
    }

    mutating func value(_ ctx: Context, depth: Int = 0) -> JSONValue? {
        skipSpace()
        guard i < c.count else { cut = true; return nil }
        if depth > Self.maxDepth { i = c.count; cut = true; return nil }
        if c[i] == "{" { return object(depth) }
        if c[i] == "[" { return array(depth) }
        if let closers = Self.quotes[c[i]] { return .string(string(closers, ctx)) }
        return bare()
    }

    mutating func object(_ depth: Int) -> JSONValue {
        i += 1
        var o: [String: JSONValue] = [:]
        while true {
            skipSpace()
            guard i < c.count else { cut = true; break }
            if c[i] == "}" { i += 1; break }
            if c[i] == "]" { break }
            if c[i] == "," { i += 1; continue }
            let key: String
            if let closers = Self.quotes[c[i]] { key = string(closers, .key) } else { key = bareKey() }
            skipSpace()
            guard i < c.count else { cut = true; break }
            guard c[i] == ":" || c[i] == "=" else { continue }
            i += 1
            guard let v = value(.objectValue, depth: depth + 1) else { break }
            o[key] = v
        }
        return .object(o)
    }

    mutating func array(_ depth: Int) -> JSONValue {
        i += 1
        var a: [JSONValue] = []
        while true {
            skipSpace()
            guard i < c.count else { cut = true; break }
            if c[i] == "]" { i += 1; break }
            if c[i] == "}" { break }
            if c[i] == "," || c[i] == ":" { i += 1; continue }
            guard let v = value(.arrayItem, depth: depth + 1) else { break }
            if cut { if case .string = v { a.append(v) }; break }
            a.append(v)
        }
        return .array(a)
    }

    mutating func bareKey() -> String {
        let start = i
        while i < c.count, !":=,}]".contains(c[i]), !c[i].isNewline { i += 1 }
        return String(c[start..<i]).trimmingCharacters(in: .whitespaces)
    }

    mutating func bare() -> JSONValue {
        let start = i
        while i < c.count, !",}]".contains(c[i]), !c[i].isNewline { i += 1 }
        let t = String(c[start..<i]).trimmingCharacters(in: .whitespaces)
        switch t.lowercased() {
        case "": return .null
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null", "none", "nil", "undefined", "nan": return .null
        default:
            if let n = Double(t), n.isFinite { return .number(n) }
            return .string(t)
        }
    }

    mutating func string(_ closers: [Character], _ ctx: Context) -> String {
        i += 1
        var out = ""
        while i < c.count {
            let ch = c[i]
            if ch == "\\" {
                i += 1
                guard i < c.count else { break }
                switch c[i] {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "b", "f": break
                case "u":
                    if let s = unicodeEscape() { out.unicodeScalars.append(s) }
                default: out.append(c[i])
                }
                i += 1
                continue
            }
            if closers.contains(ch), closes(after: i + 1, ctx) { i += 1; return out }
            out.append(ch)
            i += 1
        }
        cut = true
        return out
    }

    mutating func unicodeEscape() -> Unicode.Scalar? {
        func hex(_ at: Int) -> UInt32? {
            guard at + 4 <= c.count else { return nil }
            return UInt32(String(c[at..<at + 4]), radix: 16)
        }
        guard let hi = hex(i + 1) else { return nil }
        i += 4
        if (0xD800..<0xDC00).contains(hi) {
            guard i + 2 < c.count, c[i + 1] == "\\", c[i + 2] == "u", let lo = hex(i + 3), (0xDC00..<0xE000).contains(lo) else { return nil }
            i += 6
            return Unicode.Scalar(0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00))
        }
        return Unicode.Scalar(hi)
    }

    func next(from j: Int) -> Int {
        var j = j
        while j < c.count, c[j].isWhitespace { j += 1 }
        return j
    }

    func closes(after j: Int, _ ctx: Context) -> Bool {
        let j = next(from: j)
        guard j < c.count else { return true }
        switch ctx {
        case .key: return ":=,}".contains(c[j])
        case .arrayItem: return ",]}".contains(c[j])
        case .objectValue:
            if c[j] == "}" || c[j] == "]" { return true }
            if c[j] == "," { return keyAhead(j + 1) }
            return Self.quotes[c[j]] != nil && keyAhead(j)
        }
    }

    func keyAhead(_ j: Int) -> Bool {
        var j = next(from: j)
        guard j < c.count else { return true }
        if c[j] == "}" { return true }
        if let closers = Self.quotes[c[j]] {
            j += 1
            let limit = min(c.count, j + 80)
            while j < limit, !closers.contains(c[j]), !c[j].isNewline { j += 1 }
            guard j < limit, closers.contains(c[j]) else { return false }
            j = next(from: j + 1)
            return j >= c.count || c[j] == ":"
        }
        guard c[j].isLetter || c[j] == "_" else { return false }
        while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" { j += 1 }
        j = next(from: j)
        return j < c.count && c[j] == ":"
    }
}
