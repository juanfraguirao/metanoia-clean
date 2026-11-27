import SwiftUI
import AppKit

// MARK: - Motion kit
//
// Rules (Emil Kowalski): ask "how often is this seen?" - no animation on sidebar navigation or keyboard
// actions; delight only for occasional moments (scan start, results, cleaning done, empty states).
// Strong ease-out for entering / feedback, ease-in-out for on-screen movement, linear only for
// progress / constant motion, never ease-in. Only transform + opacity (+ blur <= 8). Every helper
// here honours Reduce Motion (keeps opacity fades, drops movement / scale / loops).

extension Animation {
    /// Strong ease-in-out for things that move on screen.
    static func mcInOut(_ duration: Double = 0.3) -> Animation {
        .timingCurve(0.77, 0, 0.175, 1, duration: duration)
    }
    /// Interruptible state morphs (button -> ring, chevrons, chips).
    static let mcSpring = Animation.spring(duration: 0.45, bounce: 0.15)
    /// Sheets and small morphs.
    static let mcSpringQuick = Animation.spring(duration: 0.35, bounce: 0.15)
}

// MARK: Stagger

enum Stagger {
    /// Non-uniform delays (30-60 ms steps), capped at 8 slots: everything past the cap appears together.
    static let delays: [Double] = [0, 0.04, 0.09, 0.13, 0.19, 0.23, 0.29, 0.33]
    static func delay(_ index: Int) -> Double { delays[min(max(index, 0), delays.count - 1)] }
}

// MARK: Entrance

/// Entrance: opacity 0 -> 1 with scale 0.95 (cards) and a small rise. Never from scale 0.
/// With Reduce Motion only the opacity fade is kept.
private struct EnterModifier: ViewModifier {
    enum Style { case card, plain }
    let index: Int
    let animate: Bool
    let style: Style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(index: Int, animate: Bool, style: Style) {
        self.index = index
        self.animate = animate
        self.style = style
        _shown = State(initialValue: !animate)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion || style == .plain ? 1 : 0.95)
            .offset(y: shown || reduceMotion ? 0 : (style == .plain ? 8 : 4))
            .onAppear {
                guard !shown else { return }
                withAnimation(.mcOut(0.28).delay(Stagger.delay(index))) { shown = true }
            }
    }
}

extension View {
    /// Card entrance (scale 0.95 + opacity). Pass `animate: false` once the results were already shown.
    func mcEnter(index: Int = 0, animate: Bool = true) -> some View {
        modifier(EnterModifier(index: index, animate: animate, style: .card))
    }
    /// Entrance for headers and bars (opacity + 8 pt rise, no scale).
    func mcReveal(index: Int = 0, animate: Bool = true) -> some View {
        modifier(EnterModifier(index: index, animate: animate, style: .plain))
    }
}

// MARK: Blur fade (step labels)

private struct BlurFadeModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// Text that crossfades (with blur 4 -> 0) whenever its string changes.
struct BlurFadeText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let transition: AnyTransition = reduceMotion
            ? .opacity
            : .opacity.combined(with: .modifier(active: BlurFadeModifier(radius: 4), identity: BlurFadeModifier(radius: 0)))
        ZStack {
            Text(text).mcLabel().id(text).transition(transition)
        }
        .animation(.mcOut(0.22), value: text)
    }
}

// MARK: Count-up

/// Text driven by an animatable number: SwiftUI interpolates `value` frame by frame.
struct CountingText: View, @preconcurrency Animatable {
    var value: Double
    let format: (Double) -> String
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(format(value)) }
}

/// Remembers the last value shown per key so a screen revisited later does not count up again.
@MainActor
enum CountUpMemory {
    private static var seen: [String: Double] = [:]
    static func value(for key: String?) -> Double? { key.flatMap { seen[$0] } }
    static func store(_ value: Double, for key: String?) { if let key { seen[key] = value } }
}

/// Bytes that count from 0 to `bytes` (0.9 s strong ease-out) the first time they appear;
/// later changes glide quickly (0.35 s). Use `countUp: false` to start at the value (e.g. results already seen).
struct CountingSizeText: View {
    let bytes: Int64
    var font: Font = .system(size: 13, weight: .medium, design: .monospaced)
    var gold = false
    /// Gold -> purple gradient fill (section headers); wins over `gold`.
    var gradient = false
    var countUp = true
    /// Seconds to wait before the first count-up starts (to follow another animation).
    var delay: Double = 0
    /// When set, a revisit starts from the value seen last time instead of 0.
    var memoryKey: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double?

