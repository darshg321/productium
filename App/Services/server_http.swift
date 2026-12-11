import Foundation

/// Requests to the Productium server (Claude, backups, the leaderboard, Whiteboard), built and sent one way.
enum ServerHTTP {
    enum Auth { case apiKey(String), bearer(String), none }

    static func request(_ url: URL, method: String = "GET", auth: Auth = .none, json body: Data? = nil, timeout: TimeInterval = 60,
                        cache: URLRequest.CachePolicy = .useProtocolCachePolicy) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: cache, timeoutInterval: timeout)
        r.httpMethod = method
        switch auth {
        case .apiKey(let key): r.setValue(key, forHTTPHeaderField: "x-api-key")
        case .bearer(let key): r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .none: break
        }
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    /// The body and the status (0 when the answer wasn't HTTP). `upload` sends that body instead of the request's.
    static func send(_ r: URLRequest, upload: Data? = nil, session: URLSession = .shared) async throws
        -> (data: Data, status: Int, response: HTTPURLResponse?) {
        let pair: (Data, URLResponse)
        if let upload { pair = try await session.upload(for: r, from: upload) } else { pair = try await session.data(for: r) }
        let http = pair.1 as? HTTPURLResponse
        return (pair.0, http?.statusCode ?? 0, http)
    }
}
