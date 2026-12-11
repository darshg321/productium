import Foundation

public struct TaskSourceLink: Codable, Hashable, Sendable {
    public let board: String
    public let request: String
    public let elementIds: [String]
    public let fileIds: [String]
    public let text: String

    public init(board: String, request: String, elementIds: [String], fileIds: [String] = [], text: String = "") {
        self.board = board
        self.request = request
        self.elementIds = elementIds
        self.fileIds = fileIds
        self.text = text
    }

    public var key: String { "\(board):\(request)" }
}

public struct TaskDeadline: Codable, Hashable, Sendable {
    public enum Precision: String, Codable, Sendable { case day, time }
    public let date: Date
    public let precision: Precision
    public let timeZone: String
    public let sourceKey: String?
    public let quote: String?
    public let fileId: String?

    public init(date: Date, precision: Precision = .time, timeZone: TimeZone, sourceKey: String? = nil,
                quote: String? = nil, fileId: String? = nil) {
        self.date = date
        self.precision = precision
        self.timeZone = timeZone.identifier
        self.sourceKey = sourceKey
        self.quote = quote
        self.fileId = fileId
    }
}

public struct TaskRequirement: Codable, Hashable, Sendable {
    public let quote: String
    public let fileId: String?

    public init?(quote: String, fileId: String?, source: TaskSourceLink, sentFiles: Set<String>) {
        let quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty, quote.count <= 300 else { return nil }
        if let fileId, !fileId.isEmpty {
            guard sentFiles.contains(fileId), source.fileIds.contains(fileId) else { return nil }
            self.fileId = fileId
        } else {
            guard source.text.localizedCaseInsensitiveContains(quote) else { return nil }
            self.fileId = nil
        }
        self.quote = quote
    }
}

public struct TaskIntakeSuggestion: Decodable, Sendable {
    public struct Candidate: Decodable, Sendable {
        public let date: String
        public let quote: String
        public let fileId: String?

        public init(date: String, quote: String, fileId: String? = nil) {
            self.date = date
            self.quote = quote
            self.fileId = fileId
        }
    }

    public struct Step: Decodable, Sendable {
        public let title: String
        public let doneWhen: String
        public let minutes: Int
        public let low: Int
        public let high: Int
        public let quote: String?
        public let fileId: String?
    }

    public let title: String
    public let kind: TaskKind
    public let deadlines: [Candidate]
    public let steps: [Step]

    public static let schema = Schemas.obj([
        "title": Schemas.str, "kind": Schemas.strEnum(TaskKind.allCases.map(\.rawValue)),
        "deadlines": Schemas.arr(Schemas.obj(["date": Schemas.str, "quote": Schemas.str, "fileId": Schemas.str],
                                           required: ["date", "quote"])),
        "steps": Schemas.arr(Schemas.obj(["title": Schemas.str, "doneWhen": Schemas.str, "minutes": Schemas.int,
                                          "low": Schemas.int, "high": Schemas.int, "quote": Schemas.str, "fileId": Schemas.str],
                                         required: ["title", "doneWhen", "minutes", "low", "high"])),
    ], required: ["title", "kind", "deadlines", "steps"])

    public static func deadlines(_ candidates: [Candidate], source: TaskSourceLink, sentFiles: Set<String>,
                                 calendar: Calendar) -> [TaskDeadline] {
        var result: [TaskDeadline] = []
        for c in candidates {
            guard let evidence = TaskRequirement(quote: c.quote, fileId: c.fileId, source: source, sentFiles: sentFiles) else { continue }
            let format: String
            switch c.date.count {
            case 10: format = "yyyy-MM-dd"
            case 16: format = "yyyy-MM-dd'T'HH:mm"
            default: continue
            }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = calendar.timeZone
            f.dateFormat = format
            guard let parsed = f.date(from: c.date), f.string(from: parsed) == c.date else { continue }
            let dayOnly = c.date.count == 10
            let date = dayOnly ? Days.dayInterval(parsed, calendar).end.addingTimeInterval(-60) : parsed
            let deadline = TaskDeadline(date: date, precision: dayOnly ? .day : .time, timeZone: calendar.timeZone,
                                        sourceKey: source.key, quote: evidence.quote, fileId: evidence.fileId)
            if !result.contains(where: { $0.date == deadline.date && $0.precision == deadline.precision }) { result.append(deadline) }
        }
        return result.filter { day in
            day.precision == .time || !result.contains { $0.precision == .time && calendar.isDate(day.date, inSameDayAs: $0.date) }
        }
    }
}

