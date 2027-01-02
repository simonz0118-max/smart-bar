import AppKit
import SwiftUI

struct Bot: Identifiable, Equatable {
    let id: String
    var name: String
    var color: String
    var glyph: String
    var online: Bool
    var busy: Bool
    var detail: String
    var lastSeen: Date?
    var onBar: Bool
    var hasKey: Bool
    var signedOnly: Bool
    var publicKey: String
}

enum HubPhase: Equatable {
    case looking, starting, running
    case off               // turned off by the person
    case failed(String)    // the hub on this Mac does not start; holds the reason in plain words
    case lost              // the chosen hub on another Mac does not answer
    case refused           // a hub answers, but it does not know this app
}

enum Pane: String, CaseIterable, Identifiable {
    case general, hub, bots, about
    var id: String { rawValue }
    var title: String { L("pane." + rawValue) }
}

enum Sheet: Identifiable, Equatable {
    case welcome
    case addBot
    case reconnect(Bot)
    var id: String {
        switch self {
        case .welcome: return "welcome"
        case .addBot: return "add"
        case .reconnect(let bot): return "reconnect-" + bot.id
        }
    }
}

/// How asking another Mac for permission is going.
enum Asking: Equatable {
    case waiting(hub: String, digits: String)
    case declined(hub: String)
}

/// Everything the windows and the bar show, kept current by asking the hub.
final class AppModel: ObservableObject {
    static let shared = AppModel()
    /// The first hub version with invites. Older ones still show their bots.
    static let firstWithInvites = "1.1.0"

    @Published private(set) var phase = HubPhase.looking
    @Published private(set) var info = HubInfo()
    @Published private(set) var bots: [Bot] = []
    @Published private(set) var asks: [PairingAsk] = []
    @Published private(set) var viewers: [Viewer] = []
    @Published private(set) var remote = BarConfig.shared.remote
    @Published private(set) var asking: Asking?
    @Published private(set) var isUpdating = false
    @Published private(set) var pictures = 0
    /// False for an older hub that has no invites, pairing, or admin routes.
    @Published private(set) var hubAdmin = true

    @Published var pane = Pane.bots
    @Published var sheet: Sheet?

    @Published private(set) var lang = AppLang.system
    @Published private(set) var theme = DockTheme.classic
    @Published private(set) var size = DockSize.medium
    @Published private(set) var names = true
    @Published private(set) var layout = BarLayout.automatic
    @Published private(set) var activityOrder = false
    @Published private(set) var switcherOn = true
    @Published private(set) var switcherHotkey = "cmd-shift-space"
    @Published private(set) var opensAtLogin = false
    @Published var loginProblem: String?

    /// Hooks for the bar, which is drawn with AppKit.
    var onStatus: (([String: Any]) -> Void)?
    var onLost: (() -> Void)?
    var onLook: (() -> Void)?

    private let process = HubProcess()
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var isAsking = false
    private var misses = 0
    private var failedStarts = 0
    private var startedAt = Date.distantPast
    private var hurryUntil = Date.distantPast

    private init() {
        process.onExit = { [weak self] code, seconds in self?.hubStopped(code: code, after: seconds) }
    }

    // MARK: State that views ask about

    var ownsHub: Bool { process.isRunning }
    var isRunning: Bool { phase == .running }
    var onlineCount: Int { bots.filter(\.online).count }
    var isOutdated: Bool {
        isRunning && remote == nil && info.version.compare(Self.firstWithInvites, options: .numeric) == .orderedAscending
    }

    func bot(_ id: String) -> Bot? { bots.first { $0.id == id } }

    // MARK: Finding and watching the hub

    func begin() {
        readPreferences()
        if defaults.bool(forKey: "openAtLogin") { // left by the installer when it replaces version 1.0
            defaults.removeObject(forKey: "openAtLogin")
            try? LoginItem.set(true)
        }
        opensAtLogin = LoginItem.isOn
        schedule()
        refresh()
    }

    func end() {
        timer?.invalidate()
        timer = nil
        process.stop()
    }

    /// Check more often for a while, so that a new bot shows up the moment it connects.
    func hurry(for seconds: TimeInterval = 600) {
        hurryUntil = Date().addingTimeInterval(seconds)
        schedule()
    }

    func relax() {
        hurryUntil = .distantPast
        schedule()
    }

