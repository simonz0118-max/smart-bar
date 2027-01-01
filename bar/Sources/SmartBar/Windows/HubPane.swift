import SwiftUI

struct HubPane: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var browser = HubBrowser()
    @State private var isSwitching = false
    @State private var nearbyProblem: String?

    var body: some View {
        Form {
            Section { HubStatusRow() }
            if model.isRunning && model.remote == nil && !model.isOutdated {
                Section { nearby }
            }
            if model.remote == nil && !model.viewers.isEmpty {
                Section(L("hub.viewers")) {
                    ForEach(model.viewers) { viewer in
                        HStack {
                            Label(viewer.name, systemImage: "laptopcomputer")
                            Spacer()
                            Button(L("bots.remove.confirm")) { model.remove(viewer) }
                        }
                    }
                }
            }
            Section { others }
            Section {
                if model.isRunning {
                    Button { Dashboard.open() } label: {
                        HStack {
                            Text(L("menu.dashboard")).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.forward").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                AdvancedHub()
            }
        }
        .formStyle(.grouped)
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: model.phase)
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: browser.hubs)
        .onAppear { if model.remote == nil && HubBrowser.canLookQuietly { browser.start() } }
        .onDisappear { browser.stop(); model.stopAsking() }
    }

    // MARK: Nearby devices

    @ViewBuilder private var nearby: some View {
        Toggle(isOn: Binding(get: { model.info.nearby }, set: switchNearby)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("hub.nearby"))
                Text(model.info.nearbyLocked ? L("hub.nearby.locked") : L("hub.nearby.note")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .disabled(isSwitching || model.info.nearbyLocked)
        if model.info.nearby && model.info.bonjour == "denied" {
            HStack {
                Label(L("hub.nearby.denied"), systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button(L("hub.privacy")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                }
            }
        }
        if let problem = nearbyProblem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func switchNearby(_ on: Bool) {
        isSwitching = true
        Task { @MainActor in
            nearbyProblem = await model.setNearby(on)
            isSwitching = false
        }
    }

    // MARK: Hubs on other Macs

    @ViewBuilder private var others: some View {
        if let remote = model.remote {
            HStack {
                Label(L("hub.there", remote.name), systemImage: "desktopcomputer")
                Spacer()
                Button(L("hub.leave")) { model.use(nil) }
            }
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("hub.others"))
                    Text(browser.isDenied ? L("hub.nearby.denied") : L("hub.others.note")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if browser.isLooking {
                    ProgressView().controlSize(.small).accessibilityLabel(L("hub.finding"))
                } else {
                    Button(L("hub.find")) { browser.start() }
                }
            }
            ForEach(browser.hubs) { hub in
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hub.name)
                            if let note = note(for: hub) { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    } icon: {
                        Image(systemName: "desktopcomputer")
                    }
                    Spacer()
                    if case .waiting(hub.name, _)? = model.asking {
                        ProgressView().controlSize(.small)
                        Button(L("cancel")) { model.stopAsking() }
                    } else {
                        Button(L("hub.use")) { model.ask(hub) }
                    }
                }
            }
        }
    }

    private func note(for hub: FoundHub) -> String? {
        switch model.asking {
        case .waiting(hub.name, let digits)?: return L("hub.asking", hub.name, digits)
        case .declined(hub.name)?: return L("hub.declined", hub.name)
        default: return nil
        }
    }
}

/// What the hub is doing, in one sentence, with the one button that helps.
struct HubStatusRow: View {
    @EnvironmentObject private var model: AppModel

    private var title: String {
        if model.isOutdated { return L("hub.outdated") }
        switch model.phase {
        case .looking: return L("hub.looking")
        case .starting: return L("hub.starting")
        case .running: return L("hub.running")
        case .off: return L("hub.off")
        case .failed: return L("hub.failed")
        case .lost: return L("hub.lost", model.remote?.name ?? "Hub")
        case .refused: return L("hub.refused")
        }
    }

    private var note: String {
        if model.isOutdated { return L("hub.outdated.note") }
        switch model.phase {
        case .looking, .starting: return L("hub.what")
        case .running:
            let place = model.remote.map { L("hub.there", $0.name) } ?? L("hub.here")
            let count = model.bots.count
            return place + " · " + (count == 0 ? L("hub.bots.none") : count == 1 ? L("hub.bots.one") : L("hub.bots.many", count))
        case .off: return L("hub.off.note")
        case .failed(let reason): return reason
        case .lost: return L("hub.lost.note")
        case .refused: return L("hub.refused.note")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                IconTile(symbol: Pane.hub.symbol, color: Pane.hub.color, size: 46)
                    .saturation(model.phase.mood == .off ? 0 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        StatusLight(mood: model.isOutdated ? .working : model.phase.mood)
                        Text(title).font(.headline)
                    }
                    Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if model.isRunning && model.ownsHub {
                    Menu {
                        Button(L("hub.stop")) { model.stopHub() }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 16)).foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("bots.actions", "Hub"))
                } else if model.phase.mood == .working || model.isUpdating {
                    ProgressView().controlSize(.small)
                }
            }
            actions
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var actions: some View {
        if model.isOutdated {
            big(L("hub.update")) { model.updateHub() }.disabled(model.isUpdating)
        } else {
            switch model.phase {
            case .off: big(L("hub.start")) { model.startHub() }
            case .failed: big(L("tryAgain")) { model.tryAgain() }
            case .lost, .refused:
                HStack {
                    big(L("tryAgain")) { model.tryAgain() }
                    if model.remote != nil { Button(L("hub.leave")) { model.use(nil) }.controlSize(.large) }
                }
            default: EmptyView()
            }
        }
    }

    private func big(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).fontWeight(.semibold).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}

/// For a hub on a server. Nobody needs this for everyday use, so it stays folded.
private struct AdvancedHub: View {
    @EnvironmentObject private var model: AppModel
    @State private var isOpen = false
    @State private var address = ""
    @State private var key = ""
    @State private var problem: String?
    @State private var isTrying = false

    var body: some View {
        DisclosureGroup(L("hub.advanced"), isExpanded: $isOpen) {
            LabeledContent(L("hub.address")) {
                Text(BarConfig.shared.hubURL).textSelection(.enabled).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("hub.byAddress"))
                TextField(L("hub.address"), text: $address, prompt: Text(verbatim: "https://"))
                SecureField(L("hub.key"), text: $key)
                HStack {
                    if let problem = problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
                    Spacer()
                    if isTrying { ProgressView().controlSize(.small) }
                    Button(L("hub.connect")) {
                        isTrying = true
                        Task { @MainActor in
                            problem = await model.connect(address: address, key: key)
                            isTrying = false
                            if problem == nil { address = ""; key = ""; isOpen = false }
                        }
                    }
                    .disabled(address.isEmpty || key.isEmpty || isTrying)
                }
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            Button(L("hub.files")) { NSWorkspace.shared.open(URL(fileURLWithPath: BarConfig.shared.home)) }
        }
    }
}

enum Dashboard {
    /// Opens the web page already signed in.
    static func open() {
        let config = BarConfig.shared
        var page = URLComponents(string: config.hubURL + "/")
        page?.queryItems = [URLQueryItem(name: "token", value: config.token), URLQueryItem(name: "lang", value: resolvedLang())]
        if let url = page?.url { NSWorkspace.shared.open(url) }
    }
}
