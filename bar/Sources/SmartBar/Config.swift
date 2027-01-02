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
///
/// `url` is the old single address. `urls` is an ordered list: the first one that answers is used,
/// and the first entry is retried while a later one is in use.
struct RemoteHub: Codable, Equatable {
    var url: String
    var urls: [String]
    var token: String
    var name: String
    /// This Mac's own participant on that hub. Hidden from the bar unless bar.json shows it.
    var me: String
    var hideSelf: Bool

    enum CodingKeys: String, CodingKey {
        case url, urls, token, name, me
        case hideSelf = "hide_self"
    }

    init(url: String, token: String, name: String, urls: [String] = [], me: String = "", hideSelf: Bool = true) {
        self.url = url
        self.urls = urls
        self.token = token
        self.name = name
        self.me = me
        self.hideSelf = hideSelf
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try c.decodeIfPresent(String.self, forKey: .url) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        urls = (try c.decodeIfPresent([String].self, forKey: .urls) ?? []).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter { !$0.isEmpty }
        token = try c.decode(String.self, forKey: .token)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        me = try c.decodeIfPresent(String.self, forKey: .me) ?? ""
        hideSelf = try c.decodeIfPresent(Bool.self, forKey: .hideSelf) ?? true
        if url.isEmpty { url = urls.first ?? "" }
    }

    var orderedURLs: [String] {
        if !urls.isEmpty { return urls }
        return url.isEmpty ? [] : [url]
    }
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
    /// Index into the remote hub's ordered URL list.
    private(set) var activeHub = 0
    private var lastPreferredTry = Date.distantPast
    /// False when the hub answers /status but is not a Smart Bar hub.
    private(set) var modernHub = true

    var supportDir: String { home }
    var hubURL: String {
        guard let remote else { return localURL }
        let list = remote.orderedURLs
        if list.indices.contains(activeHub) { return list[activeHub] }
        return list.first ?? remote.url
    }
    var token: String { remote?.token ?? localToken }
    var hubURLs: [String] { remote?.orderedURLs ?? [localURL] }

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
        activeHub = 0
        lastPreferredTry = .distantPast
        modernHub = hub == nil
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
    /// Local overrides in bar.json then set name, color, glyph, order, and who is shown.
    func apply(status: [String: Any]) {
        guard let agents = status["agents"] as? [String: [String: Any]] else { return }
        let listed = status["participants"] as? [[String: Any]] ?? []
        let order = listed.compactMap { $0["id"] as? String }
        let ids = order.isEmpty ? agents.keys.sorted() : order
        var built = ids.compactMap { id -> Participant? in
            guard let agent = agents[id] else { return nil }
            var raw = agent
            if let row = listed.first(where: { $0["id"] as? String == id }) {
                for (key, value) in row where raw[key] == nil { raw[key] = value }
            }
            return Self.participant(from: raw, id: id)
        }
        let hideSelf = remote != nil && (remote?.hideSelf ?? true)
        built = Self.overlay(built, local: localLooks(), me: meID(status), hideSelf: hideSelf)
        participants = built
        live = true
    }

    func look(_ id: String) -> [String: Any] { overrides()[id] ?? [:] }
    func pinned(_ id: String) -> Bool { look(id)["pinned"] as? Bool ?? false }
    func group(of id: String) -> String { look(id)["group"] as? String ?? "" }
    func groupNames() -> [String] { barFile()["groups"] as? [String] ?? [] }
    func addGroup(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var file = barFile()
        var names = groupNames()
        if !names.contains(clean) { names.append(clean) }
        file["groups"] = names
        writeBar(file)
    }

    func hasLook(_ id: String) -> Bool { !(overrides()[id] ?? [:]).isEmpty }

    /// Save a local-only display change. Nothing here is sent to the hub.
    func setLook(_ id: String, _ patch: [String: Any]) {
        var file = barFile()
        var all = overrides()
        var row = all[id] ?? [:]
        for (key, value) in patch { row[key] = value }
        all[id] = row
        file["overrides"] = all
        writeBar(file)
    }

    func resetLook(_ id: String) {
        var file = barFile()
        var all = overrides()
        all[id] = nil
        file["overrides"] = all
        writeBar(file)
        let picture = home + "/looks/\(id).png"
        try? FileManager.default.removeItem(atPath: picture)
    }

    func localAvatar(_ id: String) -> NSImage? {
        guard let rel = look(id)["avatar"] as? String, !rel.isEmpty else { return nil }
        let path = rel.hasPrefix("/") ? rel : home + "/" + rel
        return NSImage(contentsOfFile: path)
    }

