import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("backup.lastAt") private var lastBackup: Double = 0
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: RestorePreview?
    @State private var errorText: String?
    @State private var confirmDelete = false
    @State private var exportURLs: [URL] = []

    var body: some View {
        List {
            DailyBackupSection()

            Section {
                Button {
                    Task {
                        do {
                            document = BackupDocument(data: try await model.backupData())
                            exporting = true
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                } label: {
                    SettingsLabel(title: "Back Up All Data", symbol: "square.and.arrow.down.fill", color: .blue)
                }
                if lastBackup > 0 {
                    LabeledContent("Last Backup", value: Date(timeIntervalSince1970: lastBackup).formatted(date: .abbreviated, time: .shortened))
                }
            } footer: {
                Text("Saves every byte Productium keeps to one file you choose where to keep: tasks, your time log, sleep and screen-time history, places, goals, what it has learned about you, About You, every prompt you've sent (with its screenshots) and every AI reply, AI usage, all settings, and a snapshot of notifications and permissions for debugging. Your API key isn't included: it stays in the Keychain.")
            }

            Section {
                Button { importing = true } label: {
                    SettingsLabel(title: "Restore from Backup…", symbol: "arrow.counterclockwise", color: .green)
                }
            } footer: {
                Text("Replaces everything on this phone with the backup. What's here now is set aside first, so nothing is lost by picking the wrong file.")
            }

            Section {
                if exportURLs.isEmpty {
                    Button { exportURLs = (try? model.exportFiles()) ?? [] } label: {
                        SettingsLabel(title: "Export Spreadsheets & Calendar", symbol: "tablecells.fill", color: .green)
                    }
                } else {
                    ShareLink(items: exportURLs) {
                        SettingsLabel(title: "Share \(exportURLs.count) Files", symbol: "square.and.arrow.up.fill", color: .blue)
                    }
                }
            } footer: {
                Text("CSV files for your own analysis, plus your plan as an .ics calendar.")
            }

            FeedbackSection()

            Section {
                Button("Delete All Data", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Backup & Restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: model.backupFilename) { r in
            switch r {
            case .success:
                lastBackup = Date().timeIntervalSince1970
                model.toast = "Backup saved."
            case .failure(let e):
                errorText = e.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            switch r {
            case .success(let url):
                Task {
                    do { pending = try await model.readBackup(from: url) } catch {
                        errorText = (error as? ExportBundle.ReadError)?.description ?? error.localizedDescription
                    }
                }
            case .failure(let e):
                errorText = e.localizedDescription
            }
        }
        .alert("Restore This Backup?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { p in
            Button("Replace All Data", role: .destructive) { model.applyRestore(p) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text((p.exportedAt.map { "Made \($0.formatted(date: .abbreviated, time: .shortened)). " } ?? "") + p.summary
                 + " Everything on this phone will be replaced.")
        }
        .alert("Couldn't Do That", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .confirmationDialog("Delete all Productium data on this phone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete All Data", role: .destructive) { model.deleteEverything() }
        } message: {
            Text("Back up first if you might want it again.")
        }
    }
}

/// Notes for whoever builds Productium. Kept in the app's data, so they travel in every backup and export.
struct FeedbackSection: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            TextField("What's working, what isn't, what you'd change…", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .focused($focused)
            Button("Save Feedback") {
                model.addFeedback(text)
                text = ""
                focused = false
                model.toast = "Saved. It's in your next backup."
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(model.state.feedback.suffix(3).reversed()) { f in FeedbackRow(feedback: f) }
            if !model.state.feedback.isEmpty {
                NavigationLink { AllFeedbackView() } label: {
                    LabeledContent("All Feedback", value: "\(model.state.feedback.count)")
                }
            }
        } header: { Text("Feedback") } footer: {
            Text("Goes into your backups and exports, nowhere else. Send the export file to share it.")
        }
    }
}

struct FeedbackRow: View {
    let feedback: Feedback

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(feedback.text).font(.subheadline).lineLimit(3)
            Text([feedback.appVersion, feedback.at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Every note, newest first, by the version it was written in. Tap to edit, swipe to delete.
struct AllFeedbackView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Feedback?

    var body: some View {
        let notes = model.state.feedback.sorted { $0.at > $1.at }
        let versions = notes.reduce(into: [String]()) { out, f in
            let v = f.appVersion ?? "Unknown version"
            if !out.contains(v) { out.append(v) }
        }
        List {
            ForEach(versions, id: \.self) { v in
                Section(v) {
                    ForEach(notes.filter { ($0.appVersion ?? "Unknown version") == v }) { f in
                        Button { editing = f } label: { FeedbackRow(feedback: f) }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { model.deleteFeedback(f.id) }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("All Feedback")
        .sheet(item: $editing) { f in FeedbackEditor(feedback: f) }
    }
}

struct FeedbackEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let feedback: Feedback
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Feedback", text: $text, axis: .vertical).lineLimit(3...12)
                } footer: {
                    Text([feedback.appVersion, feedback.at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                }
                Section {
                    Button("Delete", role: .destructive) {
                        model.deleteFeedback(feedback.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.updateFeedback(feedback.id, text: text)
                        dismiss()
                    }
                }
            }
            .onAppear { text = feedback.text }
        }
    }
}

/// The keyed server copy is how data comes back after an uninstall; an export folder is optional.
struct DailyBackupSection: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false

    private var recovery: (text: String, ok: Bool) {
        switch Recovery.status(serverConnected: ClaudeClient.shared.serverConfigured, serverAt: ServerBackup.lastAt, now: Date()) {
        case .current(let at): return (at.formatted(date: .abbreviated, time: .shortened), true)
        case .stale(let at): return ("Last " + at.formatted(date: .abbreviated, time: .shortened), false)
        case .never: return ("Not Yet", false)
        case .notConnected: return ("Not Connected", false)
        }
    }

    var body: some View {
        let b = model.state.backup
        Section {
            LabeledContent {
                Text(recovery.text).foregroundStyle(recovery.ok ? Color.secondary : Theme.alert)
            } label: {
                SettingsLabel(title: "Server Recovery", symbol: recovery.ok ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill",
                              color: recovery.ok ? .green : .orange)
            }
            if let e = ServerBackup.lastError {
                Label("Server copy: \(e)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert).font(.subheadline)
            }
            if let w = b.lastWrite {
                let size = model.lastBackupBytes.map { " · " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                LabeledContent("Last Copy on This Phone", value: w.formatted(date: .abbreviated, time: .shortened) + size)
            }
            if b.failing, let e = b.lastError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert).font(.subheadline)
            }
            Button {
                Task {
                    await model.backupIfDue(force: true)
                    if let n = model.lastBackupBytes, model.state.backup.lastError == nil {
                        model.toast = "Backed up \(ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)) at \(Date().hm)"
                    }
                }
            } label: {
                if model.backingUp { Label("Backing Up…", systemImage: "arrow.triangle.2.circlepath") } else { Text("Back Up Now") }
            }
            .disabled(model.backingUp)
        } header: { Text("Twice a Day") } footer: {
            Text("A sealed copy goes to the Productium server, so a reinstall with the same API key can restore it.")
        }
        Section {
            Button { picking = true } label: {
                LabeledContent {
                    Text(BackupService.hasFolder ? (b.folderName ?? "Folder") : "None")
                } label: {
                    SettingsLabel(title: "Export Folder", symbol: "folder.fill", color: .blue)
                }
            }
            .foregroundStyle(.primary)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
                if case .success(let url) = r { model.chooseBackupFolder(url) }
            }
        } header: { Text("Optional") } footer: {
            Text(BackupService.hasFolder ? "Each backup is also saved as a file in this folder."
                 : "Backup files are kept in Files → On My iPhone → \(AppInfo.name) → Backups. Pick a folder to also keep them elsewhere.")
        }
    }
}
