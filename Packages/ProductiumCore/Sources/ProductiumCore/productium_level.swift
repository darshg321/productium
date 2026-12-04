public enum WorkSkill: String, CaseIterable, Hashable, Sendable {
    case studying = "Studying"
    case projects = "Projects"
    case practice = "Practice"
    case otherWork = "Other Work"

    init(category: CategoryID, kind: TaskKind?, tree: CategoryTree) {
        switch kind {
        case .project, .essay, .application: self = .projects
        case .practice: self = .practice
        case .assignment, .quiz, .test, .reading: self = .studying
        default:
            if tree.isUnder(category, CategoryTree.studying) { self = .studying }
            else if tree.isUnder(category, CategoryTree.extracurricular) { self = .practice }
            else { self = .otherWork }
        }
    }
}

public struct ProductiumLevel: Equatable, Sendable {
    public let level: Int
    public let earned: Int
    public let required: Int

    public init(xp: Int) {
        var remaining = max(0, xp)
        var level = 1
        var threshold = 100
        while remaining >= threshold {
            remaining -= threshold
            level += 1
            threshold += 20
        }
        self.level = level
        earned = remaining
        required = threshold
    }
}
