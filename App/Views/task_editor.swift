import SwiftUI
import ProductiumCore

struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let item: WorkItem?
    let request: WhiteboardRequest?
    let source: TaskSourceLink?
    private var attachOnly: Bool { request?.kind == .attach }
    @State private var title: String
    @State private var kind: TaskKind
    @State private var due: Date
    @State private var dueChosen: Bool
    @State private var notBefore: Date?
    @State private var likely: String
    @State private var low: String
    @State private var high: String
    @State private var firstStep: String
    @State private var notes: String
    @State private var steps: [TaskApprovalStep] = []
    @State private var candidates: [TaskDeadline] = []
    @State private var selectedDeadline: TaskDeadline?
    @State private var loading = false
    @State private var error: String?
    @State private var usedSuggestion = false

    init(item: WorkItem? = nil, request: WhiteboardRequest? = nil, board: String? = nil) {
        self.item = item
        self.request = request
        source = board.flatMap { request?.source(on: $0) }
        _title = State(initialValue: item?.title ?? "")
        _kind = State(initialValue: item?.kind ?? .other)
        let now = Date()
        let nextEvening = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 18, minute: 0), matchingPolicy: .nextTime)
        _due = State(initialValue: item?.due ?? nextEvening ?? now)
        _dueChosen = State(initialValue: request == nil || item != nil)
        _notBefore = State(initialValue: item?.notBefore)
        _likely = State(initialValue: item.map { String($0.estimateMinutes) } ?? "")
        _low = State(initialValue: item?.estimateBounds.map { String($0.lower) } ?? "")
        _high = State(initialValue: item?.estimateBounds.map { String($0.upper) } ?? "")
        _firstStep = State(initialValue: item?.firstStep ?? "")
        _notes = State(initialValue: item?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let source { sourceSection(source) }
                if attachOnly {
                    if let item { LabeledContent("Attach to", value: item.title) }
                } else {
                    detailSection
                    estimateSection
                    Section {
                        TextField("First action", text: $firstStep)
                        TextField("Notes", text: $notes, axis: .vertical)
                    }
                    if item?.parentId == nil && item?.isOpen != false { stepSection }
                }
                if let error { Text(error).foregroundStyle(Theme.alert) }
            }
            .disabled(loading)
            .onChange(of: kind) { _, _ in usedSuggestion = false }
            .navigationTitle(request != nil ? "Review Selection" : item == nil ? "New Task" : "Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(source == nil ? "Save" : attachOnly ? "Attach" : "Approve", action: save).disabled(loading)
                }
            }
        }
    }

    private func sourceSection(_ source: TaskSourceLink) -> some View {
        Section("Whiteboard Selection") {
            if !source.text.isEmpty { Text(source.text).textSelection(.enabled) }
            if !source.fileIds.isEmpty {
                DisclosureGroup("Images (\(source.fileIds.count))") {
                    ForEach(source.fileIds, id: \.self) { id in WhiteboardSourceImage(board: source.board, file: id) }
                }
            }
            if !attachOnly {
                if loading { ProgressView("Reading selection…") }
                else if model.aiAllowed(.breakdown) {
                    Button("Suggest From Selection", systemImage: "sparkles") { Task { await suggest() } }
                }
            }
        }
    }

    private var detailSection: some View {
        Section {
            TextField("Title", text: $title)
            Picker("Type", selection: $kind) {
                ForEach(TaskKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if !candidates.isEmpty {
                if candidates.count > 1 { Text("The source gives different dates. Choose the deadline.").foregroundStyle(Theme.alert) }
                ForEach(candidates, id: \.self) { deadline in
                    Button {
                        selectedDeadline = deadline
                        due = deadline.date
                        dueChosen = true
                        error = nil
                    } label: {
                        LabeledContent(deadline.date.formatted(date: .abbreviated, time: deadline.precision == .day ? .omitted : .shortened),
                                       value: deadline.quote ?? "Current deadline")
                            .foregroundStyle(selectedDeadline == deadline ? Theme.focus : .primary)
                    }
                }
            }
            if source != nil && !dueChosen {
                Button("Set Deadline") { dueChosen = true }
            } else {
                DatePicker("Due", selection: Binding(get: { due }, set: { due = $0; selectedDeadline = nil }))
            }
            Toggle("Not Before", isOn: Binding(get: { notBefore != nil }, set: { notBefore = $0 ? Date() : nil }))
            if let start = notBefore {
                DatePicker("Earliest Start", selection: Binding(get: { notBefore ?? start }, set: { notBefore = $0 }))
            }
        }
    }

    private var estimateSection: some View {
        let suggestion = EstimateSuggestion.make(history: model.state.taskHistory, kind: kind, likely: Int(likely), excluding: item?.id)
        return Section {
            TextField("Likely minutes (\(kind.defaultEstimate) by default)", text: $likely).keyboardType(.numberPad)
            TextField("Low (optional)", text: $low).keyboardType(.numberPad)
            TextField("High (optional)", text: $high).keyboardType(.numberPad)
            if let suggestion { suggestionRow(suggestion) }
        } header: {
            Text("Estimated Work")
        } footer: {
            Text("Include work already done. To give a range, enter both ends; the likely estimate must be between them.")
        }
    }

    /// From your own finished tasks of this kind; only applied if you tap Use.
    private func suggestionRow(_ s: EstimateSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(s.line, systemImage: "clock.arrow.circlepath").font(.subheadline).foregroundStyle(.secondary)
            if let m = s.minutes, !usedSuggestion {
                Button("Use \(minutesLabel(m, .long))") {
                    likely = String(m)
                    usedSuggestion = true
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private var stepSection: some View {
        Section {
            ForEach($steps) { $step in
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Step", text: $step.title)
                    TextField("Done when…", text: $step.doneWhen)
                    TextField("Minutes", value: $step.minutes, format: .number.grouping(.never)).keyboardType(.numberPad)
                    if let bounds = step.bounds {
                        Text("\(bounds.lower)–\(bounds.upper) min").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onChange(of: step.minutes) { _, _ in step.bounds = nil }
            }
            .onDelete { steps.remove(atOffsets: $0) }
            Button("Add Step", systemImage: "plus") { steps.append(TaskApprovalStep()) }.disabled(steps.count >= 20)
        } header: {
            Text("New Steps in Order")
        } footer: {
            if item != nil { Text("Existing steps and completed work stay as they are.") }
        }
    }

    private func suggest() async {
        guard let request, let source, let client = WhiteboardClient(), client.board == source.board, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let (suggestion, sent) = try await client.suggest(request, calendar: model.cal)
            guard !Task.isCancelled, WhiteboardClient()?.board == source.board else { return }
            if item == nil {
                title = suggestion.title
                kind = suggestion.kind
            }
            candidates = TaskIntakeSuggestion.deadlines(suggestion.deadlines, source: source, sentFiles: sent, calendar: model.cal)
            if let item, candidates.contains(where: { $0.date != item.due }) {
                let current = item.extendedFrom == nil ? item.deadline : nil
                candidates.append(current ?? TaskDeadline(date: item.due, timeZone: model.cal.timeZone))
            }
            if candidates.count == 1, let deadline = candidates.first {
                selectedDeadline = deadline
                due = deadline.date
                dueChosen = true
            } else if !candidates.isEmpty || item == nil {
                selectedDeadline = nil
                dueChosen = false
            }
            // A changed rubric: only steps the task doesn't have yet; finished and existing steps stay as they are.
            let existing = Set(model.state.items.filter { $0.parentId == item?.id && item != nil }.map { $0.title.plainKey })
            steps = suggestion.steps.prefix(20).compactMap { s in
                guard (5...100_000).contains(s.minutes), !existing.contains(s.title.plainKey) else { return nil }
                return TaskApprovalStep(title: s.title, doneWhen: s.doneWhen, minutes: s.minutes,
                                        bounds: EstimateBounds(lower: s.low, likely: s.minutes, upper: s.high))
            }
        } catch {
            if !Task.isCancelled { self.error = "Couldn't read the selection. You can still edit it yourself." }
        }
    }

    private func save() {
        if let source, WhiteboardClient()?.board != source.board { error = "The connected Whiteboard changed."; return }
        let current = item.flatMap { original in model.state.items.first { $0.id == original.id } }
        if item != nil && current == nil { error = "This task was removed."; return }
        if attachOnly {
            guard let current else { error = "Choose a task to attach to."; return }
            commit(current, replacing: true, steps: [])
            return
        }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { error = "Enter a task title."; return }
        guard dueChosen else { error = "Choose a deadline before approving. The selection will stay pending."; return }
        guard notBefore.map({ $0 < due }) ?? true else { error = "Earliest start must be before the due time."; return }
        guard let minutes = likely.isEmpty ? kind.defaultEstimate : Int(likely), (5...100_000).contains(minutes) else {
            error = "Enter a likely estimate between 5 and 100,000 minutes."; return
        }
        let bounds = Int(low).flatMap { lower in Int(high).flatMap { EstimateBounds(lower: lower, likely: minutes, upper: $0) } }
        guard (low.isEmpty && high.isEmpty) || bounds != nil else {
            error = "Enter a valid low and high estimate."; return
        }
        guard steps.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (5...100_000).contains($0.minutes) }) else {
            error = "Give each step a title and a valid estimate, or remove it."; return
        }
        if let current, let item, current != item { error = "This task changed while you were editing. Reopen it to review the latest version."; return }
        var task = current ?? WorkItem(title: name, kind: kind, due: due, estimateMinutes: minutes)
        if current == nil, TaskDetailEstimates.asks(task) { task.needsDetails = true }
        task.title = String(name.prefix(120))
        task.kind = kind
        task.due = due
        task.deadline = selectedDeadline ?? task.deadline ?? TaskDeadline(date: due, timeZone: model.cal.timeZone)
        task.notBefore = notBefore
        task.firstStep = firstStep.isEmpty ? nil : firstStep
        task.notes = notes.isEmpty ? nil : notes
        task.reviseEstimate(minutes, bounds: bounds)
        commit(task, replacing: current != nil, steps: steps)
    }

    private func commit(_ task: WorkItem, replacing: Bool, steps: [TaskApprovalStep]) {
        do {
            try model.approveTask(task, replacing: replacing, steps: steps, source: source)
            if source != nil { Task { await model.refreshWhiteboard() } }
            dismiss()
        } catch let failure as TaskApproval.Failure { error = failure.rawValue }
        catch { self.error = "Couldn't save. Nothing was sent to Whiteboard." }
    }
}

struct WhiteboardSourceImage: View {
    let board: String
    let file: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Selected Whiteboard image") }
            else if failed { Text("Image unavailable").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .task {
            guard let client = WhiteboardClient(), client.board == board else { failed = true; return }
            do { image = UIImage(data: try await client.file(file)); failed = image == nil }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}
