import Foundation

enum HubError: Error, Equatable {
    case unreachable
    case notAllowed
    case tooOld
    case refused(String)
}

struct InvitePlace: Decodable, Equatable {
    let url: String
    let command: String
    let instructions: String
    let mcp: String
}

struct Invite: Decodable, Equatable {
    let code: String
    let id: String
    let name: String
    let color: String
    let glyph: String
    let token: String
    /// For bots on the same computer as this app.
    let here: InvitePlace
    /// For bots on other devices. Missing while the hub is closed to the network.
    let nearby: InvitePlace?
    /// For bots anywhere. Only when the hub has a public address.
    let `public`: InvitePlace?
}

struct HubInfo: Decodable, Equatable {
    var version = "1.0.0"
    var name = ""
    var nearby = false
    var nearbyLocked = false
    var nearbyUrl: String?
    var bonjour = "off"

    private enum CodingKeys: CodingKey { case version, name, nearby, nearbyLocked, nearbyUrl, bonjour }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? version
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        nearby = try c.decodeIfPresent(Bool.self, forKey: .nearby) ?? nearby
        nearbyLocked = try c.decodeIfPresent(Bool.self, forKey: .nearbyLocked) ?? nearbyLocked
        nearbyUrl = try c.decodeIfPresent(String.self, forKey: .nearbyUrl)
        bonjour = try c.decodeIfPresent(String.self, forKey: .bonjour) ?? bonjour
    }
}

struct PairingAsk: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let digits: String
}

struct Viewer: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
}

/// The hub's HTTP API, with its errors turned into something that can be shown.
struct HubClient {
    let base: String
    let token: String

    private static func makeSession(direct: Bool) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        if direct { c.connectionProxyDictionary = [:] }
        return URLSession(configuration: c)
    }
    private static let direct = makeSession(direct: true)
    private static let proxied = makeSession(direct: false)

    /// A system-wide proxy is for the internet. This Mac and its network are always reached directly.
    static func session(for url: URL) -> URLSession { isNearby(url.host ?? "") ? direct : proxied }

    static func isNearby(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") || !host.contains(".") { return true }
        let n = host.split(separator: ".").compactMap { UInt8($0) }
        guard n.count == 4, host.split(separator: ".").count == 4 else { return false }
        return n[0] == 127 || n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254)
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static var current: HubClient { HubClient(base: BarConfig.shared.hubURL, token: BarConfig.shared.token) }

    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil, timeout: TimeInterval = 6) async throws -> Data {
        guard let url = URL(string: base + path) else { throw HubError.unreachable }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if !token.isEmpty { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        req.setValue(resolvedLang(), forHTTPHeaderField: "Accept-Language")
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, reply: URLResponse
        do { (data, reply) = try await Self.session(for: url).data(for: req) } catch { throw HubError.unreachable }
        switch (reply as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401: throw HubError.notAllowed
        case 403 where path == "/status": throw HubError.notAllowed
        default:
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let message = obj?["message"] as? String else { throw HubError.tooOld }
            throw HubError.refused(message)
        }
    }

    func object(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: await send(method, path, body)) as? [String: Any] ?? [:]
    }

    /// The version of the hub at this address, or nil if there is no hub.
    func health() async -> String? {
        guard let data = try? await send("GET", "/health", timeout: 2),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["service"] as? String == "smartbar-hub" else { return nil }
        return obj["version"] as? String ?? "1.0.0"
    }

    /// A Smart Bar hub, an older hub that still answers /status, or nothing.
    func probe() async -> String? {
        if let version = await health() { return version }
        guard (try? await object("GET", "/status")) != nil else { return nil }
        return "legacy"
    }

    private struct InviteReply: Decodable { let invite: Invite }

    func invite(name: String, id: String, color: String, glyph: String) async throws -> Invite {
        let body = ["name": name, "id": id, "color": color, "glyph": glyph, "lang": resolvedLang()].filter { !$0.value.isEmpty }
        return try Self.decoder.decode(InviteReply.self, from: await send("POST", "/invites", body)).invite
    }

    func invite(existing bot: String) async throws -> Invite {
        try Self.decoder.decode(InviteReply.self, from: await send("POST", "/invites", ["bot": bot, "lang": resolvedLang()])).invite
    }
}
