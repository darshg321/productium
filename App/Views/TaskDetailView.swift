import SwiftUI
import ProductiumCore

struct TaskDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemId: UUID
    @State private var clearing: WorkItem?
    @State private var editingEstimate = false
    @State private var estimateDraft = ""

    init(itemId: UUID) { self.itemId = itemId }

    var body: some View {
        if let item = model.state.items.first(where: { $0.id == itemId }) {
            let steps = model.state.items.filter { $0.parentId == item.id }.sorted { $0.due < $1.due }
            let ids: Set<UUID> = Set([item.id] + steps.map(\.id))
            let planned: [PlannedBlock] = model.state.plan.blocks.filter { b in
                guard b.isStudy, b.end > Date(), let id = b.itemId else { return false }
                return ids.contains(id)
            }
            let total = item.estimateMinutes
            List {
                Section {
                    HStack(spacing: 14) {
                        IconTile(symbol: item.kind.symbol, color: Theme.color(for: item, in: model.state), size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                            Text([item.kind.rawValue.capitalized, item.subject].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    LabeledContent("Due", value: "\(item.due.dayAndDate), \(item.due.hm)")
                    Button {
                        estimateDraft = String(total)
                        editingEstimate = true
                    } label: {
                        HStack {
                            Text("Estimated Work")
                            Spacer()
                            Label(durationLabel(total), systemImage: "pencil")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    let todayEnd = Days.dayInterval(Date(), model.cal).end
                    let todayMinutes = planned.filter { $0.start < todayEnd }.reduce(0) { $0 + $1.minutes }
                    if todayMinutes > 0 {
                        LabeledContent("Scheduled Today", value: durationLabel(todayMinutes))
                    }
                    if !model.state.lifeGoals.isEmpty {
                        Picker("Life Goal", selection: Binding(get: { item.lifeGoalId }, set: { id in
                            var changed = item
                            changed.lifeGoalId = id
                            model.update(changed)
                        })) {
                            Text("None").tag(nil as UUID?)
                            ForEach(model.state.lifeGoals.filter { $0.parentId == nil }) { goal in
                                Text(goal.title).tag(Optional(goal.id))
                                ForEach(model.state.lifeGoals.filter { $0.parentId == goal.id }) { step in
                                    Text("\(goal.title) › \(step.title)").tag(Optional(step.id))
                                }
                            }
                        }
                    }
                    if item.completedMinutes > 0 {
                        LabeledContent("Done So Far", value: durationLabel(item.completedMinutes))
                    }
                    if total > 0 {
                        ProgressView(value: min(1, Double(item.completedMinutes) / Double(total)))
                            .tint(Theme.focus)
                    }
                    if !item.topics.isEmpty {
                        LabeledContent("Covers", value: item.topics.joined(separator: ", "))
                    }
                } footer: {
                    if let short = model.state.plan.shortfalls[item.id], short > 0 {
                        Label("About \(durationLabel(short)) of this doesn't fit before it's due.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.alert)
                    }
                }

                if !steps.isEmpty {
                    Section("Steps") {
                        ForEach(steps) { s in
                            Button { model.complete(s.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: s.isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(s.isDone ? Theme.focus : Color.secondary)
                                    Text(s.title.replacingOccurrences(of: item.title + ": ", with: ""))
                                        .strikethrough(s.isDone)
                                        .foregroundStyle(s.isDone ? .secondary : .primary)
                                    Spacer()
                                    Text(s.due.dayAndDate).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(s.isDone)
                            .accessibilityLabel(s.isDone ? "\(s.title), done" : "Mark \(s.title) done")
                        }
                    }
                }

                if !planned.isEmpty {
                    Section("Planned Sessions") {
                        ForEach(planned.prefix(8)) { b in
                            LabeledContent("\(b.start.dayAndDate), \(b.start.hm)", value: durationLabel(b.minutes))
                        }
                    }
                }

                if let n = item.notes, !n.isEmpty {
                    Section("Notes") { Text(n).font(.subheadline) }
                }
                if item.isOpen, item.firstStep != nil || model.trackWarning(for: item) != nil {
                    Section {
                        if let f = item.firstStep { LabeledContent("First step", value: f) }
                        if let w = model.trackWarning(for: item) { Label(w, systemImage: "clock.arrow.circlepath").font(.footnote) }
                    }
                }

                Section {
                    if item.isDone {
                        Button { model.reopen(item.id) } label: {
                            Label("Mark as Not Done", systemImage: "arrow.uturn.backward")
                        }
                    } else if item.isOpen {
                        Button { model.startTask(item); dismiss() } label: {
                            Label("Start", systemImage: "play.fill")
                        }
                        Button { model.complete(item.id); dismiss() } label: {
                            Label("Done", systemImage: "checkmark.circle")
                        }
                        Button { clearing = item } label: {
                            Label("Clear (not doing it)", systemImage: "xmark.circle")
                        }
                    }
                    Button(role: .destructive) { model.delete(item.id); dismiss() } label: {
                        Label("Delete (made by mistake)", systemImage: "trash")
                    }
                } footer: {
                    Text("To change it, tell the box: “the essay is due friday”, “only 30 min of this a day”.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $clearing) { ClearSheet(item: $0) }
            .alert("Estimated Work", isPresented: $editingEstimate) {
                TextField("Total minutes", text: $estimateDraft).keyboardType(.numberPad)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    guard let minutes = Int(estimateDraft), (1...100_000).contains(minutes) else { return }
                    var changed = item
                    changed.estimateMinutes = minutes
                    model.update(changed)
                }
            } message: {
                Text("Enter the total estimate in minutes, including any work already done.")
            }
        } else {
            ContentUnavailableView("Task Removed", systemImage: "tray")
        }
    }
}
