import Cocoa

struct Participant {
    var id: String
    var name: String
    var color: String
    var glyph: String
    var showOnBar: Bool
    var busyStyle: String
}

final class BarConfig {
    static let shared = BarConfig()

    let home: String
    var hubURL: String = "http://127.0.0.1:8799"
    var token: String = ""
    var participants: [Participant] = []

    var supportDir: String { home }

    private init() {
        home = NSString(string: "~/.smartbar").expandingTildeInPath
        reload()
    }

    var barIds: [String] {
        let ids = participants.filter { $0.showOnBar }.map { $0.id }
        return ids
    }

    func participant(_ id: String) -> Participant? {
        participants.first { $0.id == id }
    }

    func displayName(_ id: String) -> String {
        participant(id)?.name ?? id
    }

    func glyph(_ id: String) -> String {
        if let g = participant(id)?.glyph, !g.isEmpty { return g }
        return String(displayName(id).prefix(1)).uppercased()
    }

    func busyStyle(_ id: String) -> String {
        participant(id)?.busyStyle ?? "arc"
    }

    func color(_ id: String) -> NSColor {
        parseColor(participant(id)?.color ?? "#FFFFFF")
    }

    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        if let tok = readTrimmed(home + "/operator.token"), !tok.isEmpty {
            token = tok
        }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: home + "/bar.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let url = obj["hub_url"] as? String, !url.isEmpty {
                hubURL = url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
            if let list = obj["participants"] as? [[String: Any]] {
                participants = list.compactMap { raw in
                    guard let id = raw["id"] as? String, !id.isEmpty else { return nil }
                    return Participant(
                        id: id,
                        name: (raw["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
                        color: (raw["color"] as? String) ?? "#FFFFFF",
                        glyph: (raw["glyph"] as? String) ?? String(id.prefix(1)).uppercased(),
                        showOnBar: (raw["show_on_bar"] as? Bool) ?? true,
                        busyStyle: (raw["busy_style"] as? String) ?? "arc"
                    )
                }
            }
        }
        if let env = ProcessInfo.processInfo.environment["SMARTBAR_HUB_URL"], !env.isEmpty {
            hubURL = env.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let envTok = ProcessInfo.processInfo.environment["SMARTBAR_TOKEN"], !envTok.isEmpty {
            token = envTok
        }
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
