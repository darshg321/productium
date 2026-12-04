import SwiftUI
import ProductiumCore

struct LifeGoalsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var editing: LifeGoal?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader("Life Goals")
            Text("Start with something you want to achieve in the next few months or years. Add milestones, then link tasks to them from task details.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(model.state.lifeGoals.filter { $0.parentId == nil }) { goal in
                Card {
                    row(goal, root: true)
                    ForEach(model.state.lifeGoals.filter { $0.parentId == goal.id }) { milestone in
                        row(milestone, root: false).padding(.leading, 10)
                    }
                    Button("Add Milestone", systemImage: "plus") { editing = LifeGoal(title: "", parentId: goal.id) }
                        .buttonStyle(.borderless)
                }
            }
            Button("Add Life Goal", systemImage: "plus") { editing = LifeGoal(title: "") }
                .buttonStyle(.bordered)
        }
        .sheet(item: $editing) { goal in LifeGoalForm(goal: goal) }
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
            .navigationTitle(goal.parentId == nil ? "Life Goal" : "Milestone")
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
                Text("Linked tasks will be kept, but unlinked. Deleting a life goal also removes its milestones.")
            }
        }
    }

    private func save() {
        goal.title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = model.state.lifeGoals.firstIndex(where: { $0.id == goal.id }) {
            model.state.lifeGoals[i] = goal
        } else {
            model.state.lifeGoals.append(goal)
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
        model.save()
        dismiss()
    }
}
