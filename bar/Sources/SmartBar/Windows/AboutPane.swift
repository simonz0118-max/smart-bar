import SwiftUI

enum AppInfo {
    static let site = URL(string: "https://github.com/simonz0118-max/smart-bar")!
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0" }
}

struct AboutPane: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                VStack(spacing: 4) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 104, height: 104)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    Text(verbatim: "Smart Bar").font(.title.bold())
                    Text(L("about.tagline")).foregroundStyle(.secondary)
                    Text(L("about.version", AppInfo.version)).font(.subheadline).foregroundStyle(.tertiary).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            Section {
                link("about.news", AppInfo.site.appendingPathComponent("releases"))
                link("about.site", AppInfo.site)
                link("about.help", AppInfo.site.appendingPathComponent("issues/new/choose"))
            } footer: {
                Text(L("about.license")).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
    }

    private func link(_ key: String, _ url: URL) -> some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack {
                Text(L(key)).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.forward").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}
