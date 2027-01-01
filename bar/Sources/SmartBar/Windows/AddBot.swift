import SwiftUI

/// Prepares the invite for the bot that is being added.
final class InviteMaker: ObservableObject {
    enum OneClick: Equatable { case ready, working, restart, waiting, failed(String) }

    @Published var kind: BotKind
    @Published var name = ""
    @Published var elsewhere = false
    @Published private(set) var invite: Invite?
    @Published private(set) var problem: String?
    @Published private(set) var oneClick = OneClick.ready
    private var connected: Invite?
    private var sawOffline = false
    private var task: Task<Void, Never>?
    let existing: Bot?

    init(existing: Bot?) {
        self.existing = existing
        BotKind.refresh()
        sawOffline = existing?.online != true
        let taken = Set(AppModel.shared.bots.map { $0.name.lowercased() })
        let free = BotKind.known.filter { !taken.contains($0.name.lowercased()) }
        kind = existing.map { bot in BotKind.known.first { AppConnector.bot(for: $0) == bot.id } ?? .other }
            ?? free.first(where: \.canConnect) ?? free.first ?? .other
    }

    var wantedName: String { existing?.name ?? (kind.isOther ? name.trimmingCharacters(in: .whitespacesAndNewlines) : kind.name) }

    /// Ask the hub for an invite. An unused invite for the same name is reused, so this can run as often as needed.
    func prepare(after delay: TimeInterval = 0) {
        task?.cancel()
        oneClick = .ready
        if wantedName.isEmpty || (invite != nil && invite?.name != wantedName) { invite = nil }
        guard !wantedName.isEmpty else { return }
        task = Task { @MainActor in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            if Task.isCancelled { return }
            do {
                let made = try await make()
                if Task.isCancelled { return }
                invite = made
                problem = nil
            } catch {
                if !Task.isCancelled { problem = AppModel.words(for: error) }
            }
        }
    }

    private func make() async throws -> Invite {
        if let bot = existing { return try await HubClient.current.invite(existing: bot.id) }
        return try await HubClient.current.invite(name: wantedName, id: Self.latinID(wantedName), color: kind.color, glyph: kind.glyph)
    }

    /// Bots address each other by id, so give names in other scripts a readable one: 小助手 becomes xiao-zhu-shou.
    static func latinID(_ name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false)?.lowercased() ?? ""
        let words = latin.components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").inverted).filter { !$0.isEmpty }
        let id = String(words.joined(separator: "-").drop { !$0.isLetter }.prefix(28))
        return id.hasSuffix("-") ? String(id.dropLast()) : id
    }

    @MainActor func connectApp() async {
        oneClick = .working
        do {
            let already = AppConnector.bot(for: kind).flatMap { AppModel.shared.bot($0) }
            let invite = already == nil ? try await make() : try await HubClient.current.invite(existing: already!.id)
            try AppConnector.connect(kind, as: invite)
            connected = invite
            sawOffline = already?.online != true
            oneClick = .restart
        } catch is AppConnector.Unreadable {
            oneClick = .failed(L("connect.badFile", kind.name))
        } catch {
            oneClick = .failed(AppModel.words(for: error))
        }
    }

    @MainActor func restartApp() async {
        oneClick = .waiting
        await AppConnector.restart(kind)
    }

    /// The bot, once it has really said hello.
    func joined(in bots: [Bot]) -> Bot? {
        let ids = [connected?.id, invite?.id].compactMap { $0 }
        let bot = bots.first { ids.contains($0.id) }
        if bot?.online == false { sawOffline = true }
        return bot?.online == true && sawOffline ? bot : nil
    }

    func celebrate(_ bot: Bot) {
        if AvatarStore.shared.image(bot.id) == nil, !elsewhere, let token = (connected ?? invite)?.token { AppConnector.givePicture(kind, token: token) }
    }
}

struct AddBotSheet: View {
    let existing: Bot?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AddBotView(existing: existing, finish: { dismiss() })
            .padding(.horizontal, 26)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .frame(width: 520, height: 530)
    }
}

