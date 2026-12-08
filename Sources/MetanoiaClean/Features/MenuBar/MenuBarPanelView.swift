import SwiftUI
import AppKit

// MARK: - Actions model (Optimize + speed test)

@MainActor
final class MenuBarActionsModel: ObservableObject {
    enum OptimizeState: Equatable { case idle, running, result(MenuBarOptimizeOutcome) }
    enum SpeedState: Equatable { case idle, running, result(MenuBarSpeedResult), unavailable, failed }

    @Published private(set) var optimize: OptimizeState = .idle
    @Published private(set) var speed: SpeedState = .idle
    private var speedTask: Task<Void, Never>?

    func runOptimize() {
        guard optimize != .running else { return }
        optimize = .running
        Task {
            let outcome = await MenuBarOptimizer.run()
            optimize = outcome == .cancelled ? .idle : .result(outcome)
        }
    }

    func runSpeedTest() {
        guard speed != .running else { return }
        speed = .running
        speedTask = Task {
            do {
                let r = try await MenuBarSpeedTest.run()
                speed = .result(r)
            } catch is CancellationError {
                speed = .idle
            } catch MenuBarSpeedTestError.unavailable {
                speed = .unavailable
            } catch {
                speed = .failed
            }
        }
    }

    func cancelSpeedTest() {
        speedTask?.cancel()
        speed = .idle
    }
}

// MARK: - Card

private struct MenuBarCard<Content: View>: View {
    let icon: String
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.purple)
                Text(title).mcLabel(size: 10)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

private struct MenuBarUsageBar: View {
    let fraction: Double
    var tint: Color = Theme.purple

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(tint).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

private struct MenuBarSparkline: View {
    let buffer: SparklineBuffer

    var body: some View {
        Canvas { ctx, size in
            let pts = buffer.points().map { CGPoint(x: $0.x * size.width, y: 2 + $0.y * (size.height - 4)) }
            guard pts.count >= 2 else { return }
            var line = Path()
            line.move(to: pts[0])
            pts.dropFirst().forEach { line.addLine(to: $0) }
            var fill = line
            fill.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: size.height))
            fill.addLine(to: CGPoint(x: pts[0].x, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(Theme.purple.opacity(0.18)))
            ctx.stroke(line, with: .color(Theme.purple), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Panel

struct MenuBarPanelView: View {
    var onOpenSection: (SidebarItem) -> Void = { _ in }

    @Environment(\.openWindow) private var openWindow
    @StateObject private var adapter = MenuBarMetricsAdapter()
    @StateObject private var actions = MenuBarActionsModel()
    @StateObject private var volumes = MenuBarVolumesModel()
    @ObservedObject private var status = MenuBarStatusStore.shared

    init(onOpenSection: @escaping (SidebarItem) -> Void = { _ in }) {
        self.onOpenSection = onOpenSection
    }

    var body: some View {
        adapter.markRendered()
        let m = adapter.metrics
        return VStack(spacing: 10) {
            header.mcPanelIn(index: 0)
            HStack(alignment: .top, spacing: 10) { diskCard(m); memoryCard(m) }
                .fixedSize(horizontal: false, vertical: true)
                .mcPanelIn(index: 1)
            if let b = m.battery { batteryCard(b).mcPanelIn(index: 2) }
            HStack(alignment: .top, spacing: 10) { cpuCard(m); networkCard(m) }
                .fixedSize(horizontal: false, vertical: true)
                .mcPanelIn(index: 3)
            drivesCard.mcPanelIn(index: 4)
            footer.mcPanelIn(index: 5)
        }
        .padding(14)
        .frame(width: 360)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
        .onAppear { adapter.start(); volumes.refresh() }
        .onDisappear { adapter.stop(); actions.cancelSpeedTest() }
        // MenuBarExtra(.window) keeps this view alive and doesn't reliably send onAppear/
        // onDisappear on every open/close, so follow the panel window's real visibility:
        // otherwise the readings (e.g. battery %) froze until the app was relaunched.
        .background(PanelVisibilityObserver { visible in
            if visible { adapter.start(); volumes.refresh() }
            else { adapter.stop(); actions.cancelSpeedTest() }
        })
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("mb.header.title")).mcLabel(size: 10)
                Text(summaryText).mcHeadline(size: 18)
                    .foregroundStyle(summaryIsJunk ? Theme.gold : Theme.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let icon = ResourceImage.icon {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 2)
    }

    private var summaryIsJunk: Bool { if case .junk = status.summary { return true } else { return false } }

    private var summaryText: String {
        switch status.summary {
        case .notScanned: return L("mb.status.notScanned")
        case .good: return L("mb.status.good")
        case .junk(let bytes): return L("mb.status.junk", SizeFormat.string(bytes))
        }
    }

    // MARK: Cards

    private func diskCard(_ m: MenuBarMetrics) -> some View {
        MenuBarCard(icon: "internaldrive", title: L("mb.disk.title")) {
            Text(L("mb.disk.name")).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            Text(SizeFormat.string(m.diskFree))
                .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.gold)
            Text(L("mb.disk.available", SizeFormat.string(m.diskTotal))).font(.system(size: 11)).foregroundStyle(Theme.muted)
            MenuBarUsageBar(fraction: m.diskTotal > 0 ? Double(m.diskTotal - m.diskFree) / Double(m.diskTotal) : 0)
            Spacer(minLength: 0)
            SecondaryButton(title: L("mb.disk.freeUp"), icon: "sparkles") {
                onOpenSection(.smartScan)
                showMainWindow()
            }
        }
    }

    private func memoryCard(_ m: MenuBarMetrics) -> some View {
        MenuBarCard(icon: "memorychip", title: L("mb.memory.title")) {
            Text(L("mb.memory.pressure")).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            Text(MenuBarFormat.percent(m.memPressure))
                .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.gold)
            Text(L("mb.memory.used", SizeFormat.string(m.memUsed), SizeFormat.string(m.memTotal)))
                .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.85)
            MenuBarUsageBar(fraction: m.memTotal > 0 ? Double(m.memUsed) / Double(m.memTotal) : 0)
            Spacer(minLength: 0)
            optimizeControl
        }
    }

