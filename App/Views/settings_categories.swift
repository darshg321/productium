import SwiftUI
import Charts
import MapKit
import ProductiumCore

// MARK: - Settings → Categories (the same edits the box can do)

struct CategoriesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let tree = model.state.categories
        List {
            Section {
                ForEach(tree.ordered(), id: \.id) { n in
                    NavigationLink { CategoryDetail(id: n.id) } label: {
                        HStack {
                            Text(String(repeating: "    ", count: tree.depth(n.id) - 1))
                            Image(systemName: n.symbol).foregroundStyle(Theme.color(category: n.id, tree: tree))
                            Text(n.name)
                            if n.yours { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            } footer: {
                Text("Productium files everything into this tree and tidies it now and then. Ones you named or moved (📌) are never changed by it.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Categories")
    }

}

struct CategoryDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: CategoryID
    @State private var name = ""
    @State private var into: CategoryID = CategoryTree.other

    static let colours = ["blue", "indigo", "purple", "pink", "red", "orange", "yellow", "green", "teal", "gray"]

    var body: some View {
        let tree = model.state.categories
        List {
            Section("Name") {
                TextField("Name", text: $name).onSubmit { model.renameCategory(id, name) }
                Button("Rename") { model.renameCategory(id, name) }.disabled(name == tree.node(id)?.name || name.isEmpty)
            }
            Section("Colour") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                    ForEach(Self.colours, id: \.self) { c in
                        Button { model.recolourCategory(id, c) } label: {
                            Circle().fill(Theme.named(c) ?? .gray).frame(width: 30, height: 30)
                                .overlay(Circle().strokeBorder(.primary, lineWidth: tree.node(id)?.colour == c ? 2 : 0))
                        }
                        .buttonStyle(.plain).accessibilityLabel(c)
                    }
                }
            }
            Section {
                CategoryPicker(selection: $into)
                Button("Merge Into \(tree.pathText(into))", role: .destructive) { model.mergeCategory(id, into: into); dismiss() }
                    .disabled(into == id || tree.isUnder(into, id))
            } header: { Text("Merge") } footer: { Text("Its time moves too; nothing is lost.") }
            if tree.node(id)?.yours != true {
                Section { Button("Never Change This") { model.pinCategory(id) } }
            }
        }
        .navigationTitle(tree.node(id)?.name ?? "Category")
        .onAppear { name = tree.node(id)?.name ?? ""; into = tree.node(id)?.parentId ?? CategoryTree.other }
    }
}

struct TaxonomyRunsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.state.taxonomy.runs.isEmpty { Text("No tidy-ups yet.").foregroundStyle(.secondary) }
            ForEach(model.state.taxonomy.runs.reversed()) { r in
                Section(r.at.formatted(date: .abbreviated, time: .shortened)) {
                    ForEach(r.lines, id: \.self) { Text($0).font(.subheadline) }
                    if r.reverted { Text("Reverted").foregroundStyle(.secondary) }
                    else if model.state.taxonomy.revertible == r.id { Button("Revert") { model.revertTaxonomy(r.id) } }
                }
            }
        }
        .navigationTitle("Category Tidy-Ups")
    }
}
