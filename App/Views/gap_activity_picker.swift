import SwiftUI
import ProductiumCore

struct GapActivityPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let window: DateInterval
    @State private var root = CategoryTree.work
    @State private var title = ""
    @State private var category: CategoryID = CategoryTree.work

    private var tree: CategoryTree { model.state.categories }

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    wheel.frame(width: 152, height: 152).padding(.top, 16)
                    activities.frame(minWidth: 195)
                }
                VStack(spacing: 0) {
                    wheel.frame(width: 152, height: 152).padding(.vertical, 8)
                    activities
                }
            }
            .padding(.horizontal, 8)
            .navigationTitle("\(window.start.hm) – \(window.end.hm)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var wheel: some View {
        let roots = tree.children(nil)
        let angle = 360 / Double(max(1, roots.count))
        return GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            ZStack {
                ForEach(Array(roots.enumerated()), id: \.element.id) { i, node in
                    let midpoint = Double(i) * angle - 90
                    let wedge = CategoryWedge(start: midpoint - angle / 2 + 1, end: midpoint + angle / 2 - 1)
                    let tint = Theme.color(category: node.id, tree: tree)
                    Button {
                        root = node.id
                        category = node.id
                        Haptics.tap()
                    } label: {
                        wedge.fill(tint.opacity(node.id == root ? 0.85 : 0.24))
                            .overlay {
                                Image(systemName: node.symbol)
                                    .font(.caption.weight(.semibold))
                                    .position(x: proxy.size.width / 2 + 0.73 * radius * CGFloat(cos(midpoint * .pi / 180)),
                                              y: proxy.size.height / 2 + 0.73 * radius * CGFloat(sin(midpoint * .pi / 180)))
                                    .allowsHitTesting(false)
                            }
                            .contentShape(wedge)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(node.name)
                    .accessibilityAddTraits(root == node.id ? .isSelected : [])
                }
                Text(tree.node(root)?.name ?? "Category")
                    .font(.caption2.weight(.semibold)).multilineTextAlignment(.center)
                    .frame(width: radius * 0.88, height: radius * 0.88)
                    .background(.background, in: Circle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var activities: some View {
        let nodes = tree.nodes.filter { tree.isUnder($0.id, root) }
        let tasks = model.state.items.filter {
            $0.isOpen && tree.isUnder($0.category ?? CategoryTree.work, root)
        }.sorted { $0.due < $1.due }
        let recent = model.state.entries.reversed().filter { $0.source != .plan }.map { ($0.title, $0.category) }
        let starts = model.state.quickStarts.live.map { ($0.title, $0.category) }
        let history = starts + recent
        return List {
            if !tasks.isEmpty {
                Section("Tasks") {
                    ForEach(tasks) { task in
                        Button(task.title) { model.logStretch(task, window); dismiss() }
                    }
                }
            }
            ForEach(nodes) { node in
                let names = activityNames(for: node, history: history)
                Section(node.name) {
                    ForEach(names, id: \.self) { name in
                        Button(name) { log(name, category: node.id) }
                    }
                }
            }
            Section("Other Activity") {
                TextField("Activity name", text: $title)
                Picker("Category", selection: $category) {
                    ForEach(nodes) { node in Text(node.name).tag(node.id) }
                }
                Button("Log Activity") { log(title.trimmingCharacters(in: .whitespacesAndNewlines), category: category) }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func activityNames(for node: CategoryNode, history: [(String, CategoryID)]) -> [String] {
        var seen: Set<String> = []
        let names = [node.name] + history.compactMap { name, id in id == node.id ? name : nil }
        return names.filter { seen.insert(CategoryRules.key($0)).inserted }
    }

    private func log(_ title: String, category: CategoryID) {
        model.logStretch(title, window, category: category)
        dismiss()
    }
}

private struct CategoryWedge: Shape {
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
        path.closeSubpath()
        return path
    }
}
