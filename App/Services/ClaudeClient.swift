import Foundation
import Security
import os
import ProductiumCore

enum Keychain {
    /// Dev builds on the unsigned CI simulator have no Keychain (errSecMissingEntitlement): their values live in memory
    /// for the run instead. Release builds never use this.
    nonisolated(unsafe) private static var memory: [String: String] = [:]
    private static let lock = NSLock()
    private static let log = Logger(subsystem: "app.productium", category: "keychain")

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                   kSecAttrService as String: "productium"]
        SecItemDelete(base as CFDictionary)
        lock.withLock { memory[key] = nil }
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status != errSecSuccess else { return }
        log.error("add \(key, privacy: .public) failed: \(status, privacy: .public)")
        if status == errSecMissingEntitlement, AppInfo.isDev { lock.withLock { memory[key] = value } }
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecAttrService as String: "productium", kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else {
            return AppInfo.isDev ? lock.withLock { memory[key] } : nil
        }
        return String(data: d, encoding: .utf8)
    }
}

enum AIError: LocalizedError {
    case notConfigured, server(Int, String), unusable(String), overBudget, subscriptionLimit(Date)

    var detail: String? {
        switch self {
        case .unusable(let raw): return raw.isEmpty ? "(empty reply)" : String(raw.prefix(1500))
        case .server(_, let msg): return msg
        default: return nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Connect your Claude server in Settings to use this."
        case .server(let code, let msg):
            switch code {
            case 401: return "The server didn't accept the API key. Check it in Settings → Claude."
            case 402: return "Hack Club AI's daily limit is spent. It resets at midnight UTC."
            case 429: return "Claude is at its usage limit. Try again in a bit."
            case 529, 503: return "The server is busy. Send again in a moment."
            case 200: return "Your server address answered, but not as claude-server. Check the address in Settings → Claude."
            default: return "Server error \(code): \(msg)"
            }
        case .unusable: return "Claude's reply came back empty twice, so nothing was changed. Send it again."
        case .subscriptionLimit(let reset): return "Claude is busy until \(reset.hm)."
        case .overBudget: return "Today's \(dollarsLabel(HackClubAI.dailyDollars)) of Hack Club AI is spent, so this waits until tomorrow."
        }
    }
}

struct ServerUsage: Codable, Equatable {
    struct Row: Codable, Equatable {
        var model: String
        var requests: Int
        var input_tokens: Int
        var output_tokens: Int
        var cached: Int?
        var cache_read_tokens: Int?
        var cache_write_tokens: Int?
        var tokens: Int { output_tokens }
    }
    struct Key: Codable, Equatable {
        var name: String?; var rpm: Int?; var daily: Int?
        var tokens_daily: Int?; var tokens_weekly: Int?; var tokens_today: Int?; var tokens_week: Int?
    }
    var key: Key?
    var today: [Row]
    var last_7_days: [Row]

    var todayTokens: Int { today.reduce(0) { $0 + $1.tokens } }
    var weekTokens: Int { last_7_days.reduce(0) { $0 + $1.tokens } }
    var todayRequests: Int { today.reduce(0) { $0 + $1.requests } }
}

struct SubscriptionStatus: Codable, Equatable {
    struct Limit: Codable, Equatable, Identifiable {
        var kind: String?
        var label: String
        var percent: Double
        var resets_at: String?
        var severity: String?
        var active: Bool?
        var id: String { (kind ?? "") + label }
        var resetsAt: Date? { resets_at.flatMap(SubscriptionBlock.date) }
    }
    struct Event: Codable, Equatable {
        var status: String?
        var type: String?
        var resets_at: Double?
        var utilization: Double?
        var seen_at: Double?
    }
    var plan: String?
    var fetched_at: Double?
    var limits: [Limit]
    var source: String?
    var error: String?
    var last_event: Event?
    var legacy: Bool? = nil

    var fetchedAt: Date? { fetched_at.map { Date(timeIntervalSince1970: $0) } }

    func blockedUntil(now: Date) -> Date? {
        SubscriptionBlock.until(limits: limits.map { (percent: $0.percent, resetsAt: $0.resetsAt) }, eventStatus: last_event?.status,
                                eventReset: last_event?.resets_at, now: now)
    }
}

/// Where the AI runs: Claude on the Productium server (claude-server), Hack Club AI (v1.7.4), or DeepSeek through the
/// Productium server's Vercel AI Gateway (v2.1, `DeepSeekAI`).
enum AIProvider: String, CaseIterable {
    case server, hackClub, deepseek
    var title: String {
        switch self {
        case .server: return "Productium Server"
        case .hackClub: return "Hack Club AI"
        case .deepseek: return "DeepSeek (Vercel)"
        }
    }
}

