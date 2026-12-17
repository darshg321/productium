import Foundation

/// v1.6.1: the app's one server, the Pi behind productium.darsh.app (`server/` in the repo). Caddy sends `/v1/g/*` and
/// `/v1/backup*` to productium-server and every other `/v1/*` and `/health` to claude-server, which stays on localhost.
/// v2.1: dev builds (Productium Dev) use preview.productium.darsh.app, the copy a push to `dev` deploys, so the app and
/// the server code it talks to come from the same branch. Preview keeps its own groups and backups; the keys are shared.
public enum ProductiumServer {
    public static let productionHost = "productium.darsh.app"
    public static let previewHost = "preview.productium.darsh.app"
    public static let host = server(forBundle: Bundle.main.bundleIdentifier)
    public static let url = "https://\(host)"

    /// Productium Dev's bundle id is `<prefix>.productium.dev` (signers may add a suffix; the widget adds `.widgets`).
    public static func server(forBundle id: String?) -> String {
        id?.contains(".productium.dev") == true ? previewHost : productionHost
    }

    /// Earlier addresses of this server's leaderboard (the pre-1.6.1 Worker, then DuckDNS); groups and invites move here.
    public static let movedLeaderboards: Set<String> = ["https://productium-leaderboard.darshg321.workers.dev",
                                                        "https://productium.duckdns.org"]

    /// Where a stored leaderboard address points now.
    public static func current(_ server: String) -> String {
        let s = server.hasSuffix("/") ? String(server.dropLast()) : server
        return movedLeaderboards.contains(s) ? url : s
    }
}
