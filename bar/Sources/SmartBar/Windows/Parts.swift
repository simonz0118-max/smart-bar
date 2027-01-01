import CoreImage.CIFilterBuiltins
import SwiftUI

/// The small colored square with a white symbol that System Settings uses.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A light that breathes slowly while things are well.
struct StatusLight: View {
    enum Mood { case good, working, off, bad }
    let mood: Mood
    var size: CGFloat = 9
    @State private var glows = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color {
        switch mood {
        case .good: return .green
        case .working: return .orange
        case .off: return Color(nsColor: .tertiaryLabelColor)
        case .bad: return .red
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background {
                if mood == .good && !reduceMotion {
                    Circle()
                        .fill(color.opacity(glows ? 0 : 0.45))
                        .scaleEffect(glows ? 2.6 : 1)
                        .animation(.easeOut(duration: 2.2).repeatForever(autoreverses: false), value: glows)
                }
            }
            .onAppear { glows = true }
            .accessibilityHidden(true)
    }
}

/// The same face as on the bar: a dark disc with the bot's own letter or picture.
struct BotFace: View {
    let id: String
    let glyph: String
    let color: String
    var picture: NSImage?
    var size: CGFloat = 36
    /// nil hides the presence dot.
    var online: Bool?

    private var dot: CGFloat { max(8, size * 0.26) }

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.13))
            if let image = picture {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill().clipShape(Circle())
            } else {
                Image(nsImage: glyphImage(glyph, color: parseColor(color), side: size))
            }
        }
        .frame(width: size, height: size)
        .mask {
            Rectangle()
                .overlay(alignment: .bottomTrailing) {
                    if online != nil {
                        Circle().frame(width: dot + 4, height: dot + 4).offset(x: 2, y: 2).blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
        }
        .overlay(alignment: .bottomTrailing) {
            if let online = online {
                Circle()
                    .fill(online ? Color.green : Color(nsColor: .tertiaryLabelColor))
                    .frame(width: dot, height: dot)
                    .animation(.easeInOut(duration: 0.3), value: online)
            }
        }
        .accessibilityHidden(true)
    }
}

extension BotFace {
    init(bot: Bot, size: CGFloat = 36) {
        self.init(id: bot.id, glyph: bot.glyph, color: bot.color, picture: AvatarStore.shared.image(bot.id), size: size, online: bot.online)
    }
}

/// A rounded group of rows, for sheets. Settings panes use the system's own grouped form.
struct RowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

func copyText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// A whole row that copies something when clicked, and says so.
struct CopyRow: View {
    let symbol: String
    let title: String
    let note: String
    let text: String?
    @State private var copied = false
    @State private var hovers = false

    var body: some View {
        Button {
            guard let text = text else { return }
            copyText(text)
            flash($copied)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                CopyMark(copied: copied)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(hovers ? 0.05 : 0))
        }
        .buttonStyle(.plain)
        .disabled(text == nil)
        .onHover { hovers = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(copied ? L("copied") : "")
    }
}

struct CopyMark: View {
    let copied: Bool

    var body: some View {
        HStack(spacing: 5) {
            if copied { Text(L("copied")).font(.subheadline).transition(.opacity) }
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(copied ? Color.green : Color.secondary)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: copied)
    }
}

func flash(_ flag: Binding<Bool>) {
    flag.wrappedValue = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { flag.wrappedValue = false }
}

struct QRCode: View {
    let text: String

    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage, let drawn = CIContext().createCGImage(code, from: code.extent) else { return nil }
        return NSImage(cgImage: drawn, size: code.extent.size)
    }

    var body: some View {
        if let image = Self.image(for: text) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(8)
                // Always dark on white, because cameras have trouble with inverted codes.
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
                .accessibilityLabel(L("add.scan"))
        }
    }
}

/// A miniature of the bar, for the theme picker and the last welcome step.
struct MiniBar: View {
    let theme: DockTheme
    var vertical = false
    var colors: [Color] = [Color(nsColor: parseColor("#9EC8FF")), Color(nsColor: parseColor("#FF739E")), Color(nsColor: parseColor("#FF9E38"))]
    var unit: CGFloat = 11

    private var radius: CGFloat {
        switch theme {
        case .linear: return unit * 0.35
        case .nothing: return unit * 0.65
        case .raycast: return unit * 0.75
        default: return unit
        }
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: unit * 0.55)) : AnyLayout(HStackLayout(spacing: unit * 0.55))
        layout {
            ForEach(colors.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: theme.squareAvatars ? unit * 0.28 : unit, style: .continuous)
                    .fill(theme == .nothing ? Color(white: [0.95, 0.7, 0.45][i % 3]) : colors[i])
                    .frame(width: unit, height: unit)
            }
        }
        .padding(vertical ? .vertical : .horizontal, unit * 0.8)
        .padding(vertical ? .horizontal : .vertical, unit * 0.5)
        .background { backdrop }
        .shadow(color: .black.opacity(theme == .island ? 0 : 0.25), radius: unit * 0.3, y: unit * 0.12)
    }

    @ViewBuilder private var backdrop: some View {
        switch theme {
        case .classic:
            shape.fill(Color(white: 0.02)).overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        case .obsidian:
            shape.fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.02)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
        case .liquid:
            shape.fill(.white.opacity(0.45)).overlay(shape.strokeBorder(.white.opacity(0.9), lineWidth: 0.8))
        case .island:
            shape.fill(.black)
        case .raycast:
            shape.fill(LinearGradient(colors: [Color(red: 0.55, green: 0.1, blue: 0.13), Color(red: 0.09, green: 0.05, blue: 0.06)], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(Color(red: 1, green: 0.42, blue: 0.4).opacity(0.7), lineWidth: 0.6))
        case .linear:
            shape.fill(Color(red: 0.06, green: 0.063, blue: 0.067)).overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        case .nothing:
            shape.fill(.black).overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        }
    }
}

/// A soft wallpaper behind the miniatures.
struct Wallpaper: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0.45, green: 0.66, blue: 0.93), Color(red: 0.55, green: 0.5, blue: 0.88), Color(red: 0.93, green: 0.62, blue: 0.66)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}