    var body: some View {
        let start = countUp ? (CountUpMemory.value(for: memoryKey) ?? 0) : Double(bytes)
        let current = reduceMotion ? Double(bytes) : (shown ?? start)
        CountingText(value: current) { SizeFormat.string(Int64($0)) }
            .font(font)
            .monospacedDigit()
            .foregroundStyle(gradient ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(gold ? Theme.gold : Theme.text))
            .accessibilityLabel(SizeFormat.string(bytes))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.mcOut(0.9).delay(delay)) { shown = Double(bytes) }
                CountUpMemory.store(Double(bytes), for: memoryKey)
            }
            .onChange(of: bytes) { _, new in
                withAnimation(.mcOut(0.35)) { shown = Double(new) }
                CountUpMemory.store(Double(new), for: memoryKey)
            }
    }
}

/// Generic count-up for a plain number (speed test, percentages).
struct CountingNumberText: View {
    let value: Double
    let format: (Double) -> String
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        CountingText(value: reduceMotion ? value : shown, format: format)
            .accessibilityLabel(format(value))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.mcOut(0.9).delay(delay)) { shown = value }
            }
            .onChange(of: value) { _, new in
                withAnimation(.mcOut(0.35)) { shown = new }
            }
    }
}

extension View {
    /// Live values (Monitor, selection totals): digits roll with a quick numeric transition. No chart animation.
    func mcNumeric<V: Equatable>(_ value: V, duration: Double = 0.25) -> some View {
        modifier(NumericModifier(value: value, duration: duration))
    }
}

private struct NumericModifier<V: Equatable>: ViewModifier {
    let value: V
    let duration: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .mcOut(duration), value: value)
    }
}

// MARK: Hover

extension View {
    /// Pointer-only lift: moves up `lift` pt in 160 ms. Skipped with Reduce Motion (pair it with a border change).
    func mcHoverLift(_ hovering: Bool, lift: CGFloat = 2) -> some View {
        modifier(HoverLiftModifier(hovering: hovering, lift: lift))
    }
}

private struct HoverLiftModifier: ViewModifier {
    let hovering: Bool
    let lift: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .offset(y: hovering && !reduceMotion ? -lift : 0)
            .animation(.mcOut(0.16), value: hovering)
    }
}

// MARK: Heart beat (Donate card, hover only)

private struct BeatModifier: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                CubicKeyframe(1.12, duration: 0.14)
                SpringKeyframe(1.0, duration: 0.35, spring: .init(duration: 0.35, bounce: 0.3))
            }
        }
    }
}

extension View {
    /// One gentle beat (1 -> 1.12 -> 1) each time `trigger` changes.
    func mcBeat(trigger: Int) -> some View { modifier(BeatModifier(trigger: trigger)) }
}

// MARK: Menu bar panel

private struct PanelInModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .onAppear {
                // Fast: 20 ms steps + 150 ms fade = 250 ms in total.
                withAnimation(.mcOut(0.15).delay(Double(index) * 0.02)) { shown = true }
            }
            .onDisappear { shown = false }   // replays the next time the panel opens
    }
}

extension View {
    /// Panel cards fade/slide in when the panel opens (<= 250 ms overall).
    func mcPanelIn(index: Int) -> some View { modifier(PanelInModifier(index: index)) }
}

// MARK: Disclosure items

private struct DisclosureItemModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(index: Int) {
        self.index = index
        _shown = State(initialValue: index >= 8)   // only the first 8 rows animate; the rest appear together
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : -4)
            .onAppear {
                guard !shown else { return }
                withAnimation(.mcOut(0.2).delay(Double(index) * 0.025)) { shown = true }
            }
    }
}

extension View {
    /// Rows revealed by an expand: opacity + 4 pt drop, first 8 only (never animates the list height).
    func mcDisclosureItem(index: Int) -> some View { modifier(DisclosureItemModifier(index: index)) }
}

// MARK: Sheet entrance

private struct SheetInModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96)
            .onAppear { withAnimation(.mcSpringQuick) { shown = true } }
    }
}

extension View {
    /// Sheet content: scale 0.96 -> 1 + opacity, spring 0.35 s.
    func mcSheetIn() -> some View { modifier(SheetInModifier()) }
}

// MARK: Empty-state float

private struct FloatInModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .onAppear { withAnimation(.mcOut(0.6).delay(0.08)) { shown = true } }
    }
}

extension View {
    /// Icon floats up once (6 pt -> 0, 0.6 s). No loop.
    func mcFloatIn() -> some View { modifier(FloatInModifier()) }
}

// MARK: Idle glow (Smart Scan hero)

