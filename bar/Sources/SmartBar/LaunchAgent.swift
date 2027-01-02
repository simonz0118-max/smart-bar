import Foundation

/// A LaunchAgent with KeepAlive true starts the app again as soon as it quits.
/// KeepAlive SuccessfulExit false restarts it only after a crash. A normal Quit exits 0 and stays quit.
enum LaunchAgent {
    static var folder: String { NSHomeDirectory() + "/Library/LaunchAgents" }

    /// Rewrite any LaunchAgent that starts this app so Quit is not undone by KeepAlive.
    static func allowQuitToStick() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
            let path = folder + "/" + name
            guard var plist = NSDictionary(contentsOfFile: path) as? [String: Any], startsThisApp(plist) else { continue }
            if let keep = plist["KeepAlive"] as? Bool, keep {
                plist["KeepAlive"] = ["SuccessfulExit": false]
                (plist as NSDictionary).write(toFile: path, atomically: true)
            }
        }
    }

    static func startsThisApp(_ plist: [String: Any]) -> Bool {
        let args = (plist["ProgramArguments"] as? [String]) ?? []
        let program = (plist["Program"] as? String) ?? ""
        let blob = ([program] + args).joined(separator: " ")
        return blob.contains("SmartBar") || blob.contains("com.smartbar.bar")
    }
}
