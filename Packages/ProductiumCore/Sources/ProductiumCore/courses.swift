import Foundation

/// v2.0 §5.3: one row per course. A class under School and the subject of the same name under Studying are the
/// same course; two courses are never merged or rolled up, however alike their names.
public struct CourseRow: Hashable, Identifiable, Sendable {
    public var id: String { name.plainKey }
    public var name: String
    public var classMinutes = 0
    public var studyMinutes = 0
    public var total: Int { classMinutes + studyMinutes }
}

public enum Courses {
    /// The course a category belongs to, and whether time there is class time.
    public static func course(of id: CategoryID, tree: CategoryTree) -> (name: String, inClass: Bool)? {
        let path = tree.path(id)
        guard path.count >= 2, [CategoryTree.school, CategoryTree.studying].contains(path[0].id) || path.contains(where: { $0.id == CategoryTree.studying })
        else { return nil }
        if path[0].id == CategoryTree.school { return (path[1].name, true) }
        guard let i = path.firstIndex(where: { $0.id == CategoryTree.studying }), i + 1 < path.count else { return nil }
        return (path[i + 1].name, false)
    }

    /// A class directly under School or a subject directly under Studying.
    static func isCourseNode(_ id: CategoryID, tree: CategoryTree) -> Bool { tree.isCourse(id) }

    public static func rows(_ slices: [LogSlice], tree: CategoryTree) -> [CourseRow] {
        var rows: [String: CourseRow] = [:]
        for s in slices where s.entry != nil {
            guard let c = course(of: s.category, tree: tree) else { continue }
            var row = rows[c.name.plainKey] ?? CourseRow(name: c.name)
            if c.inClass { row.classMinutes += s.minutes } else { row.studyMinutes += s.minutes }
            rows[c.name.plainKey] = row
        }
        return rows.values.sorted { ($0.total, $1.name) > ($1.total, $0.name) }
    }
}
