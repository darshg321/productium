import Foundation

extension BoxApplier.Ctx {
    // MARK: Categories (C3): yours once you've said so

    mutating func categoryOp(_ op: BoxOp, _ s: inout BoxState) {
        let f = op.fields
        if r.categoriesBefore == nil { r.categoriesBefore = s.categories }
        switch op.verb {
        case .add:
            let path = [f.category, f.title].compactMap { $0 }.joined(separator: " › ")
            let id = category(path, fallback: CategoryTree.unlabelled, &s)
            if let i = s.categories.nodes.firstIndex(where: { $0.id == id }) { s.categories.nodes[i].yours = true }
        case .move:
            guard let raw = op.ref ?? f.title, let destination = f.category.flatMap(s.categories.resolve) else {
                return problem("A category move needs a category or activity name and an existing destination")
            }
            let node = s.categories.resolve(raw)
            var trial = s.categories
            let title = node?.name ?? raw
            let id: CategoryID
            if let node, !TaxonomyPass.seedIds.contains(node.id) {
                let descendants = trial.nodes.filter { trial.isUnder($0.id, node.id) }
                let height = descendants.map { trial.depth($0.id) - trial.depth(node.id) }.max() ?? 0
                guard !trial.isUnder(destination.id, node.id), trial.depth(destination.id) + 1 + height <= CategoryTree.maxDepth,
                      trial.find(node.name, under: destination.id).map({ $0.id == node.id }) != false,
                      let i = trial.nodes.firstIndex(where: { $0.id == node.id }) else {
                    return problem("Can't move \(node.name) there")
                }
                trial.nodes[i].parentId = destination.id
                let ids = Set(descendants.map(\.id))
                for j in trial.nodes.indices where ids.contains(trial.nodes[j].id) {
                    trial.nodes[j].group = destination.group
                }
                trial.nodes[i].yours = true
                id = node.id
            } else if let made = trial.add(title, under: destination.id, yours: true),
                      node == nil {
                id = made.id
            } else { return problem("Can't move \(title) there") }
            s.categories = trial
            let old = s.entries
            for i in s.entries.indices where s.entries[i].source == .you && s.entries[i].title.plainKey == title.plainKey {
                s.entries[i].category = id
                s.entries[i].filedByYou = true
            }
            if let button = s.quickStarts.button(for: title) {
                if r.quickStartsBefore == nil { r.quickStartsBefore = s.quickStarts }
                s.quickStarts.recategorise(button.id, to: id)
            }
            snapAll(old, s.entries)
            r.lines.append("Moved \(title) to \(s.categories.pathText(id))")
        case .change:
            guard let id = op.ref.flatMap({ s.categories.resolve($0)?.id }),
                  let i = s.categories.nodes.firstIndex(where: { $0.id == id }) else { return problem("Couldn't find category \(op.ref ?? "?")") }
            if let t = f.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty { s.categories.nodes[i].name = t }
            if let c = f.colour?.lowercased().trimmingCharacters(in: .whitespaces), !c.isEmpty { s.categories.nodes[i].colour = c }
            if let p = f.category {
                let parent = category(p, fallback: CategoryTree.free, &s)
                guard !s.categories.isUnder(parent, id), s.categories.depth(parent) + 1 <= CategoryTree.maxDepth else {
                    return problem("Can't put \(s.categories.nodes[i].name) there")
                }
                s.categories.nodes[i].parentId = parent
                s.categories.nodes[i].group = s.categories.node(parent)?.group ?? s.categories.nodes[i].group
            }
            s.categories.nodes[i].yours = true
            r.lines.append("Category: \(s.categories.pathText(id))")
        case .remove:
            guard let id = op.ref.flatMap({ s.categories.resolve($0)?.id }) else {
                return problem("Couldn't find category \(op.ref ?? "?")")
            }
            guard !TaxonomyPass.seedIds.contains(id) else { return problem("\(s.categories.pathText(id)) is one the app needs") }
            let into = category(f.category, fallback: s.categories.node(id)?.parentId ?? CategoryTree.free, &s)
            guard into != id, !s.categories.isUnder(into, id) else { return problem("Merge it into what?") }
            let old = s.entries
            for t in s.items where t.category == id { snapTask(t.id, s) }
            if r.quickStartsBefore == nil { r.quickStartsBefore = s.quickStarts }
            if r.goalsBefore == nil { r.goalsBefore = s.goals }
            let name = s.categories.pathText(id)
            s.categories.retire(id, into: into)
            CategoryRetire.remap([id: into], entries: &s.entries, items: &s.items, quickStarts: &s.quickStarts,
                                 goals: &s.goals, rules: &s.categoryRules)
            snapAll(old, s.entries)
            r.lines.append("Merged \(name) into \(s.categories.pathText(into))")
        default: problem("category \(op.verb.rawValue) isn't handled here")
        }
    }
}
