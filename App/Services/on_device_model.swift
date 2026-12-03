import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum OnDeviceModel {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    /// Files a title into one of the given category paths when no rule fits (free, instant, offline). nil: unsure or
    /// unavailable, and the caller keeps its fallback.
    static func categorise(_ title: String, paths: [String]) async -> String? {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *), available, !paths.isEmpty else { return nil }
        let session = LanguageModelSession(instructions: "You file a high-school student's activities into categories. Answer with one category exactly as written, or NONE.")
        let prompt = "Activity: \(title)\nCategories:\n" + paths.prefix(60).joined(separator: "\n")
        guard let answer = try? await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines),
              paths.contains(answer) else { return nil }
        return answer
        #else
        return nil
        #endif
    }
}