    private func schedule() {
        let fast = phase == .starting || phase == .looking || hurryUntil > Date()
        let interval = fast ? 0.5 : 2.0
        if let t = timer, t.isValid, t.timeInterval == interval { return }
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = interval / 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        guard !isAsking else { return }
        isAsking = true
        BarConfig.shared.reload()
        let asked = remote
        Task { @MainActor in
            if BarConfig.shared.preferHubIfDue() { /* try the preferred address again */ }
            var answer: Result<[String: Any], Error>
            do { answer = .success(try await HubClient.current.object("GET", "/status")) } catch { answer = .failure(error) }
            if case .failure = answer, remote != nil {
                while BarConfig.shared.failoverHub() {
                    do {
                        answer = .success(try await HubClient.current.object("GET", "/status"))
                        break
                    } catch { answer = .failure(error) }
                }
            }
            isAsking = false
            guard asked == remote else { return refresh() } // the person chose another hub in the meantime
            switch answer {
            case .success(let status):
                BarConfig.shared.noteHubAnswered()
                let modern = await HubClient.current.health() != nil
                BarConfig.shared.markHub(modern: modern || remote == nil)
                set(\.hubAdmin, BarConfig.shared.modernHub)
                accept(status)
            case .failure(HubError.notAllowed):
                // Right after a fresh start the key file may be a moment behind, so look twice.
                misses += 1
                if misses > 2 { lose(.refused) }
            case .failure:
                misses += 1
                noAnswer()
            }
            schedule()
        }
    }

    private func accept(_ status: [String: Any]) {
        misses = 0
        failedStarts = Date().timeIntervalSince(startedAt) > 10 ? 0 : failedStarts
        BarConfig.shared.apply(status: status)
        let agents = status["agents"] as? [String: [String: Any]] ?? [:]
        let now = BarConfig.shared.participants.compactMap { p -> Bot? in
            guard let a = agents[p.id] else { return nil }
            if remote == nil, a["role"] as? String == "operator" { return nil }
            return Bot(
                id: p.id, name: p.name, color: p.color, glyph: BarConfig.shared.glyph(p.id),
                online: a["online"] as? Bool ?? false, busy: a["busy"] as? Bool ?? false,
                detail: a["detail"] as? String ?? "", lastSeen: (a["last_seen"] as? String).flatMap(parseISO), onBar: p.showOnBar,
                hasKey: a["has_key"] as? Bool ?? false, signedOnly: a["signed_only"] as? Bool ?? false,
                publicKey: a["public_key"] as? String ?? ""
            )
        }
        set(\.bots, now)
        set(\.info, Self.decode(status["hub"]) ?? HubInfo())
        set(\.asks, Self.decode(status["pairing"]) ?? [])
        set(\.viewers, Self.decode(status["viewers"]) ?? [])
        set(\.phase, .running)
        AvatarStore.shared.sync(agents, client: .current) { [weak self] in
            self?.pictures += 1
            self?.onLook?()
        }
        onStatus?(status)
    }

