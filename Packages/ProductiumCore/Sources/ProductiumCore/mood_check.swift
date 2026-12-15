import Foundation

/// v2.1 §9: the mood check-in on two axes (How We Feel, State of Mind): energy × pleasantness, four quadrants, one
/// tap, and an optional word. Energy drives the plan, pleasantness the review. Stored as a `MoodEntry` (mood and
/// energy 1–5, the word as its note).
public enum MoodQuadrant: String, CaseIterable, Sendable {
    case excited, stressed, calm, drained

    public var pleasant: Bool { self == .excited || self == .calm }
    public var highEnergy: Bool { self == .excited || self == .stressed }
    public var mood: Int { pleasant ? 4 : 2 }
    public var energy: Int { highEnergy ? 4 : 2 }

    public var title: String {
        switch self {
        case .excited: return "Energized"
        case .stressed: return "Stressed"
        case .calm: return "Calm"
        case .drained: return "Drained"
        }
    }

    public var emoji: String {
        switch self {
        case .excited: return "😄"
        case .stressed: return "😣"
        case .calm: return "🙂"
        case .drained: return "😩"
        }
    }

    /// The optional word, one tap more.
    public var words: [String] {
        switch self {
        case .excited: return ["excited", "focused", "proud", "motivated"]
        case .stressed: return ["stressed", "anxious", "frustrated", "rushed"]
        case .calm: return ["calm", "content", "relaxed", "grateful"]
        case .drained: return ["tired", "bored", "sad", "sick"]
        }
    }

    /// The quadrant a logged mood falls in (a mood logged without energy counts as middling energy, so low).
    public init(_ m: MoodEntry) {
        let high = (m.energy ?? 3) >= 4, good = m.mood >= 3
        self = high ? (good ? .excited : .stressed) : (good ? .calm : .drained)
    }

    public func entry(word: String? = nil, at: Date) -> MoodEntry {
        MoodEntry(at: at, mood: mood, energy: energy, note: word)
    }
}
