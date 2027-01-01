import Cocoa

/// A bot people are likely to add, with the looks it gets on the bar.
struct BotKind: Identifiable, Equatable {
    let id: String
    var name: String
    let color: String
    let glyph: String
    var bundleID: String?
    var fileNames: [String] = []
    /// Where the app keeps its MCP servers, if Smart Bar knows how to add itself there.
    var settingsFile: String?

    /// Call `refresh()` before showing these, so that they match the apps that are installed right now.
    private(set) static var known = all
    private static let all = [
        BotKind(id: "claude", name: "Claude", color: "#E8875F", glyph: "\u{2733}\u{FE0E}", bundleID: "com.anthropic.claudefordesktop", fileNames: ["Claude"],
                settingsFile: "Library/Application Support/Claude/claude_desktop_config.json"),
        BotKind(id: "chatgpt", name: "ChatGPT", color: "#3DDC97", glyph: "\u{232C}", bundleID: "com.openai.chat", fileNames: ["ChatGPT"]),
        BotKind(id: "cursor", name: "Cursor", color: "#9EC8FF", glyph: "\u{2B22}", bundleID: "com.todesktop.230313mzl4w4u92", fileNames: ["Grok Build", "Cursor"],
                settingsFile: ".cursor/mcp.json"),
        BotKind(id: "grok", name: "Grok", color: "#F2F2F2", glyph: "\u{2298}"),
        BotKind(id: "gemini", name: "Gemini", color: "#8AB4FF", glyph: "\u{2726}"),
    ]
    static let other = BotKind(id: "other", name: "", color: "", glyph: "")

    /// Apps get renamed: since November 2026 Cursor is called Grok Build. People look for the name in their Applications folder.
    static func refresh() {
        known = all.map { kind in
            var kind = kind
            if let app = kind.appURL { kind.name = app.deletingPathExtension().lastPathComponent }
            return kind
        }
    }

    var isOther: Bool { self == .other }
    var appURL: URL? {
        guard let id = bundleID else { return nil }
        if let known = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return known }
        // macOS only knows an app once it has been opened. A new one is still in the folder.
        return ["/Applications/", NSHomeDirectory() + "/Applications/"]
            .flatMap { folder in fileNames.map { URL(fileURLWithPath: folder + $0 + ".app") } }
            .first { Bundle(url: $0)?.bundleIdentifier == id }
    }
    var canConnect: Bool { settingsFile != nil && appURL != nil }

    /// The icon of the installed app, enlarged a little so that it fills a circle.
    var appIcon: NSImage? {
        guard let app = appURL else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        return NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            icon.draw(in: rect.insetBy(dx: -34, dy: -34))
            return true
        }
    }
}

/// Connects an AI app on this Mac by adding Smart Bar to its MCP settings.
enum AppConnector {
    struct Unreadable: Error {}

    private static let defaults = UserDefaults.standard
    private static let key = "connectedApps" // bot id -> kind id

    private static var connected: [String: String] {
        get { defaults.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: key) }
    }

    /// The bot that this app already is on the hub, so connecting it again does not create a twin.
    static func bot(for kind: BotKind) -> String? { connected.first { $0.value == kind.id }?.key }

    static func connect(_ kind: BotKind, as invite: Invite) throws {
        guard let path = kind.settingsFile,
              let config = try JSONSerialization.jsonObject(with: Data(invite.here.mcp.utf8)) as? [String: Any],
              let server = (config["mcpServers"] as? [String: Any])?["smartbar"] else { throw Unreadable() }
        try edit(home + path) { servers in servers["smartbar"] = server }
        connected[invite.id] = kind.id
    }

    /// When a bot is removed from the hub, take its entry out of the app again.
    static func forget(bot: String) {
        guard let kindID = connected.removeValue(forKey: bot),
              let path = BotKind.known.first(where: { $0.id == kindID })?.settingsFile,
              FileManager.default.fileExists(atPath: home + path) else { return }
        try? edit(home + path) { servers in servers["smartbar"] = nil }
    }

    private static var home: String { NSHomeDirectory() + "/" }

    /// Change the "mcpServers" part of a settings file and leave the rest as it is. The first change keeps a backup.
    static func edit(_ path: String, _ change: (inout [String: Any]) -> Void) throws {
        let fm = FileManager.default
        var settings: [String: Any] = [:]
        // The file can be a link into someone's own collection of settings. Follow it instead of replacing it.
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        if let data = fm.contents(atPath: file.path), !String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Unreadable() }
            settings = old
            let backup = file.appendingPathExtension("before-smartbar")
            if !fm.fileExists(atPath: backup.path) { try? fm.copyItem(at: file, to: backup) }
        }
        var servers = settings["mcpServers"] as? [String: Any] ?? [:]
        change(&servers)
        settings["mcpServers"] = servers
        let out = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mode = (try? fm.attributesOfItem(atPath: file.path)[.posixPermissions]) ?? 0o600
        try out.write(to: file, options: .atomic)
        try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    static func isOpen(_ kind: BotKind) -> Bool {
        kind.bundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false
    }

    /// Apps read their settings when they start. This quits the app politely, so it can still ask to save work.
    @MainActor static func restart(_ kind: BotKind) async {
        guard let id = kind.bundleID, let app = kind.appURL else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
        for _ in 0..<60 where isOpen(kind) { try? await Task.sleep(nanoseconds: 250_000_000) }
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Give the bot the icon of its app. Only after it has connected, because this already counts as contact.
    static func givePicture(_ kind: BotKind, token: String) {
        guard let icon = kind.appIcon, let tiff = icon.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let hub = HubClient(base: BarConfig.shared.hubURL, token: token)
        Task { _ = try? await hub.send("POST", "/avatar", ["image_base64": png.base64EncodedString()]) }
    }
}
