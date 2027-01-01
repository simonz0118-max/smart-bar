import Foundation
import ServiceManagement

/// Runs the hub that comes with the app. It stops together with the app, so nothing is left behind.
final class HubProcess {
    struct Runtime {
        let python: String
        let source: String
    }

    private var process: Process?
    private var lifeline: Pipe?
    /// Called on the main thread when the hub stops without being asked to: exit code, seconds it ran.
    var onExit: ((Int32, TimeInterval) -> Void)?

    var isRunning: Bool { process?.isRunning ?? false }

    /// The app carries its own Python and hub. A copy built from source may use the Python that is installed.
    static func runtime() -> Runtime? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let resources = Bundle.main.resourcePath ?? ""
        let sources = [env["SMARTBAR_HUB_SOURCE"], resources + "/hub"].compactMap { $0 }
        guard let source = sources.first(where: { fm.fileExists(atPath: $0 + "/smartbar/server.py") }) else { return nil }
        // /usr/bin/python3 is only a placeholder that asks to install developer tools, so it is not in this list.
        let pythons = [
            env["SMARTBAR_PYTHON"], resources + "/python/bin/python3",
            "/opt/homebrew/bin/python3", "/usr/local/bin/python3",
            "/Library/Developer/CommandLineTools/usr/bin/python3",
        ].compactMap { $0 }
        guard let python = pythons.first(where: { fm.isExecutableFile(atPath: $0) }) else { return nil }
        return Runtime(python: python, source: source)
    }

    static var logPath: String { NSHomeDirectory() + "/Library/Logs/Smart Bar/hub.log" }

    private static func openLog() -> FileHandle {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (logPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let size = (try? fm.attributesOfItem(atPath: logPath)[.size] as? Int) ?? 0
        if size > 1_000_000 || !fm.fileExists(atPath: logPath) { fm.createFile(atPath: logPath, contents: nil) }
        guard let log = FileHandle(forWritingAtPath: logPath) else { return .nullDevice }
        log.seekToEndOfFile()
        return log
    }

    func start() -> Bool {
        if isRunning { return true }
        guard let runtime = Self.runtime() else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: runtime.python)
        p.arguments = ["-m", "smartbar", "serve", "--managed"]
        var env = ProcessInfo.processInfo.environment
        for key in ["PYTHONHOME", "PYTHONSTARTUP", "__PYVENV_LAUNCHER__"] { env[key] = nil }
        env["PYTHONPATH"] = runtime.source
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1" // writing into the app would break its signature
        env["SMARTBAR_HOME"] = BarConfig.shared.home
        env["SMARTBAR_TZ"] = TimeZone.current.identifier
        p.environment = env
        // The hub stops when this pipe closes. That happens even if the app crashes.
        let pipe = Pipe()
        p.standardInput = pipe
        let log = Self.openLog()
        p.standardOutput = log
        p.standardError = log
        let began = Date()
        p.terminationHandler = { [weak self] done in
            DispatchQueue.main.async {
                guard let self = self, self.process === done else { return }
                self.process = nil
                self.lifeline = nil
                self.onExit?(done.terminationStatus, Date().timeIntervalSince(began))
            }
        }
        do { try p.run() } catch { return false }
        process = p
        lifeline = pipe
        return true
    }

    func stop() {
        guard let p = process else { return }
        process = nil
        try? lifeline?.fileHandleForWriting.close()
        lifeline = nil
        if p.isRunning { p.terminate() }
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }
}

/// What version 1.0 installed as background items. The app now does both jobs itself.
enum LegacyInstall {
    static func plist(_ label: String) -> String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static let hub = "com.smartbar.hub"
    static let bar = "com.smartbar.bar"

    static func exists(_ label: String) -> Bool { FileManager.default.fileExists(atPath: plist(label)) }

    static func remove(_ label: String, stopNow: Bool) {
        if stopNow {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootout", "gui/\(getuid())/\(label)"]
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
        try? FileManager.default.removeItem(atPath: plist(label))
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled || LegacyInstall.exists(LegacyInstall.bar) }

    static func set(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
        // Stopping the old background item now would also stop this app if it was started by it.
        LegacyInstall.remove(LegacyInstall.bar, stopNow: false)
    }
}
