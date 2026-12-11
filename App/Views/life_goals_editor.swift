import SwiftUI
import ProductiumCore

/// Goals in one place: what you're working toward (with milestones and linked tasks), the time targets that measure
/// it, and everyday targets that belong to no goal. Finished steps linked to a goal show under Review → Progress.
struct GoalsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var editing: LifeGoal?
    @State private var editingTarget: Goal?

    var body: some View {
        let targets = model.state.goals.filter { $0.active && $0.measure != .trackingGaps }
        let everyday = targets.filter { t in t.lifeGoalId.map { id in !model.state.lifeGoals.contains { $0.id == id } } ?? true }
        let suggestions = model.suggestedGoals
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader("Goals")
            Text("Something you want to achieve. Add milestones, link tasks from task details, and give it a target like “Studying 5h a week”. Finished tasks linked to it show under Review → Progress.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(model.state.lifeGoals.filter { $0.parentId == nil }) { goal in
                Card {
                    row(goal, root: true)
                    ForEach(model.state.lifeGoals.filter { $0.parentId == goal.id }) { milestone in
                        row(milestone, root: false).padding(.leading, 10)
                    }
                    ForEach(targets.filter { $0.lifeGoalId == goal.id }) { targetRow($0) }
                    HStack(spacing: 16) {
                        Button("Milestone", systemImage: "plus") { editing = LifeGoal(title: "", parentId: goal.id) }
                        Button("Target", systemImage: "plus") { editingTarget = newTarget(for: goal.id) }
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                }
            }
            Button("Add Goal", systemImage: "plus") { editing = LifeGoal(title: "") }
                .buttonStyle(.bordered)
            if !everyday.isEmpty || !suggestions.isEmpty {
                TitledCard("Everyday Targets") {
                    ForEach(everyday) { targetRow($0) }
                    ForEach(suggestions) { s in
                        HStack {
                            Text("\(s.title) \(s.direction == .atMost ? "under" : "at least") \(minutesLabel(s.target, .long)) a \(s.period.rawValue)")
                                .font(.subheadline)
                            Spacer()
                            Button("Add") { model.addGoal(s) }.buttonStyle(.bordered)
                        }
                    }
                    Button("Target", systemImage: "plus") { editingTarget = newTarget(for: nil) }
                        .buttonStyle(.borderless).font(.subheadline)
                }
            }
        }
        .sheet(item: $editing) { goal in LifeGoalForm(goal: goal) }
        .sheet(item: $editingTarget) { target in TargetForm(target: target) }
    }

    private func newTarget(for goal: UUID?) -> Goal {
        var g = Goal(title: "Studying", measure: .category(CategoryTree.studying), period: .week, target: 5 * 60, createdAt: Date())
        g.lifeGoalId = goal
        return g
    }

    private func row(_ goal: LifeGoal, root: Bool) -> some View {
        let tasks = model.state.items.filter { $0.lifeGoalId == goal.id }
        return Button { editing = goal } label: {
            HStack(spacing: 10) {
                Image(systemName: goal.completedAt != nil ? "checkmark.circle.fill" : root ? "flag" : "circle")
                    .foregroundStyle(root ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.title).font(root ? .headline : .subheadline)
                    if !tasks.isEmpty || goal.target != nil {
                        let due = goal.target.map { $0.formatted(date: .abbreviated, time: .omitted) }
                        let count = tasks.isEmpty ? nil : "\(tasks.filter(\.isDone).count)/\(tasks.count) tasks done"
                        Text([due, count].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func targetRow(_ target: Goal) -> some View {
        let p = model.progress(target)
        return Button { editingTarget = target } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "target").foregroundStyle(.orange)
                    Text(p.line).font(.subheadline)
                    Spacer()
                    Text(target.period == .day ? "Today" : "This week").font(.caption).foregroundStyle(.secondary)
                }
                ProgressView(value: p.fraction)
                    .tint(target.direction == .atMost ? (p.met ? .green : .orange) : (p.met ? .green : .blue))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LifeGoalForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var goal: LifeGoal
    @State private var confirmingDelete = false

    init(goal: LifeGoal) { _goal = State(initialValue: goal) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $goal.title)
                Toggle("Set a target date", isOn: Binding(get: { goal.target != nil }, set: { goal.target = $0 ? Date() : nil }))
                if goal.target != nil {
                    DatePicker("Target Date", selection: Binding(get: { goal.target ?? Date() }, set: { goal.target = $0 }),
                               displayedComponents: .date)
                }
                if model.state.lifeGoals.contains(where: { $0.id == goal.id }) {
                    Toggle("Completed", isOn: Binding(get: { goal.completedAt != nil },
                                                     set: { goal.completedAt = $0 ? Date() : nil }))
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                }
            }
            .navigationTitle(goal.parentId == nil ? "Goal" : "Milestone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(goal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete \(goal.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            } message: {
                Text("Linked tasks and targets are kept, but unlinked. Deleting a goal also removes its milestones.")
            }
        }
    }

    private func save() {
        goal.title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasDone = model.state.lifeGoals.first { $0.id == goal.id }?.completedAt != nil
        if let i = model.state.lifeGoals.firstIndex(where: { $0.id == goal.id }) {
            model.state.lifeGoals[i] = goal
        } else {
            model.state.lifeGoals.append(goal)
        }
        if goal.completedAt != nil && !wasDone && model.state.rewardSettings.level != .off {
            model.present(RewardMoment(kind: .milestone, intensity: .big, title: "\(goal.title) achieved",
                                       detail: nil, at: Date()))
        }
        model.save()
        dismiss()
    }

    private func delete() {
        let ids = Set(model.state.lifeGoals.filter { $0.id == goal.id || $0.parentId == goal.id }.map(\.id))
        model.state.lifeGoals.removeAll { ids.contains($0.id) }
        for i in model.state.items.indices where model.state.items[i].lifeGoalId.map(ids.contains) == true {
            model.state.items[i].lifeGoalId = nil
        }
        for i in model.state.goals.indices where model.state.goals[i].lifeGoalId.map(ids.contains) == true {
            model.state.goals[i].lifeGoalId = nil
        }
        model.save()
        dismiss()
    }
}