/// Slow "breathing" purple glow (4 s sine = ease-in-out). Runs only while `active`, the window is
/// active and Reduce Motion is off; otherwise a static glow.
struct BreathingGlow: View {
    var active = true
    var size: CGFloat = 230
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let running = active && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let p = running ? (1 - cos(t * 2 * .pi / 4)) / 2 : 0.5
            Circle()
                .fill(RadialGradient(colors: [Theme.purple.opacity(0.55), Theme.purple.opacity(0.12), .clear],
                                     center: .center, startRadius: 0, endRadius: size / 2))
                .frame(width: size, height: size)
                .scaleEffect(1 + 0.05 * p)
                .opacity(0.5 + 0.2 * p)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Draw-on check + celebration

/// A check mark that draws itself, with a soft gold ring burst and (optionally) a tiny particle burst.
/// Plays once on appear. With Reduce Motion it fades in static.
struct DrawCheck: View {
    var size: CGFloat = 64
    var particles = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false
    @State private var burst = false
    @State private var start: Date?

    var body: some View {
        ZStack {
            if !reduceMotion, particles, let start { ParticleBurst(start: start).frame(width: size * 3, height: size * 3) }
            Circle()
                .stroke(Theme.gold.opacity(burst ? 0 : 0.85), lineWidth: 2)
                .frame(width: size, height: size)
                .scaleEffect(reduceMotion ? 1 : (burst ? 1.4 : 0.9))
                .opacity(reduceMotion ? 0 : 1)
            Circle()
                .stroke(Theme.green.opacity(0.35), lineWidth: 2)
                .frame(width: size, height: size)
            CheckShape()
                .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                .stroke(Theme.green, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .opacity(reduceMotion && !drawn ? 0 : 1)
        .accessibilityHidden(true)
        .onAppear {
            if reduceMotion {
                withAnimation(.mcOut(0.25)) { drawn = true }
                return
            }
            start = Date()
            withAnimation(.mcOut(0.5).delay(0.1)) { drawn = true }
            withAnimation(.mcOut(0.7).delay(0.4)) { burst = true }
            // Remove the particle timeline once it has played (it must not keep running).
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                start = nil
            }
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: rect.minX + w * 0.30, y: rect.minY + h * 0.52))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.45, y: rect.minY + h * 0.66))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.72, y: rect.minY + h * 0.36))
        return p
    }
}

/// <= 14 gold / purple dots flying out for 0.8 s, then the timeline stops.
private struct ParticleBurst: View {
    let start: Date
    private static let count = 14
    private static let delay = 0.4
    private static let duration = 0.8

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
            Canvas { gc, size in
                let t = (ctx.date.timeIntervalSince(start) - Self.delay) / Self.duration
                guard t > 0, t < 1 else { return }
                let ease = 1 - pow(1 - t, 3)           // ease-out
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<Self.count {
                    let angle = Double(i) * 2.399963 + 0.4            // golden angle: even, non-uniform
                    let reach = size.width * (0.22 + 0.10 * Double((i * 5) % 4) / 3)
                    let r = reach * ease
                    let dot = 2.0 + Double(i % 3)
                    let p = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                    let color = i % 3 == 0 ? Theme.purple : Theme.gold
                    gc.opacity = (1 - t) * 0.9
                    gc.fill(Path(ellipseIn: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)),
                            with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Toast

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
}

/// Small bottom-center confirmations ("Path copied"). One at a time, auto-dismiss after 2.5 s,
/// the countdown pauses while the pointer is over the toast.
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()
    @Published private(set) var current: Toast?
    private var hovering = false
    private var task: Task<Void, Never>?

    func show(_ message: String, icon: String = "checkmark.circle.fill") {
        task?.cancel()
        hovering = false
        current = Toast(message: message, icon: icon)
        let id = current?.id
        task = Task { [weak self] in
            var remaining = 2.5
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                if self?.hovering == false { remaining -= 0.05 }
            }
            guard let self, self.current?.id == id else { return }
            self.current = nil
        }
    }

    func setHovering(_ value: Bool) { hovering = value }

    /// Callable from any context (clipboard helpers are not main-actor isolated).
    nonisolated static func post(_ message: String, icon: String = "checkmark.circle.fill") {
        Task { @MainActor in shared.show(message, icon: icon) }
    }

    nonisolated static func pathCopied() { post(L("toast.pathCopied")) }
    nonisolated static func settingsOpened() { post(L("toast.settingsOpened"), icon: "gearshape.fill") }
    nonisolated static func movedToTrash(_ count: Int) { post(L("result.items", count), icon: "trash.fill") }
}

private struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.icon).font(.system(size: 13)).foregroundStyle(Theme.green)
            Text(toast.message).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}

private struct ToastHost: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                ToastView(toast: toast)
                    .padding(.bottom, 26)
                    .id(toast.id)
                    .onHover { center.setHovering($0) }
                    .transition(reduceMotion
                        ? .opacity
                        : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            }
        }
        .animation(.mcOut(0.22), value: center.current)
    }
}

extension View {
    /// Install once near the root; shows `ToastCenter` messages.
    func mcToastHost() -> some View { modifier(ToastHost()) }
}
