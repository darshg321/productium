import SwiftUI
import ProductiumCore

/// v1.8 §3: activities that may be one (merge with a preview, undo any time), and how often automatic logs are kept.
struct ActivitySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let grid = model.state.quickStarts
        let suggestions = ActivityIdentity.suggestions(grid, entries: model.state.entries)
        let audit = AutoLogAudit.make(model.state.entries, since: Date().addingTimeInterval(-30 * 86400))
        List {
            Section {
                if suggestions.isEmpty { Text("No similar names right now.").foregroundStyle(.secondary) }
                ForEach(suggestions) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("“\(s.from.title)” → “\(s.into.title)”").font(.headline)
                        Text(s.entries == 0 ? "No logs use “\(s.from.title)” yet."
                             : "\(s.entries) log\(s.entries == 1 ? "" : "s") worded “\(s.from.title)” will count as \(s.into.title). They keep their words.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            Button("Merge") { model.mergeActivities(s) }
                            Button("Keep Separate") { model.keepApart(s) }.foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless).font(.subheadline)
                    }
                }
            } header: { Text("Similar Activities") } footer: {
                Text("Only suggestions: names that look alike are never merged on their own. Wordings of one activity (“Get ready”, “Getting ready”) are already one.")
            }
            let merges = grid.merges ?? []
            if !merges.isEmpty {
                Section("Merged") {
                    ForEach(merges.reversed(), id: \.self) { m in
                        let from = grid.buttons.first { $0.id == m.from }?.title ?? "?"
                        let into = grid.buttons.first { $0.id == m.into }?.title ?? "?"
                        HStack {
                            Text("\(from) → \(into)")
                            Spacer()
                            Button("Undo") { model.undoMerge(m) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section {
                if let p = audit.precision {
                    LabeledContent("Kept", value: "\(Int((p * 100).rounded()))% of \(audit.total)")
                    if p < AutoLogAudit.target {
                        Text("Below \(Int(AutoLogAudit.target * 100))%, so Productium won't log more on its own until it's more often right.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Not enough automatic logs in the last 30 days to judge (\(audit.total)).").foregroundStyle(.secondary)
                }
            } header: { Text("Automatic Logs") } footer: {
                Text("Walks, commutes and phone use the phone logged in the last 30 days, and how many you kept rather than deleted.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Activities")
    }
}
