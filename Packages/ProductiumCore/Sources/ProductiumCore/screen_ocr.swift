import Foundation

// The box's Screen Time rows (E3).

public enum ScreenOCR {
    /// E3: a row OCR made of a stray time or symbol (":2h", ">") isn't an app; "X" is.
    public static func isAppName(_ s: String) -> Bool {
        s.contains(where: \.isLetter) && s.range(of: #"^[\W\d_]*\d+\s*[hm]?[\W_]*$"#, options: .regularExpression) == nil
    }
}
