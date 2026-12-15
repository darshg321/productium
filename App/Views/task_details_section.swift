import SwiftUI
import ProductiumCore

/// v2.1 §4.3: a task's details on the phone (the same questions as the Board's Details panel).
struct TaskDetailsSection: View {
    @Environment(AppModel.self) private var model
    let item: WorkItem
    @State private var d: TaskDetails

    init(item: WorkItem) {
        self.item = item
        _d = State(initialValue: item.details ?? TaskDetails(kind: TaskDetails.Kind(item.kind)))
    }

    var body: some View {
        Section {
            Picker("Kind", selection: $d.kind) {
                ForEach(TaskDetails.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if let unit = d.kind.unit {
                Stepper(value: Binding(get: { d.units ?? 1 }, set: { d.units = $0 }), in: 1...500) {
                    LabeledContent(unit.capitalized + "s", value: d.units.map(String.init) ?? "–")
                }
            }
            switch d.kind {
            case .written:
                Stepper(value: Binding(get: { d.sources ?? 0 }, set: { d.sources = $0 }), in: 0...30) {
                    LabeledContent("Sources Needed", value: "\(d.sources ?? 0)")
                }
                Toggle("Final Copy", isOn: Binding(get: { d.final ?? false }, set: { d.final = $0 }))
            case .problems:
                TextField("Which Unit", text: Binding(get: { d.covers ?? "" }, set: { d.covers = $0.isEmpty ? nil : $0 }))
                Picker("How Hard", selection: Binding(get: { d.difficulty ?? 2 }, set: { d.difficulty = $0 })) {
                    ForEach(1...3, id: \.self) { Text("\($0)").tag($0) }
                }.pickerStyle(.segmented)
            case .test:
                TextField("Units Covered", text: Binding(get: { d.covers ?? "" }, set: { d.covers = $0.isEmpty ? nil : $0 }))
                Picker("How Ready", selection: Binding(get: { d.readiness ?? 3 }, set: { d.readiness = $0 })) {
                    ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                }.pickerStyle(.segmented)
            case .project, .other:
                TextField(d.kind == .project ? "Done When…" : "What Is It?", text: Binding(get: { d.note ?? "" }, set: { d.note = $0.isEmpty ? nil : $0 }))
            case .reading:
                EmptyView()
            }
            Button(item.details == nil ? "Save Details" : "Update Details") { model.setDetails(d, for: item.id) }
                .disabled(d == item.details)
        } header: {
            Text("Details")
        } footer: {
            Text(item.needsDetails == true ? "A few answers make the estimate learn from your own pace." : "Saving redoes the estimate.")
        }
    }
}
