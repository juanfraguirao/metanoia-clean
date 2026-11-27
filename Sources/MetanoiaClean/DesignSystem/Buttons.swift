import SwiftUI

struct PrimaryButton: View {
    enum Style { case solid, gradient }
    enum Size { case regular, large }

    let title: String
    var icon: String? = nil
    var style: Style = .solid
    var size: Size = .regular
    var isDisabled = false
    let action: () -> Void

    private var radius: CGFloat { size == .large ? 18 : 10 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: size == .large ? 18 : 13, weight: .semibold)) }
                Text(title).font(.system(size: size == .large ? 20 : 13, weight: .semibold).width(.condensed))
                    .lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(.white)
            .padding(.horizontal, size == .large ? 38 : 16)
            .padding(.vertical, size == .large ? 16 : 8)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: Theme.purple.opacity(style == .gradient ? 0.45 : 0.25), radius: size == .large ? 24 : 10, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(focusRadius: radius))
        .focusEffectDisabled()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }

    private var fill: AnyShapeStyle {
        switch style {
        case .solid: return AnyShapeStyle(Theme.purple)
        case .gradient: return AnyShapeStyle(Theme.ctaGradient)
        }
    }
}

struct SecondaryButton: View {
    let title: String
    var icon: String? = nil
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(focusRadius: 10))
        .focusEffectDisabled()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }
}
