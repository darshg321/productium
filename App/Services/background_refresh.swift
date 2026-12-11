import Foundation
import BackgroundTasks
import SwiftUI
import AppIntents
import ProductiumCore
#if canImport(AlarmKit) && ENABLE_ALARMKIT
import AlarmKit
#endif

enum BackgroundRefresh {
    static let id = "app.productium.refresh"

    /// Tells iOS the task ended exactly once, whichever comes first: the work or the expiry.
    private final class Completion: @unchecked Sendable {
        private let task: BGTask
        private let lock = NSLock()
        private var finished = false
        init(_ task: BGTask) { self.task = task }
        func finish(success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: success)
        }
    }

    static func register(_ handler: @escaping () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            schedule()
            let done = Completion(task)
            let work = Task {
                await MainActor.run { AppModel.shared.log(.lifecycle, "background_refresh") }
                await handler()
                done.finish(success: true)
            }
            // The refresh inside doesn't stop when this is cancelled, so iOS is told at once.
            task.expirationHandler = {
                work.cancel()
                done.finish(success: false)
            }
        }
    }

    static func schedule(outboxAt: Date? = nil) {
        let r = BGAppRefreshTaskRequest(identifier: id)
        let next = Date().addingTimeInterval(45 * 60)
        r.earliestBeginDate = outboxAt.map { min(next, $0) } ?? next
        try? BGTaskScheduler.shared.submit(r)
    }
}