public struct TaskApprovalStep: Hashable, Identifiable, Sendable {
    public let id = UUID()
    public var title: String
    public var doneWhen: String
    public var minutes: Int
    public var bounds: EstimateBounds?
    public var requirement: TaskRequirement?

    public init(title: String = "", doneWhen: String = "", minutes: Int = 30, bounds: EstimateBounds? = nil,
                requirement: TaskRequirement? = nil) {
        self.title = title
        self.doneWhen = doneWhen
        self.minutes = minutes
        self.bounds = bounds
        self.requirement = requirement
    }
}

public struct TaskApprovalReceipt: Codable, Hashable, Sendable {
    public let taskId: UUID?
    public let title: String?

    public init(task: WorkItem? = nil) {
        taskId = task?.id
        title = task?.title
    }
}

public enum TaskApproval {
    public enum Failure: String, Error {
        case removed = "This task was removed."
        case duplicate = "A task with this title is already due that day. Open it to attach the source."
    }

    @discardableResult
    public static func save(_ item: WorkItem, replacing: Bool, steps: [TaskApprovalStep] = [], source: TaskSourceLink? = nil,
                            in state: inout AppState, now: Date, calendar: Calendar) throws -> TaskApprovalReceipt {
        if let source, let receipt = state.taskApprovalReceipts[source.key] { return receipt }
        var task = item
        if let source {
            let links = task.sourceLinks ?? []
            if !links.contains(where: { $0.key == source.key }) { task.sourceLinks = links + [source] }
        }
        if replacing {
            guard let i = state.items.firstIndex(where: { $0.id == item.id }) else { throw Failure.removed }
            let old = state.items[i]
            if old.due != task.due {
                for j in state.items.indices where state.items[j].parentId == old.id && state.items[j].isOpen {
                    if state.items[j].due == old.due || state.items[j].due > task.due { state.items[j].due = task.due }
                }
            }
            state.items[i] = task
        } else {
            guard !state.items.contains(where: {
                $0.parentId == nil && $0.isOpen && $0.title.plainKey == task.title.plainKey && calendar.isDate($0.due, inSameDayAs: task.due)
            }) else { throw Failure.duplicate }
            state.items.append(task)
        }
        addingSteps(steps, to: task, items: &state.items, source: source, now: now)
        let receipt = TaskApprovalReceipt(task: task)
        if let source { state.taskApprovalReceipts[source.key] = receipt }
        return receipt
    }

    private static func addingSteps(_ drafts: [TaskApprovalStep], to parent: WorkItem, items: inout [WorkItem],
                                   source: TaskSourceLink?, now: Date) {
        guard parent.parentId == nil, parent.isOpen else { return }
        let existing = items.filter { $0.parentId == parent.id }
        var names = Set(existing.map { $0.title.plainKey })
        var previous = existing.max { ($0.createdAt, $0.due) < ($1.createdAt, $1.due) }
        let start = max(now, (previous?.createdAt ?? now).addingTimeInterval(1))
        for (i, draft) in drafts.prefix(20).enumerated() {
            let title = String(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            guard !title.isEmpty, (5...100_000).contains(draft.minutes), names.insert(title.plainKey).inserted else { continue }
            var step = WorkItem(title: title, kind: parent.kind, subject: parent.subject, due: parent.due,
                                estimateMinutes: draft.minutes, importance: parent.importance, difficulty: parent.difficulty,
                                parentId: parent.id, notes: draft.doneWhen.isEmpty ? nil : draft.doneWhen,
                                createdAt: start.addingTimeInterval(Double(i)), color: parent.color)
            step.category = parent.category
            step.notBefore = parent.notBefore
            step.prerequisiteStep = previous?.id
            step.reviseEstimate(draft.minutes, bounds: draft.bounds)
            step.sourceLinks = source.map { [$0] }
            step.requirement = draft.requirement
            items.append(step)
            previous = step
        }
    }
}
