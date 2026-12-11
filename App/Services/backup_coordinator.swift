import Foundation
import ProductiumCore

// Backups in one place: when (`backupIfDue`), where (`BackupService`'s folder, `ServerBackup`), what (`ExportService`),
// and reading one back.
extension AppModel {
    // MARK: Daily backup

    /// H1: twice a day, to the folder and the server. Run by every refresh (launch, foreground, background) and Back Up Now.
    func backupIfDue(force: Bool = false) async {
        // v1.6 G2: one write at a time; taps while it writes are the same backup.
        guard !backingUp, state.onboarded else { return }
        let now = Date()
        let localDue = force || BackupFiles.isDue(last: state.backup.lastWrite, now: now)
        let serverDue = ClaudeClient.shared.serverConfigured
            && (force || (BackupFiles.isDue(last: ServerBackup.lastAt, now: now)
                          && now.timeIntervalSince(ServerBackup.lastTry ?? .distantPast) > 3600))
        guard localDue || serverDue else { return }
        backingUp = true
        defer { backingUp = false }
        let data: Data
        do {
            data = try await backupData()
        } catch {
            recordBackupError(error)
            commit(.save)
            return
        }
        if localDue {
            do {
                let name = try BackupService.write(data, now: Date(), calendar: cal)
                lastBackupBytes = data.count
                state.backup.lastWrite = Date()
                state.backup.lastFile = name
                state.backup.lastError = nil
                log(.storage, "backup_written", ["file": name, "bytes": "\(data.count)"])
            } catch {
                recordBackupError(error)
            }
        }
        if serverDue { await uploadServerBackup(data) }
        commit(.save)
    }

    private func recordBackupError(_ error: Error) {
        state.backup.lastError = error.localizedDescription
        state.backup.lastErrorAt = Date()
        log(.storage, "backup_failed", level: .error, ["error": "\(error)"])
    }

    /// Settings → Backup and onboarding: the folder the daily file goes to.
    func chooseBackupFolder(_ url: URL) {
        do {
            state.backup.folderName = try BackupService.choose(url)
            state.backup.lastError = nil
            log(.storage, "backup_folder", ["name": state.backup.folderName ?? ""])
            Task { await backupIfDue(force: true) }
        } catch {
            state.backup.lastError = error.localizedDescription
            state.backup.lastErrorAt = Date()
        }
        commit(.save)
    }

    /// H2: a fresh install that can still reach the old backup folder.
    func backupToOffer() -> RestorePreview? {
        guard !state.onboarded, BackupService.hasFolder, let b = BackupService.newest() else { return nil }
        return RestorePreview(exportedAt: b.exportedAt, summary: BackupFiles.offer(b, now: Date(), calendar: cal), bundle: b)
    }

    // MARK: Server copy

    /// After each backup: the same file, sealed, to the server.
    func uploadServerBackup(_ data: Data) async {
        guard ClaudeClient.shared.serverConfigured else { return }
        ServerBackup.lastTry = Date()
        do {
            let bytes = try await ServerBackup.upload(data)
            ServerBackup.lastAt = Date()
            ServerBackup.lastError = nil
            log(.storage, "server_backup_written", ["bytes": "\(bytes)"])
        } catch {
            ServerBackup.lastError = error.localizedDescription
            log(.storage, "server_backup_failed", level: .warn, ["error": "\(error)"])
        }
    }

    func checkBackupProposal() async {
        guard state.onboarded, backupProposal == nil, !checkingBackupProposal, !restoringBackupProposal else { return }
        checkingBackupProposal = true
        defer { checkingBackupProposal = false }
        do {
            if let proposal = try await ServerBackup.proposal(), ServerBackup.matches(proposal) {
                backupProposal = proposal
            }
        } catch {
            let offline = (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains($0.code) } ?? false
            log(.storage, "backup_proposal_failed", level: offline ? .info : .warn, ["error": "\(error)"])
        }
    }

