import Foundation
import Network
import SystemConfiguration

struct FoundHub: Identifiable, Equatable {
    let name: String
    let url: String
    var id: String { name }
}

/// Finds hubs on other Macs with Bonjour.
final class HubBrowser: NSObject, ObservableObject, NetServiceDelegate {
    static let service = "_smartbar._tcp"

    @Published private(set) var hubs: [FoundHub] = []
    @Published private(set) var isLooking = false
    @Published private(set) var isDenied = false

    private var browser: NWBrowser?
    private var resolving: [String: NetService] = [:]

    /// Since macOS 15 the first search makes the system ask for permission. That question should follow a click,
    /// so until then Smart Bar only searches by itself on versions that do not ask.
    static var canLookQuietly: Bool {
        if #available(macOS 15, *) { return UserDefaults.standard.bool(forKey: "lanSearchAllowed") }
        return true
    }

    func start() {
        guard browser == nil else { return }
        isLooking = true
        let b = NWBrowser(for: .bonjour(type: Self.service, domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let error), .failed(let error):
                if case .dns(let code) = error, code == -65570 { self?.isDenied = true } // kDNSServiceErr_PolicyDenied
            case .ready:
                self?.isDenied = false
            default: break
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self else { return }
            if !results.isEmpty { UserDefaults.standard.set(true, forKey: "lanSearchAllowed") }
            let names = results.compactMap { result -> String? in
                if case .service(let name, _, _, _) = result.endpoint { return name }
                return nil
            }
            self.hubs.removeAll { !names.contains($0.name) }
            for name in names where self.resolving[name] == nil { self.resolve(name) }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolving.values.forEach { $0.stop() }
        resolving = [:]
        isLooking = false
    }

    private func resolve(_ name: String) {
        let service = NetService(domain: "local.", type: Self.service + ".", name: name)
        service.delegate = self
        resolving[name] = service
        service.resolve(withTimeout: 8)
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        // This Mac's own hub is announced as well.
        let own = (SCDynamicStoreCopyLocalHostName(nil) as String? ?? "").lowercased() + ".local."
        guard let host = service.hostName, host.lowercased() != own else { return }
        let clean = host.hasSuffix(".") ? String(host.dropLast()) : host
        let found = FoundHub(name: service.name, url: "http://\(clean.lowercased()):\(service.port)")
        hubs.removeAll { $0.name == found.name }
        hubs = (hubs + [found]).sorted { $0.name < $1.name }
    }

    func netService(_ service: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolving[service.name] = nil
    }
}
