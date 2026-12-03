import SwiftUI
import AppKit

// MARK: GlassCard

/// Panel: flat translucent fill + 1px line border + continuous corners (cheap to render in long lists).
/// `material: true` uses a blurred material instead; reserve it for floating bars.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 18
    var material = false
    /// Pointer hover: lifts 2 pt and brightens the border (160 ms ease-out). Off by default.
    var hoverLift = false
    @ViewBuilder var content: () -> Content
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
        content()
            .padding(padding)
            .background {
                if material { shape.fill(.ultraThinMaterial) } else { shape.fill(Color.white.opacity(hovering ? 0.05 : 0.035)) }
            }
            .overlay(shape.strokeBorder(hovering ? Theme.line2 : Theme.line, lineWidth: 1))
            .mcHoverLift(hovering, lift: 2)
            .animation(.mcOut(0.16), value: hovering)
            .onHover { if hoverLift { hovering = $0 } }
    }
}

/// Soft purple radial glow, put behind the main scan view.
struct PurpleGlow: View {
    var body: some View {
        RadialGradient(colors: [Theme.purple.opacity(0.32), Theme.purple.opacity(0.08), .clear],
                       center: .center, startRadius: 0, endRadius: 400)
            .allowsHitTesting(false)
    }
}

// MARK: SectionHeader

struct SectionHeader: View {
    let label: String
    let title: String
    var highlight: String? = nil
    /// Highlight as a size that counts up (instead of a fixed string). `countUp: false` on revisits.
    var highlightBytes: Int64? = nil
    var countUp = true
    /// Remembers the last count so a revisit does not count up again.
    var countKey: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).mcLabel()
            HStack(spacing: 8) {
                Text(title).mcHeadline(size: 34)
                if let highlightBytes {
                    CountingSizeText(bytes: highlightBytes, font: .mcHeadline(34), gradient: true, countUp: countUp, memoryKey: countKey)
                        .tracking(-0.7)
                } else if let highlight {
                    Text(highlight).font(.mcHeadline(34)).tracking(-0.7).gradientFill()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: SizeText

enum SizeFormat {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct SizeText: View {
    let bytes: Int64
    var font: Font = .system(size: 13, weight: .medium, design: .monospaced)
    /// Gold + gradient-free highlight for "freed space" numbers.
    var gold = false
    /// Live totals (selection changes): digits roll with a quick `.numericText` transition.
    var animated = false

    var body: some View {
        let text = Text(SizeFormat.string(bytes))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(gold ? Theme.gold : Theme.text)
        if animated { text.mcNumeric(bytes, duration: 0.2) } else { text }
    }
}

// MARK: ProgressRing

/// Progress ring. Linear motion (it's a progress indicator, not a UI transition).
/// `active: true` (while scanning) adds a soft rotating sweep and a pulsing glow; both stop with
/// Reduce Motion, when the window is not active, or when the scan ends.
struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 10
    var size: CGFloat = 150
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let animating = active && !reduceMotion && scenePhase == .active
        ZStack {
            Circle().stroke(Theme.line2.opacity(0.5), lineWidth: lineWidth)
            if active { sweep(animating: animating) }
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(AngularGradient(colors: [Theme.gold, Theme.purple, Theme.gold], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
        }
        .frame(width: size, height: size)
    }

    /// Comet-like gradient arc orbiting the ring (linear, constant motion) + a breathing glow.
    private func sweep(animating: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let pulse = animating ? (1 - cos(t * 2 * .pi / 2)) / 2 : 0.5
            ZStack {
                Circle()
                    .stroke(Theme.purple.opacity(0.10 + 0.14 * pulse), lineWidth: lineWidth + 14)
                    .blur(radius: 8)
                Circle()
                    .trim(from: 0, to: 0.18)
                    .stroke(AngularGradient(gradient: Gradient(stops: [.init(color: .clear, location: 0),
                                                                       .init(color: Theme.gold.opacity(0.55), location: 0.18)]),
                                            center: .center),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(animating ? (t * 140).truncatingRemainder(dividingBy: 360) : 0))
                    .opacity(animating ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: EmptyState

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 38, weight: .light)).gradientFill().mcFloatIn()
            Text(title).mcHeadline(size: 24)
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            if let actionTitle, let action { SecondaryButton(title: actionTitle, action: action).padding(.top, 4) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mcEnter()
    }
}

// MARK: CheckBox

struct CheckBox: View {
    let state: ScanCategory.SelectionState
    /// Name of the thing being toggled (read by VoiceOver).
    var label: String = ""
    let action: () -> Void

    private var valueText: String {
        switch state {
        case .none: return L("a11y.unchecked")
        case .some: return L("a11y.mixed")
        case .all: return L("a11y.checked")
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(state == .none ? Color.clear : Theme.purple)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(state == .none ? Theme.controlBorder : Theme.purple, lineWidth: 1.5)
                if state != .none {
                    Image(systemName: state == .all ? "checkmark" : "minus")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(focusRadius: 6))
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: CategoryRow

struct CategoryRow: View {
    let category: ScanCategory
    let isExpanded: Bool
    var index: Int = 0
    var animateEntrance = true
    let onToggleCategory: () -> Void
    let onToggleItem: (ScanItem) -> Void
    let onToggleExpanded: () -> Void

    var body: some View {
        GlassCard(padding: 0, hoverLift: true) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    CheckBox(state: category.selectionState, label: L(category.titleKey), action: onToggleCategory)
                    Image(systemName: category.icon).font(.system(size: 17)).foregroundStyle(Theme.purple).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(category.titleKey)).font(.system(size: 14, weight: .semibold))
                        Text(L(category.subtitleKey)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        SizeText(bytes: category.totalSize, font: .system(size: 14, weight: .semibold, design: .monospaced))
                        Text(L("common.itemsCount", category.items.count)).mcLabel(size: 10)
                    }
                    Button(action: onToggleExpanded) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(.mcSpringQuick, value: isExpanded)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle(focusRadius: 6))
                    .focusEffectDisabled()
                    .accessibilityLabel(L("common.showItems"))
                    .help(L("common.showItems"))
                }
                .padding(14)
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggleExpanded)
                .accessibilityElement(children: .combine)
                .accessibilityValue(isExpanded ? L("a11y.expanded") : L("a11y.collapsed"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, onToggleExpanded)
                .accessibilityAction(named: Text(L("common.toggleAll")), onToggleCategory)

                if isExpanded {
                    Divider().overlay(Theme.line)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(category.items.prefix(200).enumerated()), id: \.element.id) { i, item in
                            ItemRow(item: item, onToggle: { onToggleItem(item) })
                                .mcDisclosureItem(index: i)
                        }
                        if category.items.count > 200 {
                            Text(L("common.moreItems", category.items.count - 200))
                                .mcLabel(size: 10).padding(10)
                        }
                    }
                }
            }
        }
        .mcEnter(index: index, animate: animateEntrance)
    }
}

