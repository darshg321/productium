import SwiftUI
import ProductiumCore

/// Fills an untracked stretch: open tasks first, then every category's activities, then a new one.
struct GapActivityPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let window: DateInterval
    @State private var search = ""
    @State private var title = ""
    @State private var category: CategoryID = CategoryTree.work

    private var tree: CategoryTree { model.state.categories }

    var body: some View {
        let query = CategoryRules.key(search)
        let matches = { (name: String) in query.isEmpty || CategoryRules.key(name).contains(query) }
        let tasks = model.state.items.filter { $0.isOpen && matches($0.title) }.sorted { $0.due < $1.due }
        let history = model.state.quickStarts.live.map { ($0.title, $0.category) }
            + model.state.entries.reversed().filter { $0.source != .plan }.map { ($0.title, $0.category) }
        NavigationStack {
            List {
                if !tasks.isEmpty {
                    Section("Tasks") {
                        ForEach(tasks) { task in
                            Button { model.logStretch(task, window); dismiss() } label: {
                                row(task.title, symbol: "checklist", color: Theme.color(category: task.category ?? CategoryTree.work, tree: tree))
                            }
                        }
                    }
                }
                ForEach(tree.children(nil)) { root in
                    let items = activities(under: root, history: history).filter { matches($0.name) }
                    if !items.isEmpty {
                        Section {
                            ForEach(items, id: \.self) { item in
                                Button { log(item.name, category: item.category) } label: {
                                    row(item.name, symbol: tree.node(item.category)?.symbol ?? root.symbol,
                                        color: Theme.color(category: item.category, tree: tree),
                                        detail: item.category == root.id || item.name == tree.node(item.category)?.name ? nil
                                            : tree.node(item.category)?.name)
                                }
                            }
                        } header: {
                            Label(root.name, systemImage: root.symbol)
                        }
                    }
                }
                Section("Other Activity") {
                    TextField("Activity name", text: $title)
                    Picker("Category", selection: $category) {
                        ForEach(tree.nodes) { node in Text(tree.pathText(node.id)).tag(node.id) }
                    }
                    Button("Log Activity") { log(title.trimmingCharacters(in: .whitespacesAndNewlines), category: category) }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search activities")
            .navigationTitle("\(window.start.hm) – \(window.end.hm)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private struct Activity: Hashable {
        let name: String
        let category: CategoryID
    }

    /// The category names under `root` and what you've logged in them, most recent first, each once.
    private func activities(under root: CategoryNode, history: [(String, CategoryID)]) -> [Activity] {
        var seen: Set<String> = []
        let logged = history.compactMap { name, id in tree.isUnder(id, root.id) ? Activity(name: name, category: id) : nil }
        let nodes = tree.nodes.filter { tree.isUnder($0.id, root.id) }.map { Activity(name: $0.name, category: $0.id) }
        return (logged + nodes).filter { seen.insert(CategoryRules.key($0.name)).inserted }
    }

    private func row(_ name: String, symbol: String, color: Color, detail: String? = nil) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: color, size: 28)
            Text(name).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: 8)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
        }
    }

    private func log(_ title: String, category: CategoryID) {
        model.logStretch(title, window, category: category)
        dismiss()
    }
}
