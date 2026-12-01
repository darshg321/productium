import Foundation

/// v1.6.1: the app's one server, the Pi behind productium.darsh.app (`server/` in the repo). Caddy sends `/v1/g/*` and
/// `/v1/backup*` to productium-server and every other `/v1/*` and `/health` to claude-server, which stays on localhost.
public enum ProductiumServer {
    public static let host = "productium.darsh.app"
    public static let url = "https://\(host)"

    /// Earlier addresses of this server's leaderboard (the pre-1.6.1 Worker, then DuckDNS); groups and invites move here.
    public static let movedLeaderboards: Set<String> = ["https://productium-leaderboard.darshg321.workers.dev",
                                                        "https://productium.duckdns.org"]

    /// Where a stored leaderboard address points now.
    public static func current(_ server: String) -> String {
        let s = server.hasSuffix("/") ? String(server.dropLast()) : server
        return movedLeaderboards.contains(s) ? url : s
    }
}
