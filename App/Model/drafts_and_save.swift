import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    // The Inbox draft survives tab changes, backgrounding and relaunch: text in state, images as files.
    static var draftsURL: URL { LocalStore.containerURL.appendingPathComponent("drafts", isDirectory: true) }

    var draftText: String {
        get { state.draft.text }
        set { state.draft.text = newValue; save() }
    }

    struct DraftImage: Identifiable {
        let file: String
        let image: UIImage
        let ai: AIImage
        var id: String { file }
    }

    var draftImages: [DraftImage] {
        state.draft.imageFiles.compactMap { file in
            if let c = draftImageCache[file] { return DraftImage(file: file, image: c.0, ai: c.1) }
            guard let data = try? Data(contentsOf: Self.draftsURL.appendingPathComponent(file)), let img = UIImage(data: data) else { return nil }
            let ai = AIImage(mediaType: "image/jpeg", base64: data.base64EncodedString())
            draftImageCache[file] = (img, ai)
            return DraftImage(file: file, image: img, ai: ai)
        }
    }

    func addDraftImages(_ jpegs: [Data]) {
        try? FileManager.default.createDirectory(at: Self.draftsURL, withIntermediateDirectories: true)
        for data in jpegs {
            let file = UUID().uuidString + ".jpg"
            guard (try? data.write(to: Self.draftsURL.appendingPathComponent(file), options: .atomic)) != nil else { continue }
            state.draft.imageFiles.append(file)
        }
        saveNow()
    }

    func removeDraftImage(_ file: String) {
        state.draft.imageFiles.removeAll { $0 == file }
        draftImageCache[file] = nil
        try? FileManager.default.removeItem(at: Self.draftsURL.appendingPathComponent(file))
        commit(.save)
    }

    /// Only after a successful send.
    func clearDraft() {
        for f in state.draft.imageFiles { try? FileManager.default.removeItem(at: Self.draftsURL.appendingPathComponent(f)) }
        draftImageCache = [:]
        state.draft = Draft()
        commit(.save)
    }

    /// Writes now (backgrounding, an export): a pending debounced save of an older snapshot is cancelled first.
    @discardableResult
    func saveNow(replacingTelemetry: Bool = false) -> String? {
        saveTask?.cancel()
        saveTask = nil
        return Persistence.save(state, replacingTelemetry: replacingTelemetry)
    }

    /// Off before onboarding and while the stored state can't be used (locked, or from a newer build): refresh, replan
    /// and plan effects then never clear notifications or cancel alarms from an empty state.
    var canAct: Bool { state.onboarded && !Persistence.blocked }

    enum Commit { case save, replan }

    /// A `commit` log line, as `log(_:_:level:_:)` takes it.
    struct LogLine {
        let area: TelemetryEvent.Area, name: String, level: TelemetryEvent.Level, detail: [String: String]
        init(_ area: TelemetryEvent.Area, _ name: String, level: TelemetryEvent.Level = .info, _ detail: [String: String] = [:]) {
            self.area = area; self.name = name; self.level = level; self.detail = detail
        }
    }

    /// After a change: its log line and toast, then a save, or a replan (which saves).
    func commit(_ effect: Commit, log line: LogLine? = nil, toast text: String? = nil) {
        if let line { log(line.area, line.name, level: line.level, line.detail) }
        if let text { toast = text }
        switch effect {
        case .save: save()
        case .replan: replan()
        }
    }

    /// Drops a pending debounced save (a restore or approval writes its own).
    func cancelPendingSave() {
        saveTask?.cancel()
    }

    func save() {
        if !state.leaderboard.groups.isEmpty, groupActivityEntries != state.entries {
            groupActivityEntries = state.entries
            queueGroupActivity()
        }
        saveTask?.cancel()
        let snapshot = state, now = Date()
        saveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            if let e = Persistence.save(snapshot, now: now, cancellable: true) {
                if Persistence.blocked { return }
                await MainActor.run { AppModel.shared.log(.storage, "save_failed", level: .error, ["error": e]) }
            } else if !Task.isCancelled {
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled, let self else { return }
                    let cutoff = Telemetry.memoryCutoff(now)
                    if self.state.telemetry.events.contains(where: { $0.at < cutoff }) {
                        self.state.telemetry.events.removeAll { $0.at < cutoff }
                    }
                }
            }
        }
    }

    func deleteEverything() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        clearCallLog()
        aboutMe = .empty
        // Defaults hold the scroll log, the alarm ledger and setup progress; left behind, the next launch rebuilds from them.
        if let domain = Bundle.main.bundleIdentifier { LocalStore.defaults.removePersistentDomain(forName: domain) }
        try? FileManager.default.removeItem(at: Self.draftsURL)
        draftImageCache = [:]
        setupDone = 0
        state = AppState()
        saveNow(replacingTelemetry: true)
    }
}
