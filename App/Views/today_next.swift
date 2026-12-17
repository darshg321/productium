import SwiftUI
import ProductiumCore

struct PlanChangesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.planChanges?.lines ?? [], id: \.self) { Text($0).font(.subheadline) }
                } footer: {
                    Text("Only sessions that moved 15 minutes or more today. Time you logged and sessions you pinned don't move.")
                }
            }
            .navigationTitle("Plan Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
