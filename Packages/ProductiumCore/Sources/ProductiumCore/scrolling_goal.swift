import Foundation

extension Goal {
    /// A limit you set on scrolling (unproductive time): only that turns the weekly scrolling taper on.
    public func limitsScrolling(tree: CategoryTree) -> Bool {
        guard active, origin == .you, direction == .atMost else { return false }
        switch measure {
        case .category(let c): return tree.isUnder(c, CategoryTree.unproductive)
        case .group(let g): return g == .unproductive
        default: return false
        }
    }
}
