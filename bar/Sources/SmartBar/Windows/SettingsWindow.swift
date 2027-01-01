import Combine
import SwiftUI

/// The one window of the app. The bar itself is a separate panel.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var watch: AnyCancellable?

    func show(_ pane: Pane? = nil, sheet: Sheet? = nil) {
        let model = AppModel.shared
        if let pane = pane { model.pane = pane }
        let w = window ?? make()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        if let sheet = sheet {
            // A sheet can only slide out of a window that is already there.
            DispatchQueue.main.async { model.sheet = sheet }
        }
    }

    private func make() -> NSWindow {
        let model = AppModel.shared
        let host = NSHostingController(rootView: SettingsView().environmentObject(model))
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.toolbarStyle = .unified
        if #available(macOS 14, *) { host.sceneBridgingOptions = [.toolbars] }
        // The title names the open pane, as in System Settings.
        watch = model.$pane.combineLatest(model.$lang).receive(on: DispatchQueue.main).sink { [weak w] pane, _ in w?.title = pane.title }
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        w.setContentSize(NSSize(width: 740, height: 560))
        w.contentMinSize = NSSize(width: 740, height: 440)
        w.contentMaxSize = NSSize(width: 740, height: 2000)
        w.delegate = self
        w.center()
        w.setFrameAutosaveName("settings")
        return w
    }

    func windowWillClose(_ notification: Notification) {
        AppModel.shared.sheet = nil
        AppModel.shared.relax()
    }

    /// A sheet that cannot be dismissed would otherwise hold a normal Quit.
    func closeForQuit() {
        AppModel.shared.sheet = nil
        window?.close()
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .withoutSidebarToggle()
                .navigationSplitViewColumnWidth(212)
        } detail: {
            detail
                .toolbar { EmptyToolbar() }
                .id(model.pane)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.18), value: model.pane)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .welcome: WelcomeView()
            case .addBot: AddBotSheet(existing: nil)
            case .reconnect(let bot): AddBotSheet(existing: bot)
            }
        }
        .frame(minWidth: 740, maxWidth: 740)
    }

    private var sidebar: some View {
        List(selection: Binding(get: { model.pane }, set: { if let pane = $0 { model.pane = pane } })) {
            ForEach(Pane.allCases) { pane in
                HStack(spacing: 9) {
                    IconTile(symbol: pane.symbol, color: pane.color)
                    Text(pane.title)
                    Spacer(minLength: 0)
                    badge(for: pane)
                }
                .padding(.vertical, 2)
                .tag(pane)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder private func badge(for pane: Pane) -> some View {
        switch pane {
        case .hub:
            StatusLight(mood: model.phase.mood, size: 8)
                .padding(2)
                .background(.white.opacity(model.pane == .hub ? 0.95 : 0), in: Circle()) // the light stays green on a blue row
                .padding(.trailing, 2)
        case .bots where !model.bots.isEmpty:
            Text("\(model.bots.count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().padding(.trailing, 2)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.pane {
        case .general: GeneralPane()
        case .hub: HubPane()
        case .bots: BotsPane()
        case .about: AboutPane()
        }
    }
}

extension Pane {
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .hub: return "point.3.connected.trianglepath.dotted"
        case .bots: return "bubble.left.and.bubble.right.fill"
        case .about: return "info"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .hub: return .blue
        case .bots: return .purple
        case .about: return .orange
        }
    }
}

extension HubPhase {
    var mood: StatusLight.Mood {
        switch self {
        case .running: return .good
        case .looking, .starting: return .working
        case .off: return .off
        case .failed, .lost, .refused: return .bad
        }
    }
}

/// With a toolbar, even an empty one, the title stands next to the sidebar instead of above it.
private struct EmptyToolbar: ToolbarContent {
    private var nothing: some View { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }

    var body: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            ToolbarItem { nothing }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem { nothing }
        }
        #else
        ToolbarItem { nothing }
        #endif
    }
}

private extension View {
    @ViewBuilder func withoutSidebarToggle() -> some View {
        if #available(macOS 14, *) { toolbar(removing: .sidebarToggle) } else { self }
    }
}