final class ClaudeClient {
    static let shared = ClaudeClient()
    /// v1.6.1: every app uses the Productium server on the Pi (Caddy in front of claude-server and productium-server,
    /// `server/`); there's no other address to pick.
    static var defaultURL: URL { testServer ?? URL(string: ProductiumServer.url)! }
    /// Dev builds' test runner only (`server http://127.0.0.1:PORT`: a server on the Mac running the simulator, so the
    /// CI run can open the Board); kept in memory, never stored.
    nonisolated(unsafe) static var testServer: URL?

    var onUsage: (@MainActor (AIFeature, String, TokenCount, UUID) -> Void)?
    var onCall: (@MainActor (AICall) -> Void)?

    var baseURL: URL? { Self.defaultURL }

    var apiKey: String? {
        get { Keychain.get("server.key") }
        set { Keychain.set(newValue, for: "server.key") }
    }

    /// Backups, the leaderboard and server usage always use the Productium server.
    var serverConfigured: Bool { baseURL != nil && !(apiKey ?? "").isEmpty }

    var provider: AIProvider {
        get { AIProvider(rawValue: LocalStore.defaults.string(forKey: LocalStore.Key.aiProvider) ?? "") ?? .server }
        set { LocalStore.defaults.set(newValue.rawValue, forKey: LocalStore.Key.aiProvider) }
    }

    var hackClubKey: String? {
        get { Keychain.get("hackclub.key") }
        set { Keychain.set(newValue, for: "hackclub.key") }
    }

    /// Hack Club AI and DeepSeek are counted in dollars: true once today's spend is over the limit (set by the app).
    var overBudget: (@MainActor () -> Bool)?

    /// DeepSeek, unless this call is the fallback or today's DeepSeek spend is past `DeepSeekAI.dailyDollars` (then
    /// Claude on the same server takes it).
    private func onDeepSeek(_ viaClaude: Bool) async -> Bool {
        guard provider == .deepseek, !viaClaude else { return false }
        guard let check = overBudget else { return true }
        return !(await MainActor.run(body: { check() }))
    }

    var isConfigured: Bool { provider == .hackClub ? !(hackClubKey ?? "").isEmpty : serverConfigured }

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 90
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private func request(_ path: String) throws -> URLRequest {
        guard let base = baseURL, let key = apiKey, !key.isEmpty else { throw AIError.notConfigured }
        return ServerHTTP.request(base.appendingPathComponent(path), auth: .apiKey(key))
    }

