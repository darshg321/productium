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

/// Today's assumed stretches ("Did these happen?") in one quiet card. Collapsed by default; gaps have their own strip.
struct CatchUpCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var open = false

    var body: some View {
        let assumed = model.state.confirmationQueue(model.todaySlices(now), now: now, calendar: model.cal)
        if !assumed.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation { open.toggle() } } label: {
                    Card(padding: 14) {
                        HStack {
                            Label("Did These Happen?", systemImage: "clock.arrow.circlepath").font(.headline)
                            Spacer()
                            Text("\(assumed.count)").monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: open ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Assumed stretches today. Leaving them as they are is fine.")
                if open { AssumedCard(now: now) }
            }
        }
    }
}
