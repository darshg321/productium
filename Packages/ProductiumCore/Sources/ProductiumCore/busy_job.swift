import Foundation

/// Background Claude work that's running (`AppModel.busy`), so a second one doesn't start.
public enum BusyJob: String, CaseIterable, Sendable {
    case refine, dump, review, decompose
}
