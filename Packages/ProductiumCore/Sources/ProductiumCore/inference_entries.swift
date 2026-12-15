import Foundation

/// A sure inference logs itself: its adds become `sensor` entries; skips and changes go through the box.
public enum InferenceEntries {
    public static func split(_ ops: [BoxOp], of i: Inference, tree: inout CategoryTree, existing: [Entry], now: Date,
                             timeZone: TimeZone) -> (entries: [Entry], rest: [BoxOp]) {
        var entries: [Entry] = [], rest: [BoxOp] = []
        for (k, op) in ops.enumerated() {
            guard op.noun == .entry, op.verb == .add, let title = op.fields.title,
                  let s = op.fields.start.flatMap({ AIMapper.parseDate($0, timeZone: timeZone) }),
                  let e = op.fields.end.flatMap({ AIMapper.parseDate($0, timeZone: timeZone) }) else {
                rest.append(op)
                continue
            }
            let cat = TimeQueryEngine.categoryId(op.fields.category ?? "", tree)
                ?? addPath(op.fields.category ?? CategoryTree.unlabelled, &tree)
            guard e.timeIntervalSince(s) >= TimeLog.mistapSeconds else { continue }
            let id = Entry.sensorId("inference|\(i.id)|\(k)")
            guard !existing.contains(where: { $0.id == id }) else { continue }
            // A commute's note is its direction; anything else carries the evidence.
            let trip = title == Commute.title ? op.fields.note : nil
            guard trip == nil || !existing.contains(where: { $0.title == Commute.title && $0.repeats == nil && $0.source != .plan
                && $0.start < e && ($0.end ?? $0.start) > s }) else { continue }
            var entry = Entry(id: id, title: title, start: s, end: e, category: cat, note: trip ?? i.evidence.joined(separator: "; "),
                              source: .sensor, createdAt: now)
            entry.confidence = i.confidence
            entries.append(entry)
        }
        return (entries, rest)
    }

    /// "Health › Walk": each missing level is added under the last.
    static func addPath(_ path: String, _ tree: inout CategoryTree) -> CategoryID {
        var parent: CategoryID?
        for n in path.components(separatedBy: "›").map({ $0.trimmingCharacters(in: .whitespaces) }) where !n.isEmpty {
            parent = tree.find(n, under: parent)?.id ?? tree.add(n, under: parent)?.id ?? parent
        }
        return parent ?? CategoryTree.unlabelled
    }
}
