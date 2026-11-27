import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: ResourceImage.icon ?? NSImage())
                .resizable().scaledToFit().frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
            Text(AppConfig.appName).mcHeadline(size: 28)
            Text(L("about.version", AppConfig.versionLabel)).mcLabel()
            Text(L("about.tagline")).font(.system(size: 13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Text(L("about.license")).font(.mcLabel(10.5)).foregroundStyle(Theme.text)

            if let logo = ResourceImage.logo, let url = URL(string: AppConfig.studioURL) {
                Link(destination: url) {
                    VStack(spacing: 6) {
                        Text(L("sidebar.madeBy")).mcLabel(size: 10)
                        Image(nsImage: logo).resizable().scaledToFit().frame(height: 26)
                    }
                }
                .help(L("about.studio"))
                .padding(.top, 6)
            }
            HStack(spacing: 10) {
                if let url = URL(string: AppConfig.repoURL) {
                    Link(destination: url) { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                }
            }
            .font(.system(size: 12)).foregroundStyle(Theme.muted)
            DonateButton(style: .card).frame(maxWidth: 340)
            UpdateCheckButton()
            Text(L("about.copyright")).font(.mcLabel(10)).foregroundStyle(Theme.muted)
            SecondaryButton(title: L("common.done")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(30)
        .frame(width: 400)
        .background(Theme.canvas)
    }
}
