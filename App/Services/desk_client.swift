import Foundation
import ProductiumCore

/// v2.1 §3: the laptop agent's side of the server. The phone pulls what the laptop tracked and posts today's context.
struct DeskClient {
    private let key: String

    init?() {
        guard let key = ClaudeClient.shared.apiKey, !key.isEmpty else { return nil }
        self.key = key
    }

    func cards(after: Int) async throws -> DeskCardList {
        var parts = URLComponents(url: ClaudeClient.defaultURL.appendingPathComponent("v1/desk/cards"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "after", value: "\(after)")]
        guard let url = parts?.url else { throw URLError(.badURL) }
        let (data, status, _) = try await ServerHTTP.send(ServerHTTP.request(url, auth: .apiKey(key), timeout: 20,
                                                                             cache: .reloadIgnoringLocalCacheData))
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(DeskCardList.self, from: data)
    }

    func details(after: Int) async throws -> DeskDay.DetailsAnswers {
        var parts = URLComponents(url: ClaudeClient.defaultURL.appendingPathComponent("v1/desk/details"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "after", value: "\(after)")]
        guard let url = parts?.url else { throw URLError(.badURL) }
        let (data, status, _) = try await ServerHTTP.send(ServerHTTP.request(url, auth: .apiKey(key), timeout: 20,
                                                                             cache: .reloadIgnoringLocalCacheData))
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(DeskDay.DetailsAnswers.self, from: data)
    }

    func post(_ day: DeskDay) async throws {
        let url = ClaudeClient.defaultURL.appendingPathComponent("v1/desk/day")
        let (_, status, _) = try await ServerHTTP.send(ServerHTTP.request(url, method: "PUT", auth: .apiKey(key),
                                                                          json: try JSONEncoder().encode(day), timeout: 20))
        guard status == 200 else { throw URLError(.badServerResponse) }
    }
}
