import SwiftUI
import Charts
import UniformTypeIdentifiers
import ProductiumCore

/// Clear asks one optional why.
struct ClearSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: WorkItem

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(["No time", "Not needed", "Didn't want to"], id: \.self) { why in
                        Button(why) { model.clear(item.id, why: why); dismiss() }
                    }
                    Button("Just clear it") { model.clear(item.id, why: nil); dismiss() }
                } footer: {
                    Text("Cleared tasks are counted, so Productium learns which kinds need a smaller first step. Delete instead if it was made by mistake.")
                }
            }
            .navigationTitle("Clear \(item.title)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
