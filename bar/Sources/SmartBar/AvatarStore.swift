import Cocoa

/// Pictures of the bots, shared by the bar, the chats, and the settings.
///
/// Kept in the app's own cache. Version 1.0 saved them into the hub's folder, where the hub took each copy for a
/// new picture, so the app downloaded every avatar again every two seconds.
final class AvatarStore {
    static let shared = AvatarStore()

    private var images: [String: NSImage] = [:]
    private var versions: [String: Int] = [:]
    private var loading: Set<String> = []
    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("com.smartbar.bar/avatars", isDirectory: true)
    }()

    private init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "@")
            guard parts.count == 2, let version = Int(parts[1]), let image = NSImage(contentsOf: file) else { continue }
            images[String(parts[0])] = image
            versions[String(parts[0])] = version
        }
    }

    func image(_ id: String) -> NSImage? { BarConfig.shared.localAvatar(id) ?? images[id] }

    /// Download what is new according to a /status answer. `changed` runs on the main thread after each change.
    func sync(_ agents: [String: [String: Any]], client: HubClient, changed: @escaping () -> Void) {
        for (id, agent) in agents {
            guard agent["avatar"] as? Bool == true else {
                if images[id] != nil { forget(id); changed() }
                continue
            }
            let version = agent["avatar_v"] as? Int ?? 0
            if versions[id] == version || loading.contains(id) { continue }
            loading.insert(id)
            Task { @MainActor in
                defer { loading.remove(id) }
                guard let data = try? await client.send("GET", "/avatar/" + id), let image = NSImage(data: data) else { return }
                forget(id)
                images[id] = image
                versions[id] = version
                try? data.write(to: folder.appendingPathComponent("\(id)@\(version).png"))
                changed()
            }
        }
    }

    private func forget(_ id: String) {
        if let old = versions[id] { try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id)@\(old).png")) }
        images[id] = nil
        versions[id] = nil
    }
}
