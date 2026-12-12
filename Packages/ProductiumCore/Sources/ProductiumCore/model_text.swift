import Foundation

public enum ModelText {
    public static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)</?[a-z][\w:.-]*(?:\s+[^<>]*)?\s*/?>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<?parameter\s+name\s*=\s*(?:"[^"]*"|'[^']*'|[^\s<>]+)>?"#,
                                  with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func bullets(_ lines: [String]) -> [String] {
        var result: [String] = []
        for line in lines.map(clean) where !line.isEmpty {
            if line.first?.isLowercase == true, !result.isEmpty {
                result[result.count - 1] += " " + line
            } else {
                result.append(line)
            }
        }
        return result
    }
}
