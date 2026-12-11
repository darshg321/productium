import SwiftUI
import ProductiumCore

struct Drill: Identifiable { let id: String }

/// Tap a slice: its leaves, then the entries themselves (each opens the entry sheet).
struct DrillSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    let range: DateInterval
    @State private var editing: DayEntry?

    var body: some View {
        let tree = model.state.categories
        let slices = model.state.past(in: range, now: Date(), calendar: model.cal)
            .filter { s in
                if let g = CategoryGroup(rawValue: id) { return tree.group(s.category) == g }
                return s.category == id || tree.isUnder(s.category, id)
            }
        let byLeaf = Dictionary(grouping: slices, by: \.category).mapValues { $0.reduce(0) { $0 + $1.minutes } }
        NavigationStack {
            List {
                Section("By category") {
                    ForEach(byLeaf.sorted { $0.value > $1.value }, id: \.key) { k, m in
                        LabeledContent {
                            Text(minutesLabel(m, .long)).monospacedDigit()
                        } label: {
                            Label(tree.pathText(k), systemImage: Theme.symbol(category: k, tree: tree))
                        }
                    }
                }
                Section("Entries") {
                    ForEach(Array(slices.enumerated()), id: \.offset) { _, s in
                        Button {
                            editing = s.entry
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(s.entry?.title ?? "Untracked")
                                    Text("\(s.start.hm)–\(s.end.hm)" + (s.assumed ? " · assumed" : "")).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(minutesLabel(s.minutes, .long)).font(.caption.monospacedDigit())
                            }
                        }
                        .disabled(s.entry == nil || s.category == CategoryTree.transition)
                    }
                }
            }
            .navigationTitle(id == CategoryTree.untracked ? "Untracked" : (CategoryGroup(rawValue: id)?.title ?? tree.pathText(id)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing) { EntrySheet(day: $0) }
        }
    }
}
