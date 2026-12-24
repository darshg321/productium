import Foundation

/// The Board as a braindump: what you put on it goes into the Inbox by itself, one message per note. The server hands
/// each note over once, and again with what it said before when you edit it.
public enum BoardNotes {
    /// Starts an outbox item's context when it's a note, so the box reads it as one rather than as an answer.
    public static let mark = "On my Board"

    public static func context(was: String?) -> String {
        let how = "a braindump, so do what it clearly asks for or reports and leave ideas and scribbles alone"
        guard let was = was?.trimmingCharacters(in: .whitespacesAndNewlines), !was.isEmpty else { return "\(mark): \(how)" }
        return "\(mark), edited: it said “\(was.prefix(500))” and that was already taken in, so change only what's different"
    }

    /// What the page shows under the note: what changed, or nothing when it was only a thought.
    public static func line(changes: [String], needsYou: Bool) -> String {
        if needsYou { return "Needs your OK on Today" }
        return String(changes.joined(separator: " · ").prefix(200))
    }

    public static let queued = "Saved in your Inbox, goes in when it can"
}