    func saveAvatar(_ id: String, from source: URL) -> Bool {
        let folder = home + "/looks"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let dest = folder + "/\(id).png"
        guard let image = NSImage(contentsOf: source), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: URL(fileURLWithPath: dest)) } catch { return false }
        setLook(id, ["avatar": "looks/\(id).png"])
        return true
    }

    func clearAvatar(_ id: String) {
        var file = barFile()
        var all = overrides()
        var row = all[id] ?? [:]
        row["avatar"] = nil
        all[id] = row
        file["overrides"] = all
        writeBar(file)
        try? FileManager.default.removeItem(atPath: home + "/looks/\(id).png")
    }

    func moveLook(_ id: String, by delta: Int, among ids: [String]) {
        var order = ids
        guard let index = order.firstIndex(of: id) else { return }
        let next = index + delta
        guard order.indices.contains(next) else { return }
        order.swapAt(index, next)
        for (n, each) in order.enumerated() { setLook(each, ["order": n]) }
    }

    func reload() {
        let env = ProcessInfo.processInfo.environment
        if let t = env["SMARTBAR_TOKEN"] ?? readTrimmed(home + "/operator.token"), !t.isEmpty { localToken = t }
        if let data = FileManager.default.contents(atPath: remotePath),
           let saved = try? JSONDecoder().decode(RemoteHub.self, from: data) {
            if remote?.orderedURLs != saved.orderedURLs { activeHub = 0 }
            remote = saved
        }
        let file = barFile()
        if let url = env["SMARTBAR_HUB_URL"] ?? file["hub_url"] as? String, !url.isEmpty {
            localURL = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if remote == nil, !live, let list = file["participants"] as? [[String: Any]] {
            participants = list.compactMap { raw in (raw["id"] as? String).flatMap { Self.participant(from: raw, id: $0) } }
        }
    }

    func noteHubAnswered() {
        lastPreferredTry = Date()
    }

    /// Move to the next hub URL. Returns false when every address has been tried.
    @discardableResult
    func failoverHub() -> Bool {
        let list = hubURLs
        guard remote != nil, activeHub + 1 < list.count else { return false }
        activeHub += 1
        return true
    }

    /// While a fallback address is in use, try the preferred one again every half minute.
    func preferHubIfDue(now: Date = Date()) -> Bool {
        guard remote != nil, activeHub > 0, now.timeIntervalSince(lastPreferredTry) >= 30 else { return false }
        lastPreferredTry = now
        activeHub = 0
        return true
    }

    func markHub(modern: Bool) { modernHub = modern }

    private func barFile() -> [String: Any] {
        FileManager.default.contents(atPath: home + "/bar.json")
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func overrides() -> [String: [String: Any]] {
        barFile()["overrides"] as? [String: [String: Any]] ?? [:]
    }

    /// Overrides from the Settings pane, plus a hand-written participants list.
    private func localLooks() -> [[String: Any]] {
        var rows = barFile()["participants"] as? [[String: Any]] ?? []
        if remote == nil { rows = [] } // local hub bar.json participants are the hub's own list, not overrides
        for (id, look) in overrides() {
            var row = look
            row["id"] = id
            rows.append(row)
        }
        return rows
    }

    private func writeBar(_ file: [String: Any]) {
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys]) else { return }
        FileManager.default.createFile(atPath: home + "/bar.json", contents: data, attributes: [.posixPermissions: 0o644])
    }

    private func meID(_ status: [String: Any]) -> String {
        if let me = remote?.me, !me.isEmpty { return me }
        if let id = status["operator_id"] as? String, !id.isEmpty { return id }
        return ""
    }

    /// Local display settings win over a hub that only knows raw ids.
    static func overlay(_ people: [Participant], local: [[String: Any]], me: String, hideSelf: Bool) -> [Participant] {
        var byID = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        var order: [String] = []
        for raw in local {
            guard let id = raw["id"] as? String, var person = byID[id] else { continue }
            if let name = raw["name"] as? String, !name.isEmpty { person.name = name }
            if let color = raw["color"] as? String, !color.isEmpty { person.color = color }
            if let glyph = raw["glyph"] as? String, !glyph.isEmpty { person.glyph = glyph }
            if let shown = raw["show_on_bar"] as? Bool { person.showOnBar = shown }
            if let hidden = raw["hidden"] as? Bool { person.showOnBar = !hidden }
            byID[id] = person
            if !order.contains(id) { order.append(id) }
        }
        for person in people where !order.contains(person.id) { order.append(person.id) }
        let ranked = local.compactMap { raw -> (String, Int)? in
            guard let id = raw["id"] as? String, let order = raw["order"] as? Int else { return nil }
            return (id, order)
        }
        if !ranked.isEmpty {
            let rank = Dictionary(uniqueKeysWithValues: ranked)
            order.sort { (rank[$0] ?? Int.max, $0) < (rank[$1] ?? Int.max, $1) }
        }
        return order.compactMap { id in
            guard var person = byID[id] else { return nil }
            if hideSelf, !me.isEmpty, id == me, local.first(where: { $0["id"] as? String == id })?["show_on_bar"] == nil,
               local.first(where: { $0["id"] as? String == id })?["hidden"] == nil {
                person.showOnBar = false
            }
            return person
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