    /// v2.1: a DeepSeek call that fails or can't be read is sent once more to Claude (`viaClaude`), so the student
    /// never sees DeepSeek's errors.
    func complete(_ req: AIRequest, feature: AIFeature, attempt: Int = 1, viaClaude: Bool = false) async throws -> AIResponse {
        var call = AICall(request: req, feature: feature, at: Date(), attempt: attempt)
        let started = Date()
        func log(status: Int?, body: String, error: String?, model: String? = nil, tokens: TokenCount? = nil) async {
            call.status = status
            call.response = body
            call.error = error
            call.model = model
            call.tokens = tokens
            call.durationMs = Int(Date().timeIntervalSince(started) * 1000)
            let c = call
            if let cb = onCall { await MainActor.run { cb(c) } }
        }
        let hackClub = provider == .hackClub
        let deepSeek = await onDeepSeek(viaClaude)
        var r: URLRequest
        if hackClub {
            guard let key = hackClubKey, !key.isEmpty else { throw AIError.notConfigured }
            if let check = overBudget, await MainActor.run(body: { check() }) { throw AIError.overBudget }
            r = URLRequest(url: HackClubAI.chatURL)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            r.httpBody = try JSONEncoder().encode(HackClubAI.body(req))
        } else {
            r = try request("v1/messages")
            if let ttl = req.cacheTTL { r.setValue(String(ttl), forHTTPHeaderField: "x-cache-ttl") }
            r.httpBody = try JSONEncoder().encode(deepSeek ? DeepSeekAI.request(req) : req)
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 120
        var data = Data(), code = 0
        do {
            var (d, resp) = try await session.data(for: r)
            code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if [502, 503, 504, 529].contains(code),
               hackClub || SubscriptionReset.fromMessage(String(decoding: d, as: UTF8.self), now: Date(), timeZone: .current) == nil {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                (d, resp) = try await session.data(for: r)
                code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            }
            data = d
        } catch {
            await log(status: nil, body: "", error: error.localizedDescription)
            if deepSeek { return try await complete(req, feature: feature, attempt: attempt, viaClaude: true) }
            throw error
        }
        let body = String(data: data, encoding: .utf8) ?? "(\(data.count) bytes, not text)"
        guard code == 200 else {
            struct Err: Decodable { struct E: Decodable { var message: String? }; var error: E? }
            struct Plain: Decodable { var error: String? }
            let msg = (try? JSONDecoder().decode(Err.self, from: data))?.error?.message
                ?? (try? JSONDecoder().decode(Plain.self, from: data))?.error ?? body
            await log(status: code, body: body, error: "HTTP \(code): \(msg.prefix(300))")
            if deepSeek, code != 401 { return try await complete(req, feature: feature, attempt: attempt, viaClaude: true) }
            if !hackClub {
                let now = Date()
                if let reset = SubscriptionReset.fromMessage(msg, now: now, timeZone: .current) {
                    throw AIError.subscriptionLimit(reset)
                }
                if code == 429, let reset = await subscription()?.blockedUntil(now: now) {
                    throw AIError.subscriptionLimit(reset)
                }
            }
            throw AIError.server(code, String(msg.prefix(200)))
        }
        let parsed: AIResponse? = hackClub ? HackClubAI.reply(data, requestedModel: req.model)
            : (try? JSONDecoder().decode(AIResponse.self, from: data))
        guard let res = parsed else {
            await log(status: code, body: body, error: hackClub ? "Not a Hack Club AI reply" : "Not a claude-server reply")
            if deepSeek { return try await complete(req, feature: feature, attempt: attempt, viaClaude: true) }
            throw AIError.server(200, String(body.prefix(200)))
        }
        let tokens = res.tokens, model = res.model ?? req.model
        await log(status: code, body: body, error: nil, model: model, tokens: tokens)
        let id = call.id
        if let cb = onUsage { await MainActor.run { cb(feature, model, tokens, id) } }
        return res
    }

    /// v2.0 §5.5: the same call as an event stream: `onReply` gets the reply's words as they arrive. Anything the
    /// stream can't give (Hack Club AI, an error status, a cut stream) goes through `complete`, which knows the errors.
    func stream(_ req: AIRequest, feature: AIFeature, onReply: @escaping @MainActor (String) -> Void) async throws -> AIResponse {
        guard provider != .hackClub else { return try await complete(req, feature: feature) }
        var streamed = await onDeepSeek(false) ? DeepSeekAI.request(req) : req
        streamed.stream = true
        var call = AICall(request: req, feature: feature, at: Date(), attempt: 1)
        let started = Date()
        var r = try request("v1/messages")
        if let ttl = req.cacheTTL { r.setValue(String(ttl), forHTTPHeaderField: "x-cache-ttl") }
        r.httpBody = try JSONEncoder().encode(streamed)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 120
        guard let (bytes, resp) = try? await session.bytes(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return try await complete(req, feature: feature)
        }
        var assembled = MessageStream()
        do {
            for try await line in bytes.lines {
                guard assembled.feed(line) else { continue }
                let text = assembled.reply
                await onReply(text)
            }
        } catch {
            return try await complete(req, feature: feature)
        }
        guard let data = assembled.response, let res = try? JSONDecoder().decode(AIResponse.self, from: data) else {
            return try await complete(req, feature: feature)
        }
        let tokens = res.tokens, model = res.model ?? req.model
        call.status = 200
        call.response = String(data: data, encoding: .utf8) ?? ""
        call.model = model
        call.tokens = tokens
        call.durationMs = Int(Date().timeIntervalSince(started) * 1000)
        let logged = call
        if let cb = onCall { await MainActor.run { cb(logged) } }
        if let cb = onUsage { await MainActor.run { cb(feature, model, tokens, logged.id) } }
        return res
    }

    func send<T>(_ req: AIRequest, feature: AIFeature, onReply: (@MainActor (String) -> Void)? = nil, viaClaude: Bool = false,
                 read: (AIResponse) -> T?) async throws -> (value: T, response: AIResponse, tokens: TokenCount) {
        let first: AIResponse
        if viaClaude {
            first = try await complete(req, feature: feature, viaClaude: true)
        } else if let onReply {
            first = try await stream(req, feature: feature, onReply: onReply)
        } else {
            first = try await complete(req, feature: feature)
        }
        if let v = read(first) { return (v, first, first.tokens) }
        let second = try await complete(req.retry(after: first), feature: feature, attempt: 2, viaClaude: viaClaude)
        if let v = read(second) { return (v, second, first.tokens + second.tokens) }
        if provider == .deepseek, let third = try? await complete(req.retry(after: second), feature: feature, attempt: 3, viaClaude: true),
           let v = read(third) {
            return (v, third, first.tokens + second.tokens + third.tokens)
        }
        throw AIError.unusable(second.text.isEmpty ? first.text : second.text)
    }

    func structured<T: Decodable>(feature: AIFeature, system: String, user: String, schema: JSONValue, as type: T.Type,
                                  maxTokens: Int, cacheTTL: Int? = nil, model: String? = nil, effort: String? = nil,
                                  accept: @escaping (T) -> Bool = { _ in true }) async throws -> T {
        let route = feature.route(hackClub: provider == .hackClub)
        let model = model ?? route.model
        let effort = effort ?? route.effort
        let req = AIRequest(model: model, system: system, messages: [AIMessage(role: "user", content: user)],
                            schema: schema, maxTokens: maxTokens, cacheTTL: cacheTTL, effort: effort)
        return try await send(req, feature: feature) { $0.decoded(T.self, schema: schema, accept: accept) }.value
    }

    func ping() async -> Bool {
        if provider == .hackClub {
            let r = ServerHTTP.request(HackClubAI.upURL, timeout: 8)
            return (try? await session.data(for: r)).map { ($0.1 as? HTTPURLResponse)?.statusCode == 200 } ?? false
        }
        guard let base = baseURL else { return false }
        let auth = apiKey.flatMap { $0.isEmpty ? nil : ServerHTTP.Auth.apiKey($0) } ?? ServerHTTP.Auth.none
        let r = ServerHTTP.request(base.appendingPathComponent("health"), auth: auth, timeout: 8)
        guard let (data, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data))?["ok"] == .bool(true)
    }

