import Combine
import SwiftUI

/// Appears on the Mac that runs the hub when another Mac asks to use it.
final class PairingPrompt {
    static let shared = PairingPrompt()
    private var window: NSWindow?
    private var watch: AnyCancellable?

    func begin() {
        watch = AppModel.shared.$asks.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] asks in
            if let ask = asks.first { self?.show(ask) } else { self?.hide() }
        }
    }

    private func show(_ ask: PairingAsk) {
        hide()
        let w = NSWindow(contentViewController: NSHostingController(rootView: PairingView(ask: ask).environmentObject(AppModel.shared)))
        w.styleMask = [.titled, .fullSizeContentView]
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    private func hide() {
        window?.orderOut(nil)
        window = nil
    }
}

private struct PairingView: View {
    let ask: PairingAsk
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "laptopcomputer.and.arrow.down").font(.system(size: 42)).foregroundStyle(Color.accentColor)
            Text(L("pair.title", ask.name)).font(.headline).padding(.top, 14)
            Text(ask.digits)
                .font(.system(size: 38, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .kerning(6)
                .padding(.vertical, 12)
            Text(L("pair.body")).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { model.answer(ask, allow: false) } label: { Text(L("pair.deny")).frame(maxWidth: .infinity) }
                Button { model.answer(ask, allow: true) } label: { Text(L("pair.allow")).fontWeight(.semibold).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 20)
        .frame(width: 320)
    }
}