struct ItemRow: View {
    let item: ScanItem
    let onToggle: () -> Void

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    private func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.url.path, forType: .string)
        ToastCenter.pathCopied()
    }

    var body: some View {
        HStack(spacing: 12) {
            CheckBox(state: item.isSelected ? .all : .none, label: item.name, action: onToggle)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                if let note = item.note {
                    Text(note).font(.mcLabel(10)).foregroundStyle(Theme.gold)
                }
            }
            Spacer()
            SizeText(bytes: item.size, font: .system(size: 12, design: .monospaced))
            Button(action: reveal) {
                Image(systemName: "magnifyingglass.circle").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(PressableButtonStyle(focusRadius: 8))
            .focusEffectDisabled()
            .accessibilityLabel(L("common.revealInFinder"))
            .help(L("common.revealInFinder"))
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.isSelected ? L("a11y.checked") : L("a11y.unchecked"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction(.default, onToggle)
        .accessibilityAction(named: Text(L("common.revealInFinder")), reveal)
        .contextMenu {
            Button(L("common.revealInFinder"), action: reveal)
            Button(L("common.copyPath"), action: copyPath)
            Divider()
            Button(item.isSelected ? L("common.deselect") : L("common.select"), action: onToggle)
        }
    }
}

// MARK: ComingSoon placeholder (modules not built yet)

struct ComingSoonView: View {
    let item: SidebarItem
    var body: some View {
        EmptyState(icon: item.icon, title: L(item.titleKey), message: L("common.comingSoon"))
    }
}

// MARK: ConfirmSheet

/// Confirmation sheet showing an optional size total. Use with `.sheet`.
struct ConfirmSheet: View {
    let title: String
    let message: String
    var bytes: Int64? = nil
    let confirmTitle: String
    var destructive = false
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: destructive ? "exclamationmark.triangle" : "sparkles")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(destructive ? Theme.gold : Theme.purple)
            Text(title).mcHeadline(size: 24)
            if let bytes { SizeText(bytes: bytes, font: .mcHeadline(40), gold: true) }
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                SecondaryButton(title: L("common.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                // Destructive confirmations: Return must NOT confirm (only an explicit click); Esc cancels.
                if destructive {
                    PrimaryButton(title: confirmTitle, style: .solid, action: onConfirm)
                } else {
                    PrimaryButton(title: confirmTitle, style: .gradient, action: onConfirm)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 6)
        }
        .padding(30)
        .frame(width: 440)
        .mcSheetIn()
        .background(Theme.canvas)
    }
}

/// Banner explaining Full Disk Access with a button that opens System Settings and a draggable app icon
/// (drop it on the list in System Settings).
struct FullDiskAccessCard: View {
    /// Re-checked whenever the app becomes active, so the card disappears by itself
    /// once access is granted in System Settings. Probed on appear (not in the initializer).
    @State private var granted = true

    var body: some View {
        Group {
            if !granted {
                GlassCard {
                    VStack(alignment: .leading, spacing: 14) {
                        // Text first, full width, so it never collapses into a narrow column.
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lock.shield").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.gold)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("fda.title")).font(.system(size: 14, weight: .semibold))
                                Text(L("fda.message")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(L("fda.relaunchHint")).font(.system(size: 11)).foregroundStyle(Theme.muted.opacity(0.8))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // Actions row: draggable icon + buttons.
                        HStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Image(nsImage: NSApp.applicationIconImage)
                                    .resizable().scaledToFit().frame(width: 34, height: 34)
                                    .draggable(Bundle.main.bundleURL)
                                    .accessibilityLabel(AppConfig.appName)
                                Text(L("fda.dragHint")).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .lineLimit(2).frame(maxWidth: 120, alignment: .leading)
                            }
                            Spacer(minLength: 8)
                            SecondaryButton(title: L("fda.relaunch"), icon: "arrow.clockwise") { Permissions.relaunch() }
                            SecondaryButton(title: L("fda.open"), icon: "gearshape") {
                                Permissions.openFullDiskAccessSettings()
                                ToastCenter.settingsOpened()
                            }
                        }
                        .padding(.leading, 34)
                    }
                }
                .frame(maxWidth: 760)
            }
        }
        .onAppear { granted = Permissions.hasFullDiskAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = Permissions.hasFullDiskAccess()
        }
    }
}