    @ViewBuilder private var optimizeControl: some View {
        switch actions.optimize {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("mb.memory.optimizing")).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .frame(height: 33)
        case .idle, .result:
            VStack(alignment: .leading, spacing: 5) {
                SecondaryButton(title: L("mb.memory.optimize"), icon: "bolt") { actions.runOptimize() }
                if case .result(let outcome) = actions.optimize {
                    switch outcome {
                    case .freed(let bytes):
                        Text(L("mb.memory.freed", SizeFormat.string(bytes))).font(.system(size: 11)).foregroundStyle(Theme.green)
                    case .done:
                        Text(L("mb.memory.done")).font(.system(size: 11)).foregroundStyle(Theme.green)
                    case .failed:
                        Text(L("mb.memory.failed")).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    case .cancelled:
                        EmptyView()
                    }
                }
            }
        }
    }

    private func batteryCard(_ b: MenuBarBattery) -> some View {
        MenuBarCard(icon: b.isCharging ? "battery.100.bolt" : "battery.75", title: L("mb.battery.title")) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(b.percent)%")
                    .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text(batteryState(b)).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Text(batteryTime(b)).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            MenuBarUsageBar(fraction: Double(b.percent) / 100, tint: b.percent <= 20 && !b.isCharging ? Theme.gold : Theme.purple)
        }
    }

    private func batteryState(_ b: MenuBarBattery) -> String {
        if b.isCharging { return L("mb.battery.charging") }
        return b.onAC ? L("mb.battery.pluggedIn") : L("mb.battery.onBattery")
    }

    private func batteryTime(_ b: MenuBarBattery) -> String {
        guard let (h, min) = MenuBarFormat.hoursMinutes(b.minutesRemaining) else {
            return b.isCharging || b.onAC ? L("mb.battery.calculating.ac") : L("mb.battery.calculating")
        }
        let t = h > 0 ? L("mb.time.hm", h, min) : L("mb.time.m", min)
        return b.isCharging ? L("mb.battery.untilFull", t) : L("mb.battery.remaining", t)
    }

    private func cpuCard(_ m: MenuBarMetrics) -> some View {
        MenuBarCard(icon: "cpu", title: L("mb.cpu.title")) {
            Text(MenuBarFormat.percent(m.cpu))
                .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.gold)
            MenuBarSparkline(buffer: adapter.cpuHistory).frame(height: 30)
            Spacer(minLength: 0)
            if let top = m.topProcess {
                Text(L("mb.cpu.top", top)).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func networkCard(_ m: MenuBarMetrics) -> some View {
        MenuBarCard(icon: "wifi", title: L("mb.network.title")) {
            Text(networkName(m)).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Text("↓ \(MenuBarFormat.rate(m.netDown))").font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(Theme.muted)
            Text("↑ \(MenuBarFormat.rate(m.netUp))").font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            speedControl
        }
    }

    private func networkName(_ m: MenuBarMetrics) -> String {
        if let ssid = m.wifiName, !ssid.isEmpty { return ssid }
        return m.networkConnected ? L("mb.network.connected") : L("mb.network.disconnected")
    }

    @ViewBuilder private var speedControl: some View {
        switch actions.speed {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("mb.network.testing")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Button(L("mb.network.cancel")) { actions.cancelSpeedTest() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .frame(height: 33)
        default:
            VStack(alignment: .leading, spacing: 5) {
                SecondaryButton(title: L("mb.network.test"), icon: "speedometer") { actions.runSpeedTest() }
                switch actions.speed {
                case .result(let r):
                    CountingNumberText(value: 1, format: { k in
                        "↓ \(MenuBarSpeedResult.format(r.downMbps * k)) Mbps  ↑ \(MenuBarSpeedResult.format(r.upMbps * k)) Mbps"
                    })
                    .font(.system(size: 11, weight: .medium, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true)
                case .unavailable:
                    Text(L("mb.network.unavailable")).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                case .failed:
                    Text(L("mb.network.failed")).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                default:
                    EmptyView()
                }
            }
        }
    }

    private var drivesCard: some View {
        MenuBarCard(icon: "externaldrive", title: L("mb.drives.title")) {
            if volumes.volumes.isEmpty {
                Text(L("mb.drives.empty")).font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 10) {
                    ForEach(volumes.volumes) { v in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(v.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                    Text(L("mb.drives.free", SizeFormat.string(v.available), SizeFormat.string(v.total)))
                                        .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if volumes.ejecting.contains(v.id) {
                                    ProgressView().controlSize(.small)
                                } else {
                                    SecondaryButton(title: L("mb.drives.eject"), icon: "eject") { volumes.eject(v) }
                                }
                            }
                            MenuBarUsageBar(fraction: v.usedFraction)
                        }
                    }
                }
            }
            if let error = volumes.ejectError {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { showMainWindow() } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                        Text(L("mb.footer.open")).font(.system(size: 13, weight: .medium))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.text)
                .accessibilityLabel(L("mb.footer.open"))
                Spacer()
                SettingsLink { Image(systemName: "gearshape").font(.system(size: 13)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).help(L("mb.footer.settings"))
                Menu {
                    Button(L("mb.footer.quit")) { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 13))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(Theme.muted)
            }
            DonateButton(style: .compact)
            if let url = URL(string: AppConfig.studioURL) {
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text(L("mb.footer.madeBy")).mcLabel(size: 10)
                        if let logo = ResourceImage.logo {
                            Image(nsImage: logo).resizable().scaledToFit().frame(height: 12).opacity(0.7)
                        }
                    }
                }
                .buttonStyle(.plain).help(L("mb.footer.studio"))
            }
        }
        .padding(.top, 2)
    }

    /// Closes the menu panel, then shows the single main window (created if it was closed).
    private func showMainWindow() {
        NSApp.keyWindow?.close()
        openWindow(id: "main")
        NSApp.activate()
    }
}


/// Reports when the window that hosts this view becomes visible on screen or goes away
/// (occlusion + key changes), which is reliable for the menu bar extra panel.
private struct PanelVisibilityObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = ObserverView(); v.onChange = onChange; return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ObserverView)?.onChange = onChange
    }

    final class ObserverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private var lastVisible: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let win = window else { report(false); return }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification,
                                              NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification]
            for n in names {
                tokens.append(NotificationCenter.default.addObserver(forName: n, object: win, queue: .main) { [weak self] _ in
                    self?.evaluate()
                })
            }
            evaluate()
        }

        private func evaluate() {
            guard let win = window else { report(false); return }
            report(win.isVisible && win.occlusionState.contains(.visible))
        }

        private func report(_ visible: Bool) {
            guard visible != lastVisible else { return }
            lastVisible = visible
            onChange?(visible)
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
