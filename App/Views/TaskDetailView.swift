import SwiftUI
import ProductiumCore

struct TaskDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemId: UUID
    @State private var clearing: WorkItem?
    @State private var editing = false
    @State private var extending = false
    @State private var newDue = Date()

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
                    LabeledContent("Due", value: item.deadline?.precision == .day ? item.due.dayAndDate : "\(item.due.dayAndDate), \(item.due.hm)")
                    if let deadline = item.deadline, let quote = deadline.quote {
                        LabeledContent("Deadline Source", value: quote)
                    }
                    if let from = item.extendedFrom {
                        LabeledContent("Extended From", value: from.dayAndDate)
                    }
                    extensionRows(item)
                    LabeledContent("Estimated Work", value: minutesLabel(total, .long))
                    if let start = item.notBefore {
                        LabeledContent("Not Before", value: "\(start.dayAndDate), \(start.hm)")
                    }
                    if let bounds = item.estimateBounds {
                        LabeledContent("Estimate Range", value: "\(minutesLabel(bounds.lower, .long))–\(minutesLabel(bounds.upper, .long))")
                    }
                    let todayMinutes = model.state.studyMinutesLeftToday(for: ids, now: Date(), calendar: model.cal)
                    if todayMinutes > 0 {
                        LabeledContent("Scheduled Today", value: minutesLabel(todayMinutes, .long))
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
                    let logged = TaskProgress.logged(item.id, entries: model.state.entries, now: Date())
                    let left = TaskProgress.remaining(item, entries: model.state.entries, now: Date())
                    if logged > 0 {
                        LabeledContent("Logged So Far", value: minutesLabel(logged, .long))
                        if item.isOpen { LabeledContent("About Left", value: minutesLabel(left, .long)) }
                    }
                    if let original = item.originalEstimate, original != item.estimateMinutes {
                        LabeledContent("First Estimate", value: minutesLabel(original, .long))
                    }
                    if !item.topics.isEmpty {
                        LabeledContent("Covers", value: item.topics.joined(separator: ", "))
                    }
                } footer: {
                    if let short = model.state.plan.shortfalls[item.id], short > 0 {
                        Label("About \(minutesLabel(short, .long)) of this doesn't fit before it's due.", systemImage: "exclamationmark.triangle.fill")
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
                            LabeledContent("\(b.start.dayAndDate), \(b.start.hm)", value: minutesLabel(b.minutes, .long))
                        }
                    }
                }

                if let r = item.refinement, r.hasProposal, item.isOpen {
                    Section {
                        if let note = r.note { Text(note).font(.subheadline) }
                        ForEach(r.changes ?? [], id: \.stepId) { c in
                            let step = model.state.items.first { $0.id == c.stepId }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(step?.title ?? "Step"): \(step.map { minutesLabel($0.estimateMinutes, .long) } ?? "?") → \(c.low)–\(c.high) min, likely \(c.minutes)")
                                    .font(.subheadline)
                                Text(c.why).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(r.newSteps ?? [], id: \.title) { n in
                            Label("Add “\(n.title)” · \(minutesLabel(n.minutes, .long))", systemImage: "plus").font(.subheadline)
                        }
                        HStack(spacing: 16) {
                            Button("Apply") { model.applyRefinement(item.id) }
                            Button("Dismiss") { model.dismissRefinement(item.id) }.foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    } header: {
                        Text("Suggested Changes")
                    } footer: {
                        Text("A second look in the background. Steps you edited since stay as they are, and the deadline never changes.")
                    }
                }

                if let sources = item.sourceLinks, !sources.isEmpty {
                    Section("Sources") {
                        ForEach(sources, id: \.key) { source in
                            DisclosureGroup("Whiteboard Selection") {
                                if !source.text.isEmpty { Text(source.text).textSelection(.enabled) }
                                ForEach(source.fileIds, id: \.self) { file in WhiteboardSourceImage(board: source.board, file: file) }
                            }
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
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } }
            }
            .sheet(item: $clearing) { ClearSheet(item: $0) }
            .sheet(isPresented: $editing) { TaskEditor(item: item) }
        } else {
            ContentUnavailableView("Task Removed", systemImage: "tray")
        }
    }

    /// A sourced deadline isn't moved by the app; once the teacher says yes, the new date goes here.
    @ViewBuilder private func extensionRows(_ item: WorkItem) -> some View {
        if item.isOpen, item.parentId == nil, item.hasSourcedDeadline {
            if extending {
                DatePicker("New Due Date", selection: $newDue, in: item.due.addingTimeInterval(60)...)
                HStack(spacing: 16) {
                    Button("Save") {
                        model.grantExtension(item.id, to: newDue)
                        extending = false
                    }
                    Button("Cancel") { extending = false }.foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            } else {
                Button("Got the Extension") {
                    newDue = model.cal.date(byAdding: .day, value: 1, to: item.due) ?? item.due
                    extending = true
                }
            }
        }
    }
}
