import SwiftUI

/// Update dialog. `required` = blocking overlay variant (no "Later", has "Quit").
struct UpdateSheet: View {
    @EnvironmentObject private var updates: UpdateManager
    var required = false

    private var busy: Bool {
        switch updates.phase { case .downloading, .installing: return true; default: return false }
    }

    var body: some View {
        if let rel = updates.release {
            GlassCard(padding: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(required ? L("update.required.title") : L("update.title")).mcHeadline(size: 22)
                    HStack(spacing: 8) {
                        Text(AppConfig.version).foregroundStyle(Theme.muted)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.muted)
                        Text(rel.version).foregroundStyle(Theme.gold)
                    }
                    .font(.mcHeadline(16))
                    if required { Text(L("update.required.message")).font(.system(size: 13)).foregroundStyle(Theme.muted) }

                    ScrollView {
                        Text(Self.rendered(rel.notes.isEmpty ? L("update.noNotes") : rel.notes))
                            .font(.system(size: 13)).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 170)
                    .padding(10)
                    .background(Theme.canvas.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    status(rel)
                    buttons(rel)
                }
            }
            .frame(width: 460)
            .padding(required ? 0 : 20)
            .background(required ? Color.clear : Theme.canvas)
            .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private func status(_ rel: UpdateRelease) -> some View {
        switch updates.phase {
        case let .downloading(r, t):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: t > 0 ? min(1, Double(r) / Double(t)) : nil).tint(Theme.purple)
                Text(t > 0 ? L("update.downloading", SizeFormat.string(r), SizeFormat.string(t)) : L("update.downloading.unknown", SizeFormat.string(r)))
                    .font(.mcLabel(10.5)).foregroundStyle(Theme.muted)
            }
        case .installing:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("update.installing")).font(.system(size: 12)).foregroundStyle(Theme.muted) }
        case let .failed(message):
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.gold)
        case .manual:
            Text(L("update.manual")).font(.system(size: 12)).foregroundStyle(Theme.gold)
        case .idle:
            if rel.dmgURL == nil || !UpdateInstaller.canSelfInstall() {
                Text(L("update.viewOnly")).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
    }

    @ViewBuilder private func buttons(_ rel: UpdateRelease) -> some View {
        HStack(spacing: 10) {
            if case .downloading = updates.phase {
                SecondaryButton(title: L("common.cancel")) { updates.cancel() }
            } else {
                let canInstall = rel.dmgURL != nil && UpdateInstaller.canSelfInstall()
                if canInstall && updates.phase != .manual {
                    PrimaryButton(title: L("update.now"), icon: "arrow.down.circle", style: .gradient, isDisabled: busy) { updates.updateNow() }
                }
                if required {
                    SecondaryButton(title: L("update.quit"), isDisabled: busy) { updates.quit() }
                } else {
                    SecondaryButton(title: L("update.later"), isDisabled: busy) { updates.dismiss() }
                }
                SecondaryButton(title: L("update.viewOnGitHub"), icon: "arrow.up.right.square", isDisabled: busy) { updates.viewOnGitHub() }
            }
            Spacer()
        }
    }

    static func rendered(_ markdown: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: opts)) ?? AttributedString(markdown)
    }
}

/// Full-window blocker shown when the update is required.
struct RequiredUpdateOverlay: View {
    var body: some View {
        ZStack {
            Theme.canvas.opacity(0.97).ignoresSafeArea()
            UpdateSheet(required: true)
        }
        .transition(.opacity)
    }
}

/// Settings / About building block.
struct UpdateCheckButton: View {
    @EnvironmentObject private var updates: UpdateManager
    var body: some View {
        SecondaryButton(title: L("update.check"), icon: "arrow.triangle.2.circlepath", isDisabled: updates.isChecking) { updates.checkNow() }
    }
}
