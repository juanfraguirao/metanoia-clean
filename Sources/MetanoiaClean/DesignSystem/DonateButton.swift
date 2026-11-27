import SwiftUI

/// Visible "support the project" call to action. Hidden when `AppConfig.donateURL` is nil.
/// - `.card`: gold-bordered card with title + reason (sidebar, results, About).
/// - `.compact`: one-line link (menu bar panel).
struct DonateButton: View {
    enum Style { case card, compact }
    var style: Style = .card
    @State private var hovering = false
    @State private var beats = 0

    var body: some View {
        if let d = AppConfig.donateURL, let url = URL(string: d) {
            Link(destination: url) {
                switch style {
                case .card: card
                case .compact: compact
                }
            }
            .buttonStyle(PressableButtonStyle())
            .onHover { hovering = $0; if $0 { beats += 1 } }
            .help(L("donate.reason"))
            .accessibilityLabel(L("donate.title"))
            .accessibilityHint(L("donate.reason"))
        }
    }

    private var card: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "heart.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.gold)
                .mcBeat(trigger: beats)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("donate.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(L("donate.reason"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.gold.opacity(hovering ? 0.16 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.gold.opacity(hovering ? 0.7 : 0.45), lineWidth: 1)
        )
        .animation(.mcOut(0.16), value: hovering)
        .contentShape(Rectangle())
    }

    private var compact: some View {
        HStack(spacing: 6) {
            Image(systemName: "heart.fill").foregroundStyle(Theme.gold).mcBeat(trigger: beats)
            Text(L("donate.short")).foregroundStyle(Theme.text)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.vertical, 6).padding(.horizontal, 10)
        .background(Capsule().fill(Theme.gold.opacity(hovering ? 0.18 : 0.10)))
        .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.45), lineWidth: 1))
        .animation(.mcOut(0.16), value: hovering)
    }
}