struct AddBotView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var maker: InviteMaker
    @State private var joined: Bot?
    @State private var copied = false
    @State private var isOpening = false
    @FocusState private var isNaming: Bool
    private let icons: [String: NSImage]
    private let skip: (() -> Void)?
    private let finish: () -> Void

    /// `skip` adds a "Later" button, for the welcome.
    init(existing: Bot?, skip: (() -> Void)? = nil, finish: @escaping () -> Void) {
        _maker = StateObject(wrappedValue: InviteMaker(existing: existing))
        icons = Dictionary(uniqueKeysWithValues: BotKind.known.compactMap { kind in kind.appIcon.map { (kind.id, $0) } })
        self.skip = skip
        self.finish = finish
    }

    private var place: InvitePlace? {
        guard let invite = maker.invite else { return nil }
        if !maker.elsewhere { return invite.here }
        return invite.public ?? invite.nearby ?? (model.remote == nil ? nil : invite.here)
    }

    var body: some View {
        ZStack {
            if let bot = joined {
                JoinedView(bot: bot, next: skip == nil ? L("done") : L("continue"), another: maker.existing == nil && skip == nil ? { again() } : nil, finish: finish)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                invitation.transition(.opacity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: joined?.id)
        .onAppear { model.hurry(); maker.prepare() }
        .onDisappear { model.relax() }
        .onChange(of: maker.kind) { kind in
            copied = false
            maker.prepare()
            isNaming = kind.isOther
        }
        .onChange(of: maker.name) { _ in maker.prepare(after: 0.35) }
        .onChange(of: model.bots) { bots in
            guard joined == nil, let bot = maker.joined(in: bots) else { return }
            joined = bot
            maker.celebrate(bot)
        }
    }

    private func again() {
        joined = nil
        maker.name = ""
        let taken = Set(model.bots.map { $0.name.lowercased() })
        maker.kind = BotKind.known.first { !taken.contains($0.name.lowercased()) } ?? .other
        maker.prepare()
    }

    // MARK: The invitation

    private var invitation: some View {
        VStack(spacing: 16) {
            Text(maker.existing.map { L("add.again", $0.name) } ?? L("add.title")).font(.title2.bold())
            if maker.existing == nil { kinds }
            if maker.existing == nil && maker.kind.isOther {
                TextField(L("add.name"), text: $maker.name, prompt: Text(L("add.name.hint")))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($isNaming)
                    .frame(maxWidth: 280)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Picker("", selection: $maker.elsewhere) {
                Text(L("add.here")).tag(false)
                Text(L("add.there")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Group {
                if let problem = maker.problem {
                    trouble(problem)
                } else if maker.elsewhere && place == nil && maker.invite != nil {
                    openToNetwork
                } else if maker.elsewhere {
                    elsewhere
                } else {
                    here
                }
            }
            .transition(.opacity)
            Spacer(minLength: 0)
            footer
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: maker.kind)
        .animation(.easeInOut(duration: 0.2), value: maker.elsewhere)
        .animation(.easeInOut(duration: 0.2), value: maker.oneClick)
    }

    private var kinds: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(BotKind.known + [.other]) { kind in
                let chosen = kind == maker.kind
                Button { maker.kind = kind } label: {
                    VStack(spacing: 7) {
                        face(kind)
                            .padding(3.5)
                            .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).opacity(chosen ? 1 : 0) }
                            .scaleEffect(chosen ? 1.04 : 1)
                        Text(kind.isOther ? L("add.other") : kind.name)
                            .font(.subheadline)
                            .fontWeight(chosen ? .semibold : .regular)
                            .foregroundStyle(chosen ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.isOther ? L("add.other") : kind.name)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func face(_ kind: BotKind) -> some View {
        if kind.isOther {
            Circle()
                .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.4, dash: [4, 3.5]))
                .frame(width: 46, height: 46)
                .overlay { Image(systemName: "plus").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary) }
        } else {
            BotFace(id: kind.id, glyph: kind.glyph, color: kind.color, picture: icons[kind.id], size: 46)
        }
    }

    private var here: some View {
        VStack(spacing: 10) {
            if maker.kind.canConnect && model.remote == nil { oneClick }
            RowGroup {
                command(note: L("add.command.note"), isMain: !(maker.kind.canConnect && model.remote == nil))
                otherWays
            }
        }
    }

    @ViewBuilder private var oneClick: some View {
        let name = maker.kind.name
        RowGroup {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    switch maker.oneClick {
                    case .ready, .working:
                        Text(L("add.oneClick", name)).fontWeight(.medium)
                        Text(L("add.oneClick.note")).font(.subheadline).foregroundStyle(.secondary)
                    case .restart, .waiting:
                        Text(L(AppConnector.isOpen(maker.kind) ? "add.restart.note" : "add.open.note", name)).fontWeight(.medium)
                    case .failed(let reason):
                        Text(reason).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                switch maker.oneClick {
                case .working, .waiting: ProgressView().controlSize(.small)
                case .restart:
                    Button(AppConnector.isOpen(maker.kind) ? L("add.restart", name) : L("add.open", name)) { Task { await maker.restartApp() } }
                        .buttonStyle(.borderedProminent)
                case .ready:
                    Button(L("add.connect")) { Task { await maker.connectApp() } }.buttonStyle(.borderedProminent)
                case .failed: EmptyView()
                }
            }
            .controlSize(.large)
            .padding(13)
        }
    }

    private var elsewhere: some View {
        RowGroup {
            HStack(spacing: 16) {
                QRCode(text: place?.url ?? " ")
                    .frame(width: 124, height: 124)
                    .opacity(place == nil ? 0.15 : 1)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("add.scan")).fontWeight(.medium)
                    commandText
                    copyCommand(isMain: true)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            Divider()
            otherWays
        }
    }

    private func command(note: String, isMain: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            commandText
            HStack {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                copyCommand(isMain: isMain)
            }
            Divider().padding(.horizontal, -13).padding(.top, 3).padding(.bottom, -13)
        }
        .padding(13)
    }

    private var commandText: some View {
        Text(place?.command ?? " ")
            .font(.system(size: 12, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            .redacted(reason: place == nil ? .placeholder : [])
            .accessibilityLabel(L("add.command"))
    }

    @ViewBuilder private func copyCommand(isMain: Bool) -> some View {
        let button = Button {
            guard let place = place else { return }
            copyText(place.command)
            flash($copied)
        } label: {
            Label(copied ? L("copied") : L("add.command.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                .fontWeight(.medium)
        }
        .controlSize(.large)
        .disabled(place == nil)
        if isMain { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    @ViewBuilder private var otherWays: some View {
        CopyRow(symbol: "sparkles", title: L("add.ai"), note: L("add.ai.note"), text: place?.instructions)
        Divider().padding(.leading, 48)
        CopyRow(symbol: "curlybraces", title: L("add.mcp"), note: L("add.mcp.note"), text: place?.mcp)
    }

    private var openToNetwork: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi").font(.system(size: 34, weight: .medium)).foregroundStyle(Color.accentColor).padding(.bottom, 4)
            Text(model.info.nearby ? L("add.nearby.none") : L("add.nearby")).font(.headline)
            if !model.info.nearby {
                Text(L("add.nearby.note")).font(.subheadline).foregroundStyle(.secondary)
                Button {
                    isOpening = true
                    Task { @MainActor in
                        _ = await model.setNearby(true)
                        isOpening = false
                        maker.prepare()
                    }
                } label: {
                    Text(L("add.nearby.on")).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isOpening)
                .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, minHeight: 210)
    }

    private func trouble(_ reason: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 28)).foregroundStyle(.orange)
            Text(L("add.failed")).font(.headline)
            Text(reason).font(.subheadline).foregroundStyle(.secondary)
            Button(L("tryAgain")) { maker.prepare() }.padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private var footer: some View {
        HStack(spacing: 9) {
            if let invite = maker.invite, maker.problem == nil {
                ProgressView().controlSize(.small)
                Text(L("add.waiting", invite.name)).foregroundStyle(.secondary)
            }
            Spacer()
            if let skip = skip {
                Button(L("later"), action: skip)
            } else {
                Button(L("done"), action: finish).keyboardShortcut(.cancelAction)
            }
        }
        .controlSize(.large)
        .frame(minHeight: 30)
    }
}

/// The reward: the bot with its green light on.
private struct JoinedView: View {
    let bot: Bot
    let next: String
    let another: (() -> Void)?
    let finish: () -> Void
    @State private var lit = false
    @State private var rings = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                ForEach(0..<2) { i in
                    Circle()
                        .stroke(Color.green.opacity(rings ? 0 : 0.5), lineWidth: 2)
                        .frame(width: 92, height: 92)
                        .scaleEffect(rings ? 1.7 + CGFloat(i) * 0.35 : 1)
                        .animation(.easeOut(duration: 1.3).delay(Double(i) * 0.18), value: rings)
                }
                BotFace(id: bot.id, glyph: bot.glyph, color: bot.color, picture: AvatarStore.shared.image(bot.id), size: 92, online: lit)
            }
            Text(L("add.joined", bot.name)).font(.title2.bold()).padding(.top, 22)
            Text(L("add.joined.note")).foregroundStyle(.secondary).padding(.top, 4)
            Spacer()
            HStack {
                if let another = another { Button(L("add.another"), action: another) }
                Button(action: finish) { Text(next).fontWeight(.semibold).frame(minWidth: 90) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.5).delay(0.15)) { lit = true }
            if !reduceMotion { rings = true }
        }
    }
}
