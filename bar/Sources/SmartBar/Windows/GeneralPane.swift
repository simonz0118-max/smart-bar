import SwiftUI

struct GeneralPane: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker(L("language"), selection: Binding(get: { model.lang }, set: model.setLang)) {
                    Text(L("language.system")).tag(AppLang.system)
                    Divider()
                    // Always in their own language, so that everyone finds theirs.
                    Text(verbatim: "English").tag(AppLang.en)
                    Text(verbatim: "简体中文").tag(AppLang.zh)
                    Text(verbatim: "Français").tag(AppLang.fr)
                }
                Toggle(L("login"), isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
                if let problem = model.loginProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Section(L("theme")) {
                ThemePicker()
                    .padding(.vertical, 4)
            }
            Section {
                Picker(L("size"), selection: Binding(get: { model.size }, set: model.setSize)) {
                    ForEach(DockSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(L("showNames"), isOn: Binding(get: { model.names }, set: model.setNames))
            }
            Section(L("layout")) {
                Picker(L("layout"), selection: Binding(get: { model.layout }, set: model.setLayout)) {
                    ForEach(BarLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(L("layout.note")).font(.subheadline).foregroundStyle(.secondary)
                Toggle(L("layout.activity"), isOn: Binding(get: { model.activityOrder }, set: model.setActivityOrder))
                Toggle(L("switcher"), isOn: Binding(get: { model.switcherOn }, set: model.setSwitcher))
                if model.switcherOn {
                    Picker(L("switcher.hotkey"), selection: Binding(get: { model.switcherHotkey }, set: model.setSwitcherHotkey)) {
                        Text("⌘⇧Space").tag("cmd-shift-space")
                        Text("⌘⇧K").tag("cmd-shift-k")
                        Text("⌘⌥Space").tag("cmd-option-space")
                    }
                    Text(L("switcher.note")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Miniatures to choose from, like the appearance choices in System Settings.
private struct ThemePicker: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            ForEach(DockTheme.allCases, id: \.self) { theme in
                let chosen = theme == model.theme
                Button { model.setTheme(theme) } label: {
                    VStack(spacing: 6) {
                        Wallpaper()
                            .frame(height: 54)
                            .overlay { MiniBar(theme: theme) }
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                                    .opacity(chosen ? 1 : 0)
                            }
                        Text(theme.title)
                            .font(.subheadline)
                            .fontWeight(chosen ? .semibold : .regular)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.theme)
    }
}
