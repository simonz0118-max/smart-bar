import Cocoa

struct Participant: Equatable {
    var id: String
    var name: String
    var color: String
    var glyph: String
    var showOnBar: Bool
    var busyStyle: String
}

/// A hub on another Mac or server. Saved only when the person chose to use one.
struct RemoteHub: Codable, Equatable {
    var url: String
    var token: String
    var name: String
}

/// Which hub to talk to, and who is on it.
///
/// On this Mac both come from files that the hub writes to ~/.smartbar. As soon as the hub answers, its live
/// answer takes over, which is also how this works with a hub on another Mac.
final class BarConfig {
    static let shared = BarConfig()
    static let defaultURL = "http://127.0.0.1:8799"

    let home: String
    private(set) var remote: RemoteHub?
    private(set) var participants: [Participant] = []
    private var localURL = BarConfig.defaultURL
    private var localToken = ""
    private var live = false

    var supportDir: String { home }
    var hubURL: String { remote?.url ?? localURL }
    var token: String { remote?.token ?? localToken }

    private init() {
        home = NSString(string: ProcessInfo.processInfo.environment["SMARTBAR_HOME"] ?? "~/.smartbar").expandingTildeInPath
        if let data = FileManager.default.contents(atPath: remotePath) {
            remote = try? JSONDecoder().decode(RemoteHub.self, from: data)
        }
        reload()
    }

    private var remotePath: String { home + "/remote.json" }

    var barIds: [String] { participants.filter { $0.showOnBar }.map { $0.id } }

    func participant(_ id: String) -> Participant? { participants.first { $0.id == id } }
    func displayName(_ id: String) -> String { participant(id)?.name ?? id }

    func glyph(_ id: String) -> String {
        if let g = participant(id)?.glyph, !g.isEmpty { return g }
        return String(displayName(id).prefix(1)).uppercased()
    }

    func busyStyle(_ id: String) -> String { participant(id)?.busyStyle ?? "arc" }
    func color(_ id: String) -> NSColor { parseColor(participant(id)?.color ?? "#FFFFFF") }

    func use(_ hub: RemoteHub?) {
        remote = hub
        live = false
        participants = []
        let fm = FileManager.default
        if let hub = hub, let data = try? JSONEncoder().encode(hub) {
            try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
            fm.createFile(atPath: remotePath, contents: data, attributes: [.posixPermissions: 0o600])
        } else {
            try? fm.removeItem(atPath: remotePath)
        }
        reload()
    }

    /// The people on the hub, in its own order, from a /status answer.
    func apply(status: [String: Any]) {
        guard let agents = status["agents"] as? [String: [String: Any]] else { return }
        let order = (status["participants"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? agents.keys.sorted()
        participants = order.compactMap { id in agents[id].flatMap { Self.participant(from: $0, id: id) } }
        live = true
    }

    func reload() {
        let env = ProcessInfo.processInfo.environment
        if let t = env["SMARTBAR_TOKEN"] ?? readTrimmed(home + "/operator.token"), !t.isEmpty { localToken = t }
        let file = FileManager.default.contents(atPath: home + "/bar.json")
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if let url = env["SMARTBAR_HUB_URL"] ?? file["hub_url"] as? String, !url.isEmpty {
            localURL = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if remote == nil, !live, let list = file["participants"] as? [[String: Any]] {
            participants = list.compactMap { raw in (raw["id"] as? String).flatMap { Self.participant(from: raw, id: $0) } }
        }
    }

    private static func participant(from raw: [String: Any], id: String) -> Participant? {
        guard !id.isEmpty else { return nil }
        let name = (raw["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
        return Participant(
            id: id,
            name: name,
            color: (raw["color"] as? String) ?? "#FFFFFF",
            glyph: (raw["glyph"] as? String) ?? String(name.prefix(1)).uppercased(),
            showOnBar: (raw["show_on_bar"] as? Bool) ?? true,
            busyStyle: (raw["busy_style"] as? String) ?? "arc"
        )
    }
}

func readTrimmed(_ path: String) -> String? {
    (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

func parseColor(_ hex: String) -> NSColor {
    var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return .white }
    let r = CGFloat((v >> 16) & 0xFF) / 255
    let g = CGFloat((v >> 8) & 0xFF) / 255
    let b = CGFloat(v & 0xFF) / 255
    return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
}
