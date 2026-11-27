import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Studio Metanoia identity (dark only).
enum Theme {
    static let canvas = Color(hex: 0x101010)
    static let surface = Color(hex: 0x080808)
    static let text = Color(hex: 0xF3F3F3)
    static let muted = Color(hex: 0x9C9C9C)
    static let line = Color(hex: 0x212121)
    static let line2 = Color(hex: 0x474747)
    /// Borders of interactive controls (checkboxes): >= 3:1 against the canvas (WCAG 1.4.11).
    static let controlBorder = Color(hex: 0x7A7A7A)
    static let purple = Color(hex: 0x8705FE)
    static let gold = Color(hex: 0xE0A83A)
    /// Tiny success accents only.
    static let green = Color(hex: 0x98FF38)

    static let gradient = LinearGradient(colors: [gold, purple], startPoint: .leading, endPoint: .trailing)
    /// Gradient for filled CTAs with white text: darker gold stop keeps the label readable (>= 4.5:1).
    static let ctaGradient = LinearGradient(colors: [Color(hex: 0xA06C12), purple], startPoint: .leading, endPoint: .trailing)
    static let cornerRadius: CGFloat = 14
}

// MARK: - Typography

extension Font {
    /// Condensed, semibold headline.
    static func mcHeadline(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold).width(.condensed)
    }
    /// Never smaller than 10 pt.
    static func mcLabel(_ size: CGFloat = 10.5, weight: Font.Weight = .medium) -> Font {
        .system(size: max(size, 10), weight: weight, design: .monospaced)
    }
}

private struct LabelStyleModifier: ViewModifier {
    let size: CGFloat
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        content
            .font(.mcLabel(size, weight: legibilityWeight == .bold ? .bold : .medium))
            .textCase(.uppercase).tracking(1.2).foregroundStyle(Theme.muted)
    }
}

extension View {
    /// Small monospaced uppercase muted label.
    func mcLabel(size: CGFloat = 10.5) -> some View {
        modifier(LabelStyleModifier(size: size))
    }
    func mcHeadline(size: CGFloat) -> some View {
        self.font(.mcHeadline(size)).tracking(-size * 0.02).foregroundStyle(Theme.text)
    }
    /// Gold -> purple gradient fill for highlighted words.
    func gradientFill() -> some View {
        self.foregroundStyle(Theme.gradient)
    }
}

// MARK: - Motion (ease-out, short, reduce-motion aware)

extension Animation {
    /// Strong ease-out. Keep UI durations <= 0.3s.
    static func mcOut(_ duration: Double = 0.25) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }
}

/// Elements enter from scale 0.95 + opacity 0 (never from 0 scale). With Reduce Motion only opacity is kept.
private struct EnterModifier: ViewModifier {
    let index: Int
    let animate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(index: Int, animate: Bool) {
        self.index = index
        self.animate = animate
        _shown = State(initialValue: !animate)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.95)
            .onAppear {
                guard !shown else { return }
                // Stagger 40ms per row, capped so long lists don't drag.
                let delay = Double(min(index, 8)) * 0.04
                withAnimation(.mcOut(0.28).delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// Entrance animation. Pass `animate: false` once the results were already shown (e.g. after navigating back).
    func mcEnter(index: Int = 0, animate: Bool = true) -> some View {
        modifier(EnterModifier(index: index, animate: animate))
    }
}

/// Press feedback: scale 0.97 over 0.16s. Pass `focusRadius` to draw a visible keyboard focus ring
/// (pair it with `.focusEffectDisabled()` on the button so the system ring doesn't double up).
struct PressableButtonStyle: ButtonStyle {
    var focusRadius: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration, focusRadius: focusRadius)
    }

    private struct PressableBody: View {
        let configuration: ButtonStyleConfiguration
        let focusRadius: CGFloat?
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .overlay {
                    if let r = focusRadius, isFocused {
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .strokeBorder(Theme.gold, lineWidth: 2).padding(-3)
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.mcOut(0.16), value: configuration.isPressed)
        }
    }
}

// MARK: - Bundled images

enum ResourceImage {
    /// Decoded once; views read these instead of hitting the disk on every body evaluation.
    static let logo: NSImage? = load("metanoia-logo")
    static let icon: NSImage? = load("metanoia-icono")

    static func load(_ name: String, ext: String = "png") -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext) else { return nil }
        return NSImage(contentsOf: url)
    }
}
