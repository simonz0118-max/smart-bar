import SwiftUI

/// Three short steps: hello, the first bot, done. The hub gets ready by itself in the meantime.
struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var step = 1

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case 1: hello.transition(slide)
                case 2: AddBotView(existing: nil, skip: { go(3) }, finish: { go(3) }).transition(slide)
                default: ready.transition(slide)
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 7) {
                ForEach(1..<4) { i in
                    Capsule()
                        .fill(i == step ? Color.accentColor : Color.primary.opacity(0.15))
                        .frame(width: i == step ? 18 : 6, height: 6)
                }
            }
            .padding(.top, 14)
            .accessibilityElement()
            .accessibilityLabel(L("welcome.step", step, 3))
        }
        .padding(.horizontal, 26)
        .padding(.top, 26)
        .padding(.bottom, 16)
        .frame(width: 520, height: 540)
        .interactiveDismissDisabled()
    }

    private var slide: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity))
    }

    private func go(_ next: Int) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { step = next }
    }

    // MARK: 1

    private var hello: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92).accessibilityHidden(true)
            Text(L("welcome.title")).font(.largeTitle.bold()).padding(.top, 8)
            VStack(alignment: .leading, spacing: 20) {
                feature("eyes", .blue, "welcome.see")
                feature("bubble.left.and.bubble.right.fill", .purple, "welcome.talk")
                feature("lock.fill", .green, "welcome.private")
            }
            .padding(.top, 26)
            .padding(.horizontal, 30)
            Spacer(minLength: 0)
            hub.padding(.bottom, 14)
            big(L("continue")) { go(2) }.disabled(!model.isRunning)
        }
    }

    private func feature(_ symbol: String, _ color: Color, _ key: String) -> some View {
        HStack(spacing: 15) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(color.gradient).frame(width: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(L(key)).font(.headline)
                Text(L(key + ".note")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var hub: some View {
        switch model.phase {
        case .running:
            HStack(spacing: 8) {
                StatusLight(mood: .good)
                Text(L("welcome.ready")).foregroundStyle(.secondary)
            }
            .transition(.opacity)
        case .looking, .starting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("hub.starting")).foregroundStyle(.secondary)
            }
        default:
            HubStatusRow()
        }
    }

    // MARK: 3

    private var ready: some View {
        VStack(spacing: 0) {
            Wallpaper()
                .frame(width: 300, height: 178)
                .overlay(alignment: .trailing) {
                    MiniBar(theme: model.theme, vertical: true, colors: barColors, unit: 15).padding(.trailing, 8)
                }
                .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.18)).frame(height: 10) }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
                .padding(.top, 14)
                .accessibilityHidden(true)
            Text(L("welcome.set")).font(.largeTitle.bold()).padding(.top, 26)
            Text(L("welcome.set.note"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 5)
                .padding(.horizontal, 30)
            RowGroup {
                Toggle(isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin)) {
                    Text(L("login")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .padding(13)
            }
            .frame(maxWidth: 320)
            .padding(.top, 24)
            Spacer(minLength: 0)
            big(L("done")) {
                model.finishWelcome()
                dismiss()
            }
        }
    }

    private var barColors: [Color] {
        let own = model.bots.prefix(4).map { Color(nsColor: parseColor($0.color)) }
        return own.isEmpty ? [Color(nsColor: parseColor("#9EC8FF")), Color(nsColor: parseColor("#FF739E")), Color(nsColor: parseColor("#FF9E38"))] : own
    }

    private func big(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).fontWeight(.semibold).frame(minWidth: 180) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}
