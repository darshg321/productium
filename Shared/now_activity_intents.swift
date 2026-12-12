import Foundation
import ActivityKit
import AppIntents

/// A button on the Now activity. Runs in the app's process, so it logs, replans and updates the activity in place.
struct NowActionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Now Activity Button"
    static var isDiscoverable = false

    @Parameter(title: "Action") var action: String

    init() {}
    init(action: String) { self.action = action }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        AppModel.shared.nowAction(action)
        AppModel.shared.saveNow()
        #endif
        return .result()
    }
}

// The intents below run in the app's process (LiveActivityIntent), so the extension's copies never do any work.

struct StopActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Activity"
    static var description = IntentDescription("Stops whatever is being tracked. Use it from Back Tap, a sticker, or a Focus turning off.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if WIDGET_EXTENSION
        return .result(dialog: "Stopped.")
        #else
        AppModel.shared.log(.intent, "StopActivityIntent")
        let title = AppModel.shared.running?.title
        AppModel.shared.stopRunning(source: "intent")
        AppModel.shared.saveNow()
        return .result(dialog: title.map { "Stopped \($0)." } ?? "Nothing was running.")
        #endif
    }
}

struct StartFocusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start focus"
    static var description = IntentDescription("Start the block that's on now, or the next one. Try it from an NFC tag on your desk, or when a Focus turns on.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        AppModel.shared.log(.intent, "StartFocusIntent")
        AppModel.shared.startNowOrNext()
        #endif
        return .result()
    }
}
