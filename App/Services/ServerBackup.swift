import CryptoKit
import Foundation
import ProductiumCore

/// v1.6.1: a copy of each backup on the Productium server (`PUT /v1/backup`), so deleting the app loses nothing even
/// without an iCloud folder. Compressed, then sealed with AES-GCM under a key made from the claude-server API key
/// (kept in the Keychain, which survives an uninstall): the server only stores bytes it can't read. A new API key
/// can't open backups sealed with the old one.
struct ServerBackupProposal {
    let at: Int
    let account: String
    let restore: RestorePreview

    var date: Date { Date(timeIntervalSince1970: Double(at) / 1000) }
    var receiptKey: String { "backup.proposal.\(account)" }
}

@MainActor
enum ServerBackup {
    static let magic = Data("PBK1".utf8)
    static let atKey = "backup.serverAt", errorKey = "backup.serverError"

    enum Failure: LocalizedError {
        case notConnected, status(Int), unreadable
        var errorDescription: String? {
            switch self {
            case .notConnected: return "Connect Claude to keep a copy on the server."
            case .status(let c): return c == 401 ? "The server didn't accept the API key." : "The server answered \(c)."
            case .unreadable: return "The server's backup couldn't be opened with this API key."
            }
        }
    }

    static var lastAt: Date? {
        get { UserDefaults.standard.object(forKey: atKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: atKey) }
    }
    /// The last upload tried, sent or not: offline, a failed one waits an hour instead of rebuilding the export
    /// on every launch and refresh.
    static var lastTry: Date? {
        get { UserDefaults.standard.object(forKey: "server.backup.lastTry") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "server.backup.lastTry") }
    }
    static var lastError: String? {
        get { UserDefaults.standard.string(forKey: errorKey) }
        set { UserDefaults.standard.set(newValue, forKey: errorKey) }
    }

    private static func key(_ apiKey: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data("productium-backup:\(apiKey)".utf8)))
    }

    static func seal(_ data: Data, apiKey: String) throws -> Data {
        let packed = try (data as NSData).compressed(using: .zlib) as Data
        guard let box = try AES.GCM.seal(packed, using: key(apiKey)).combined else { throw Failure.unreadable }
        return magic + box
    }

    static func open(_ sealed: Data, apiKey: String) throws -> Data {
        guard sealed.prefix(magic.count) == magic else { throw Failure.unreadable }
        let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(magic.count))
        let packed = try AES.GCM.open(box, using: key(apiKey))
        return try (packed as NSData).decompressed(using: .zlib) as Data
    }

    private static var apiKey: String? { ClaudeClient.shared.apiKey.flatMap { $0.isEmpty ? nil : $0 } }

    private static func request(_ method: String, apiKey: String) throws -> URLRequest {
        guard let base = ClaudeClient.shared.baseURL else { throw Failure.notConnected }
        var r = URLRequest(url: base.appendingPathComponent("v1/backup"), timeoutInterval: 120)
        r.httpMethod = method
        r.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        return r
    }

    /// Returns the bytes sent.
    static func upload(_ data: Data) async throws -> Int {
        guard let apiKey = Self.apiKey else { throw Failure.notConnected }
        var r = try request("PUT", apiKey: apiKey)
        let body = try seal(data, apiKey: apiKey)
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await URLSession.shared.upload(for: r, from: body)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.status(code) }
        return body.count
    }

    private static func account(_ apiKey: String) -> String {
        SHA256.hash(data: Data("backup-proposal:\(apiKey)".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func matches(_ proposal: ServerBackupProposal) -> Bool {
        apiKey.map { account($0) == proposal.account } == true
    }

    static func proposal() async throws -> ServerBackupProposal? {
        guard let apiKey, var request = try? Self.request("GET", apiKey: apiKey), let url = request.url,
              var parts = URLComponents(url: url.appendingPathComponent("proposal"), resolvingAgainstBaseURL: false) else { return nil }
        let owner = account(apiKey)
        parts.queryItems = [URLQueryItem(name: "after", value: String(UserDefaults.standard.integer(forKey: "backup.proposal.\(owner)")))]
        request.url = parts.url
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode != 204, http.statusCode != 404 else { return nil }
        guard http.statusCode == 200, let raw = http.value(forHTTPHeaderField: "x-backup-at"), let at = Int(raw) else {
            throw Failure.status(http.statusCode)
        }
        let b = try ExportBundle.read(open(data, apiKey: apiKey))
        return ServerBackupProposal(at: at, account: owner, restore: RestorePreview(exportedAt: b.exportedAt, summary: b.summary, bundle: b))
    }

    /// The newest backup on the server, or nil when there's none (or no key yet).
    static func newest() async -> ExportBundle? {
        guard let apiKey = Self.apiKey, var r = try? request("GET", apiKey: apiKey) else { return nil }
        r.timeoutInterval = 30
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let plain = try? open(data, apiKey: apiKey) else { return nil }
        return try? ExportBundle.read(plain)
    }
}

extension AppModel {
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
        UserDefaults.standard.set(proposal.at, forKey: proposal.receiptKey)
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
            UserDefaults.standard.set(proposal.at, forKey: proposal.receiptKey)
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
}