    func declineBackupProposal() {
        guard let proposal = backupProposal else { return }
        LocalStore.defaults.set(proposal.at, forKey: proposal.receiptKey)
        backupProposal = nil
    }

    func acceptBackupProposal() async {
        guard let proposal = backupProposal, !restoringBackupProposal else { return }
        restoringBackupProposal = true
        defer { restoringBackupProposal = false }
        backupProposal = nil
        guard ServerBackup.matches(proposal) else { return }
        do {
            let data = try await backupData()
            guard ServerBackup.matches(proposal) else { return }
            let url = BackupService.defaultFolder.appendingPathComponent("Before Server Restore.json")
            try data.write(to: url, options: .atomic)
            applyRestore(proposal.restore)
            LocalStore.defaults.set(proposal.at, forKey: proposal.receiptKey)
        } catch {
            toast = "Couldn’t save your current data. Nothing was restored."
        }
    }

    /// A fresh install whose Keychain still has the API key: the server's newest backup.
    func serverBackupToOffer() async -> RestorePreview? {
        guard !state.onboarded, let b = await ServerBackup.newest() else { return nil }
        return RestorePreview(exportedAt: b.exportedAt, summary: BackupFiles.offer(b, now: Date(), calendar: cal, kind: "server backup"),
                              bundle: b)
    }

    // MARK: Export and restore

    func exportFiles() throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("productium-export", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let days = dayTotals(last: 60, includeToday: true)
        let segs = (0..<30).flatMap { i -> [Segment] in
            guard let d = cal.date(byAdding: .day, value: -i, to: cal.startOfDay(for: Date())) else { return [] }
            return segments(on: d)
        }.sorted { $0.start < $1.start }
        let files: [(String, Data)] = [
            ("daily-summary.csv", Data(Exporter.dailyCSV(days).utf8)),
            ("timeline.csv", Data(Exporter.segmentsCSV(segs).utf8)),
            ("tasks.csv", Data(Exporter.itemsCSV(state.items, entries: state.entries, now: Date()).utf8)),
            ("entries.csv", Data(Exporter.entriesCSV(state.entries, tree: state.categories).utf8)),
            ("locations.csv", Data(Where.csv(state.trace, book: state.placeBook).utf8)),
            ("moods.csv", Data(Exporter.moodsCSV(state.moods).utf8)),
            ("metrics.csv", Data(MetricsExport.csv(metricSeries(days: 365), calendar: cal).utf8)),
            ("plan.ics", Data(Exporter.ics(state.plan).utf8)),
        ]
        return try files.map { name, data in
            let url = dir.appendingPathComponent(name)
            try data.write(to: url)
            return url
        }
    }

    /// The full export (the backup file), built mostly off the main actor.
    func backupData() async throws -> Data {
        try await ExportService.data(self)
    }

    var backupFilename: String {
        "Productium Export \(Date().formatted(.iso8601.year().month().day()))"
    }

    func readBackup(from url: URL) throws -> RestorePreview {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // Coordinated so a file in iCloud Drive that isn't on the phone yet is downloaded first.
        var coordinated: NSError?
        var read: Result<Data, Error> = .failure(ExportBundle.ReadError.unreadable("the file couldn't be opened"))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinated) { u in
            read = Result { try Data(contentsOf: u, options: .mappedIfSafe) }
        }
        if let coordinated { throw ExportBundle.ReadError.unreadable(coordinated.localizedDescription) }
        let data: Data
        do { data = try read.get() } catch let e as ExportBundle.ReadError { throw e } catch {
            throw ExportBundle.ReadError.unreadable(error.localizedDescription)
        }
        let b = try ExportBundle.read(data)
        return RestorePreview(exportedAt: b.exportedAt, summary: b.summary, bundle: b)
    }

    func applyRestore(_ p: RestorePreview) {
        cancelPendingSave()
        ExportService.restore(p.bundle, into: self)
        clearUndo()
        Task { await checkPermissions() }
        if state.integrations.location { LocationService.shared.monitor(state.places) }
        commit(.replan, toast: "Restored from the export.")
    }
}
