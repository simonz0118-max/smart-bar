import SwiftUI
import UniformTypeIdentifiers

struct BotsPane: View {
    @EnvironmentObject private var model: AppModel
    @State private var renaming: Bot?
    @State private var newName = ""
    @State private var removing: Bot?

    var body: some View {
        Group {
            if model.bots.isEmpty { empty } else { list }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.bots.map(\.id))
        .alert(L("bots.rename.title"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { bot in
            TextField(L("add.name"), text: $newName)
            Button(L("save")) { model.rename(bot, to: newName) }
            Button(L("cancel"), role: .cancel) {}
        }
        .alert(removing.map { L("bots.remove.title", $0.name) } ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { bot in
            Button(L("bots.remove.confirm"), role: .destructive) { model.remove(bot) }
            Button(L("cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("bots.remove.body"))
        }
    }

    private var list: some View {
        Form {
            Section {
                ForEach(model.bots) { bot in
                    BotRow(bot: bot, rename: { newName = bot.name; renaming = bot }, remove: { removing = bot })
                }
            } header: {
                HStack {
                    Text(L("bots.online", model.onlineCount, model.bots.count))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Spacer()
                    AddBotButton()
                }
                .padding(.bottom, 6)
            }
        }
        .formStyle(.grouped)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            EmptyBar()
            Text(L("bots.empty")).font(.title2.bold()).padding(.top, 22)
            Text(L("bots.empty.note")).foregroundStyle(.secondary).padding(.top, 5)
            AddBotButton().padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AddBotButton: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            if model.isRunning && model.hubAdmin && !model.isOutdated { model.sheet = .addBot } else { model.pane = .hub }
        } label: {
            Label(L("bots.add"), systemImage: "plus").fontWeight(.semibold).padding(.horizontal, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut("n")
        .disabled(!model.hubAdmin)
        .help(model.hubAdmin ? L("bots.add") : L("bots.limited"))
    }
}

/// The bar with one free place, as it looks before the first bot joins.
private struct EmptyBar: View {
    var body: some View {
        Circle()
            .strokeBorder(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3.5]))
            .frame(width: 40, height: 40)
            .overlay { Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.85)) }
            .padding(.horizontal, 14)
            .padding(.vertical, 22)
            .background(Color(white: 0.02), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .accessibilityHidden(true)
    }
}

private struct BotRow: View {
    @EnvironmentObject private var model: AppModel
    let bot: Bot
    let rename: () -> Void
    let remove: () -> Void

    private var state: String {
        if bot.online {
            let now = bot.busy ? L("busy") : L("online")
            return bot.detail.isEmpty ? now : now + " · " + bot.detail
        }
        guard let seen = bot.lastSeen else { return L("bots.never") }
        let f = RelativeDateTimeFormatter()
        f.locale = resolvedLocale()
        return L("offline") + " · " + L("bots.seen", f.localizedString(for: min(seen, Date()), relativeTo: Date()))
    }

    @State private var draft = ""
    @State private var pickingLook = false
    @State private var glyph = ""
    @State private var color = Color.orange

    var body: some View {
        HStack(spacing: 12) {
            Button { pickingLook = true } label: { BotFace(bot: bot) }
                .buttonStyle(.plain)
                .help(L("bots.look.image"))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    TextField(L("add.name"), text: $draft)
                        .textFieldStyle(.plain)
                        .fontWeight(.medium)
                        .accessibilityLabel(L("bots.rename"))
                        .onSubmit { model.rename(bot, to: draft) }
                    if bot.hasKey {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                            .help(L("bots.key.badge"))
                            .accessibilityLabel(L("bots.key.badge"))
                    }
                }
                Text(state)
                    .font(.subheadline)
                    .foregroundStyle(bot.busy ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer()
            Toggle(L("bots.show"), isOn: Binding(get: { bot.onBar }, set: { model.setOnBar(bot, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .help(L("bots.show"))
            Menu {
                Button(L("bots.chats")) { ChatOpener.open(bot.id) }.disabled(!bot.onBar)
                Button(L("bots.pin")) { model.setPinned(bot, !BarConfig.shared.pinned(bot.id)) }
                Menu(L("bots.group")) {
                    Button(L("bots.group.none")) { model.setGroup(bot, "") }
                    ForEach(BarConfig.shared.groupNames(), id: \.self) { name in
                        Button(name) { model.setGroup(bot, name) }
                    }
                }
                Button(L("bots.look.up")) { model.moveBot(bot, by: -1) }
                Button(L("bots.look.down")) { model.moveBot(bot, by: 1) }
                Button(L("bots.look.reset")) { model.resetLook(bot) }
                if model.hubAdmin {
                    Divider()
                    Button(L("bots.reconnect")) { model.sheet = .reconnect(bot) }
                    Divider()
                    if bot.hasKey {
                        Button(L("bots.key.copy")) { model.copyPublicKey(bot) }
                    } else {
                        Button(L("bots.key.generate")) { model.generateKey(bot) }
                    }
                    Toggle(L("bots.key.require"), isOn: Binding(get: { bot.signedOnly }, set: { model.setSignedOnly(bot, $0) }))
                    Divider()
                    Button(L("bots.remove"), role: .destructive, action: remove)
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16)).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("bots.actions", bot.name))
        }
        .padding(.vertical, 4)
        .onAppear { draft = bot.name; glyph = bot.glyph; color = Color(nsColor: parseColor(bot.color)) }
        .onChange(of: bot.name) { draft = $0 }
        .popover(isPresented: $pickingLook) {
            VStack(alignment: .leading, spacing: 12) {
                Button(L("bots.look.image")) { pickImage() }
                TextField(L("bots.look.glyph"), text: $glyph)
                ColorPicker(L("bots.look.color"), selection: $color, supportsOpacity: false)
                Button(L("save")) {
                    model.setLookGlyph(bot, glyph: glyph, color: hex(color))
                    pickingLook = false
                }
                Button(L("bots.look.reset")) { model.resetLook(bot); pickingLook = false }
            }
            .padding(16)
            .frame(width: 240)
        }
        .animation(.easeInOut(duration: 0.25), value: bot)
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setLookAvatar(bot, file: url)
        pickingLook = false
    }

    private func hex(_ color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .orange
        return String(format: "#%02X%02X%02X", Int(ns.redComponent * 255), Int(ns.greenComponent * 255), Int(ns.blueComponent * 255))
    }
}
