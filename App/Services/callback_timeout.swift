import Foundation

/// Awaits a callback-based system API (CoreMotion, EventKit, …), giving `fallback` after `seconds` when the callback
/// never comes. Refresh awaits these one after another, so one lost callback used to hold every later refresh (and
/// with it backups, the Claude passes and the laptop sync). `onTimeout` runs once, only when the timeout won.
func awaitCallback<T>(timeout seconds: TimeInterval, fallback: T, onTimeout: (@Sendable () -> Void)? = nil,
                      _ start: (@escaping (T) -> Void) -> Void) async -> T {
    await withCheckedContinuation { c in
        let once = ResumeOnce(c)
        start { once.resume($0) }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if once.resume(fallback) { onTimeout?() }
        }
    }
}

/// Resumes a continuation once, from whichever of a callback and a timeout comes first.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ c: CheckedContinuation<T, Never>) { continuation = c }

    /// True when this call resumed it.
    @discardableResult func resume(_ value: T) -> Bool {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
        return c != nil
    }
}