    enum Check: Equatable { case ok, badKey, unreachable }

    /// The Hack Club AI key, checked against its token stats (no tokens used).
    func verifyHackClub() async -> Check {
        let r = ServerHTTP.request(HackClubAI.statsURL, auth: .bearer(hackClubKey ?? ""), timeout: 8)
        guard let (_, resp) = try? await session.data(for: r), let code = (resp as? HTTPURLResponse)?.statusCode else { return .unreachable }
        return code == 200 ? .ok : code == 401 || code == 403 ? .badKey : .unreachable
    }

    func verify() async -> Check {
        guard let base = baseURL else { return .unreachable }
        let r = ServerHTTP.request(base.appendingPathComponent("v1/usage"), auth: .apiKey(apiKey ?? ""), timeout: 8)
        guard let (_, resp) = try? await session.data(for: r), let code = (resp as? HTTPURLResponse)?.statusCode else { return .unreachable }
        return code == 200 ? .ok : code == 401 ? .badKey : .unreachable
    }

    func subscription() async -> SubscriptionStatus? {
        guard var r = try? request("v1/subscription") else { return nil }
        r.timeoutInterval = 12
        if let (data, resp) = try? await session.data(for: r), let code = (resp as? HTTPURLResponse)?.statusCode {
            if code == 200, let s = try? JSONDecoder().decode(SubscriptionStatus.self, from: data) { return s }
            guard code == 404 else { return nil }
        }
        guard var h = try? request("health") else { return nil }
        h.timeoutInterval = 8
        struct Health: Decodable {
            struct Info: Decodable { var status: String?; var rateLimitType: String?; var resetsAt: Double?; var utilization: Double? }
            var subscription: Info?
            var subscription_seen_at: Double?
        }
        guard let (data, resp) = try? await session.data(for: h), (resp as? HTTPURLResponse)?.statusCode == 200,
              let health = try? JSONDecoder().decode(Health.self, from: data) else { return nil }
        let e = health.subscription.map {
            SubscriptionStatus.Event(status: $0.status, type: $0.rateLimitType, resets_at: $0.resetsAt, utilization: $0.utilization,
                                     seen_at: health.subscription_seen_at)
        }
        return SubscriptionStatus(plan: nil, fetched_at: Date().timeIntervalSince1970, limits: [], source: "health",
                                  error: nil, last_event: e, legacy: true)
    }

    func usage() async -> ServerUsage? {
        guard var r = try? request("v1/usage") else { return nil }
        r.timeoutInterval = 8
        guard let (data, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(ServerUsage.self, from: data)
    }
}