/// A time target ("Studying at least 5h a week") or a count of tasks finished, for a goal or on its own.
private struct TargetForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var target: Goal
    @State private var category: CategoryID

    init(target: Goal) {
        _target = State(initialValue: target)
        if case .category(let c) = target.measure { _category = State(initialValue: c) } else { _category = State(initialValue: CategoryTree.studying) }
    }

    private var isNew: Bool { !model.state.goals.contains { $0.id == target.id } }
    private var countsTasks: Bool { target.measure == .tasksDone }

    var body: some View {
        let tree = model.state.categories
        NavigationStack {
            Form {
                Picker("Measure", selection: Binding(get: { countsTasks }, set: { tasks in
                    target.measure = tasks ? .tasksDone : .category(category)
                    target.target = tasks ? 3 : 5 * 60
                    target.direction = .atLeast
                })) {
                    Text("Time").tag(false)
                    Text("Tasks Done").tag(true)
                }
                .pickerStyle(.segmented)
                if !countsTasks {
                    Picker("Category", selection: Binding(get: { category }, set: { c in
                        category = c
                        target.measure = .category(c)
                    })) {
                        ForEach(tree.nodes) { node in Text(tree.pathText(node.id)).tag(node.id) }
                    }
                    Picker("Direction", selection: $target.direction) {
                        Text("At Least").tag(Goal.Direction.atLeast)
                        Text("At Most").tag(Goal.Direction.atMost)
                    }
                    Stepper("\(minutesLabel(target.target, .long))", value: $target.target, in: 15...(40 * 60), step: 15)
                } else {
                    Stepper("\(target.target) task\(target.target == 1 ? "" : "s")", value: $target.target, in: 1...30)
                }
                Picker("Every", selection: $target.period) {
                    Text("Day").tag(Goal.Period.day)
                    Text("Week").tag(Goal.Period.week)
                }
                Picker("Goal", selection: $target.lifeGoalId) {
                    Text("None (everyday)").tag(UUID?.none)
                    ForEach(model.state.lifeGoals.filter { $0.parentId == nil }) { goal in Text(goal.title).tag(Optional(goal.id)) }
                }
                if !isNew {
                    Button("Delete Target", role: .destructive) {
                        model.removeGoal(target.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle(isNew ? "New Target" : "Target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func save() {
        if case .category(let c) = target.measure { target.title = model.state.categories.node(c)?.name ?? target.title }
        if countsTasks { target.title = "Tasks" }
        if let i = model.state.goals.firstIndex(where: { $0.id == target.id }) {
            target.origin = target.origin == .ai ? .you : target.origin
            model.state.goals[i] = target
            model.save()
        } else {
            model.addGoal(target)
        }
        dismiss()
    }
}
