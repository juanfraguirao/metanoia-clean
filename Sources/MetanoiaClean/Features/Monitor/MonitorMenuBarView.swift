import SwiftUI
import AppKit

/// Menu bar label: SF Symbol, plus CPU% when the user enabled it (this keeps the sampler running).
struct MonitorMenuBarLabel: View {
    @ObservedObject private var sampler = SystemSampler.shared
    @AppStorage("menuBarShowCPU") private var showCPU = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.dots.needle.33percent")
            if showCPU { Text(Format.percent(sampler.snapshot.cpu)).monospacedDigit() }
        }
        .task(id: showCPU) {
            guard showCPU else { return }
            sampler.acquire()
            defer { sampler.release() }
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
        }
    }
}

/// Compact panel of the menu bar item.
struct MonitorMenuBarView: View {
    @EnvironmentObject private var router: Router
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var sampler = SystemSampler.shared

    var body: some View {
        let s = sampler.snapshot
        VStack(alignment: .leading, spacing: 12) {
            Text(AppConfig.appName).mcHeadline(size: 18)
            VStack(spacing: 9) {
                row("cpu", L("monitor.cpu"), Format.percent(s.cpu), fraction: s.cpu)
                row("memorychip", L("monitor.memory"), Format.percent(s.memory.usedFraction), fraction: s.memory.usedFraction)
                row("internaldrive", L("monitor.disk"), L("menubar.diskFree", SizeFormat.string(s.diskFree)), fraction: s.diskUsedFraction)
                if let b = s.battery {
                    row(b.isCharging ? "battery.100.bolt" : "battery.75", L("monitor.battery"), "\(b.percent)%", fraction: Double(b.percent) / 100)
                }
                HStack {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 18).foregroundStyle(Theme.purple)
                    Text(L("monitor.network")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("↓ \(Format.rate(s.netDown))  ↑ \(Format.rate(s.netUp))")
                        .font(.system(size: 11, design: .monospaced)).monospacedDigit()
                }
            }
            Divider().overlay(Theme.line)
            VStack(spacing: 8) {
                PrimaryButton(title: L("sidebar.smartScan"), icon: "sparkles", style: .gradient) {
                    router.selection = .smartScan
                    showMainWindow()
                }
                SecondaryButton(title: L("menubar.open"), icon: "macwindow") { showMainWindow() }
            }
            Divider().overlay(Theme.line)
            HStack {
                SettingsLink { Text(L("menubar.settings")).font(.system(size: 12)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                Spacer()
                Button(L("menubar.quit")) { NSApp.terminate(nil) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).font(.system(size: 12))
                    .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
        .onAppear { sampler.acquire() }
        .onDisappear { sampler.release() }
    }

    private func row(_ icon: String, _ title: String, _ value: String, fraction: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Image(systemName: icon).frame(width: 18).foregroundStyle(Theme.purple)
                Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).monospacedDigit()
            }
            MeterBar(fraction: fraction, height: 4)
        }
    }

    /// Closes the menu panel, then shows the single main window (created if it was closed).
    private func showMainWindow() {
        NSApp.keyWindow?.close()
        openWindow(id: "main")
        NSApp.activate()
    }
}