    /// Publish only real changes, so that windows are not redrawn on every check.
    private func set<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    private static func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value = value, let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? HubClient.decoder.decode(T.self, from: data)
    }

    private func lose(_ next: HubPhase) {
        set(\.phase, next)
        set(\.bots, bots.map { bot in
            var bot = bot
            bot.online = false
            bot.busy = false
            return bot
        })
        onLost?()
    }

    private func noAnswer() {
        if remote != nil {
            if misses > 2 { lose(.lost) }
            return
        }
        switch phase {
        case .off, .failed:
            break
        case .starting:
            if Date().timeIntervalSince(startedAt) > 20 { lose(.failed(L("hub.failed.start"))) }
        case .looking, .running, .lost, .refused:
            // One miss can be a hiccup. At launch there is nothing to wait for.
            if phase != .looking && misses < 2 { return }
            if defaults.bool(forKey: "hubOff") { lose(.off) } else { startHub() }
        }
    }

    // MARK: The hub on this Mac

    func startHub() {
        defaults.set(false, forKey: "hubOff")
        startedAt = Date()
        if process.start() {
            set(\.phase, .starting)
            schedule()
        } else {
            lose(.failed(L("hub.failed.runtime")))
        }
    }

    func tryAgain() {
        failedStarts = 0
        misses = 0
        if remote == nil { startHub() } else { set(\.phase, .looking) }
        refresh()
    }

    func stopHub() {
        defaults.set(true, forKey: "hubOff")
        process.stop()
        lose(.off)
    }

    private func hubStopped(code: Int32, after seconds: TimeInterval) {
        // Code 0 right away means another hub is already here, which is just as good.
        if code == 0 && seconds < 10 { refresh(); return }
        failedStarts = seconds < 10 ? failedStarts + 1 : 0
        if failedStarts >= 3 {
            lose(.failed(L("hub.failed.start")))
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self = self, self.remote == nil, self.phase != .off else { return }
                self.startHub()
            }
        }
    }

    /// Replace a hub that version 1.0 installed as a background item. Bots and messages stay where they are.
    func updateHub() {
        isUpdating = true
        Task { @MainActor in
            defer { isUpdating = false }
            LegacyInstall.remove(LegacyInstall.hub, stopNow: true)
            let old = HubClient.current
            for _ in 0..<20 {
                if await old.health() == nil { startHub(); return }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            lose(.failed(L("hub.outdated.stuck")))
        }
    }

    @MainActor func setNearby(_ on: Bool) async -> String? {
        do {
            let reply = try await HubClient.current.object("POST", "/admin/settings", ["nearby": on])
            if let hub: HubInfo = Self.decode(reply["hub"]) {
                var next = hub
                next.version = info.version
                next.name = info.name
                set(\.info, next)
            }
            return nil
        } catch { return Self.words(for: error) }
    }

    static func words(for error: Error) -> String {
        switch error as? HubError {
        case .refused(let message): return message
        case .tooOld: return L("hub.outdated.note")
        case .notAllowed: return L("hub.refused")
        default: return L("hub.off") + ". " + L("hub.off.note")
        }
    }

    // MARK: A hub on another Mac

    func use(_ hub: RemoteHub?) {
        asking = nil
        BarConfig.shared.use(hub)
        remote = hub
        bots = []
        asks = []
        viewers = []
        info = HubInfo()
        misses = 0
        if hub != nil { process.stop() }
        set(\.phase, .looking)
        schedule()
        refresh()
    }

    /// Ask the owner of another hub for permission. They see the same four digits and click Allow.
    func ask(_ found: FoundHub) {
        Task { @MainActor in
            let client = HubClient(base: found.url, token: "")
            let me = Host.current().localizedName ?? "Mac"
            do {
                let reply = try await client.object("POST", "/pair", ["name": me])
                guard let id = reply["id"] as? String, let secret = reply["secret"] as? String, let digits = reply["digits"] as? String else { return }
                asking = .waiting(hub: found.name, digits: digits)
                while asking == .waiting(hub: found.name, digits: digits) {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    let answer = try await client.object("GET", "/pair/\(id)?secret=\(secret)")
                    if let token = answer["token"] as? String {
                        use(RemoteHub(url: found.url, token: token, name: found.name))
                    } else if answer["state"] as? String == "declined" {
                        asking = .declined(hub: found.name)
                    }
                }
            } catch {
                asking = .declined(hub: found.name)
            }
        }
    }

    func stopAsking() { asking = nil }

    func answer(_ ask: PairingAsk, allow: Bool) {
        asks.removeAll { $0 == ask }
        Task { @MainActor in
            _ = try? await HubClient.current.object("POST", "/admin/pairing", ["id": ask.id, "allow": allow])
            refresh()
        }
    }

    /// For a hub that runs on a server. Returns what went wrong, or nil.
    @MainActor func connect(address: String, key: String) async -> String? {
        var url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        if !url.contains("://") { url = (HubClient.isNearby(url.components(separatedBy: ":")[0]) ? "http://" : "https://") + url }
        let client = HubClient(base: url, token: key.trimmingCharacters(in: .whitespacesAndNewlines))
        guard await client.probe() != nil else { return L("hub.badAddress") }
        guard let status = try? await client.object("GET", "/status") else { return L("hub.badKey") }
        let hub: HubInfo? = Self.decode(status["hub"])
        let name = hub?.name ?? ""
        use(RemoteHub(url: url, token: client.token, name: name.isEmpty ? URL(string: url)?.host ?? url : name))
        return nil
    }

    // MARK: Bots

    private func change(_ work: @escaping (HubClient) async throws -> Void) {
        Task { @MainActor in
            try? await work(.current)
            refresh()
        }
    }

    func rename(_ bot: Bot, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != bot.name else { return }
        BarConfig.shared.setLook(bot.id, ["name": clean])
        refresh()
    }

    func setOnBar(_ bot: Bot, _ on: Bool) {
        BarConfig.shared.setLook(bot.id, ["show_on_bar": on])
        refresh()
    }

    func setLookGlyph(_ bot: Bot, glyph: String, color: String) {
        BarConfig.shared.clearAvatar(bot.id)
        BarConfig.shared.setLook(bot.id, ["glyph": glyph, "color": color])
        pictures += 1
        onLook?()
        refresh()
    }

    func setLookAvatar(_ bot: Bot, file: URL) {
        guard BarConfig.shared.saveAvatar(bot.id, from: file) else { return }
        pictures += 1
        onLook?()
        refresh()
    }

    func resetLook(_ bot: Bot) {
        BarConfig.shared.resetLook(bot.id)
        pictures += 1
        onLook?()
        refresh()
    }

    func moveBot(_ bot: Bot, by delta: Int) {
        BarConfig.shared.moveLook(bot.id, by: delta, among: bots.map(\.id))
        refresh()
    }

    func setSignedOnly(_ bot: Bot, _ on: Bool) {
        change { _ = try await $0.send("POST", "/admin/participants", ["id": bot.id, "signed_only": on]) }
    }

    func generateKey(_ bot: Bot) {
        change {
            let reply = try await $0.object("POST", "/admin/keys", ["id": bot.id])
            if let pem = reply["public_key"] as? String, !pem.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(pem, forType: .string)
            }
        }
    }

    func copyPublicKey(_ bot: Bot) {
        guard !bot.publicKey.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bot.publicKey, forType: .string)
    }

    func remove(_ bot: Bot) {
        bots.removeAll { $0.id == bot.id }
        AppConnector.forget(bot: bot.id)
        change { _ = try await $0.send("DELETE", "/admin/participants/" + bot.id) }
    }

    func remove(_ viewer: Viewer) {
        viewers.removeAll { $0.id == viewer.id }
        change { _ = try await $0.send("DELETE", "/admin/participants/" + viewer.id) }
    }

    // MARK: Preferences

    func readPreferences() {
        loadLangOverride(defaults: defaults)
        set(\.lang, langOverride)
        set(\.theme, DockTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .classic)
        set(\.size, DockSize(rawValue: defaults.string(forKey: "size") ?? "") ?? .medium)
        set(\.names, defaults.object(forKey: "showNames") == nil ? true : defaults.bool(forKey: "showNames"))
        set(\.layout, BarLayout(rawValue: defaults.string(forKey: "layout") ?? "") ?? .automatic)
        set(\.activityOrder, defaults.bool(forKey: "activityOrder"))
        set(\.switcherOn, defaults.object(forKey: "switcherOn") == nil ? true : defaults.bool(forKey: "switcherOn"))
        set(\.switcherHotkey, defaults.string(forKey: "switcherHotkey") ?? "cmd-shift-space")
        dockTheme = theme
        dockSize = size
        showNames = names
    }

    private func prefer(_ key: String, _ value: Any) {
        defaults.set(value, forKey: key)
        readPreferences()
        onLook?()
    }

    func setLang(_ value: AppLang) { prefer("lang", value.rawValue) }
    func setTheme(_ value: DockTheme) { prefer("theme", value.rawValue) }
    func setSize(_ value: DockSize) { prefer("size", value.rawValue) }
    func setNames(_ value: Bool) { prefer("showNames", value) }
    func setLayout(_ value: BarLayout) { prefer("layout", value.rawValue) }
    func setActivityOrder(_ value: Bool) { prefer("activityOrder", value) }
    func setSwitcher(_ value: Bool) { prefer("switcherOn", value) }
    func setSwitcherHotkey(_ value: String) { prefer("switcherHotkey", value) }

    func setPinned(_ bot: Bot, _ on: Bool) {
        BarConfig.shared.setLook(bot.id, ["pinned": on])
        refresh()
    }

    func setGroup(_ bot: Bot, _ group: String) {
        BarConfig.shared.setLook(bot.id, ["group": group])
        refresh()
    }

    func setOpensAtLogin(_ on: Bool) {
        loginProblem = nil
        do { try LoginItem.set(on) } catch { loginProblem = L("login.failed") }
        opensAtLogin = LoginItem.isOn
    }

    // MARK: First launch

    var isFirstLaunch: Bool { !defaults.bool(forKey: "welcomed") }
    func finishWelcome() { defaults.set(true, forKey: "welcomed") }
}
