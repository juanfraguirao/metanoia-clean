import SwiftUI
import AppKit

/// Tiny line chart drawn with `Path` in a `Canvas`: no axes, no animation, cheap to redraw once a second.
struct Sparkline: View, Equatable {
    let values: [Double]
    var maxValue: Double? = nil
    var color: Color = Theme.purple
    var height: CGFloat = 46

    var body: some View {
        let top = max(maxValue ?? max(values.max() ?? 1, 1), 0.000_001)
        let color = color
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(SystemSampler.historyLength - 1)
            let offset = CGFloat(SystemSampler.historyLength - values.count) * step   // newest sample at the right edge
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: offset + CGFloat(i) * step,
                        y: size.height - size.height * CGFloat(min(1, max(0, values[i] / top))))
            }
            var line = Path()
            line.move(to: point(0))
            for i in 1..<values.count { line.addLine(to: point(i)) }
            var area = line
            area.addLine(to: CGPoint(x: point(values.count - 1).x, y: size.height))
            area.addLine(to: CGPoint(x: point(0).x, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.35), color.opacity(0)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            let last = point(values.count - 1)
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(Theme.gold))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Horizontal fill bar.
struct MeterBar: View {
    let fraction: Double
    var tint: Color = Theme.purple
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line2.opacity(0.5))
                Capsule().fill(tint).frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

struct MonitorView: View {
    @ObservedObject private var sampler = SystemSampler.shared

    init() {}

    private let columns = [GridItem(.adaptive(minimum: 330), spacing: 12, alignment: .top)]

    var body: some View {
        let s = sampler.snapshot
        ScrollView {
            VStack(spacing: 14) {
                SectionHeader(label: L("monitor.label"), title: L("monitor.title"), highlight: L("monitor.title.highlight"))
                    .padding(.bottom, 4)
                LazyVGrid(columns: columns, spacing: 12) {
                    CPUCard(cpu: s.cpu, cores: s.cores, history: sampler.cpuHistory).equatable().mcEnter(index: 0)
                    MemoryCard(memory: s.memory, pressure: s.pressure, history: sampler.memHistory).equatable().mcEnter(index: 1)
                    DiskCard(free: s.diskFree, total: s.diskTotal).equatable().mcEnter(index: 2)
                    NetworkCard(down: s.netDown, up: s.netUp, downHistory: sampler.downHistory, upHistory: sampler.upHistory)
                        .equatable().mcEnter(index: 3)
                    if let b = s.battery { BatteryCard(info: b).equatable().mcEnter(index: 4) }
                    SystemCard(uptime: Format.uptime(s.uptime)).equatable().mcEnter(index: 5)
                }
                HStack(alignment: .top, spacing: 12) {
                    ProcessList(titleKey: "monitor.topCPU", icon: "cpu", procs: s.topCPU, metric: .cpu).equatable()
                    ProcessList(titleKey: "monitor.topMemory", icon: "memorychip", procs: s.topMemory, metric: .memory).equatable()
                }
                .mcEnter(index: 6)
            }
            .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .samplerConsumer(processes: true)
    }
}

// MARK: - Cards (value-type inputs, so an unchanged metric never re-renders its card)

private func cardHeader(_ key: String, _ icon: String, trailing: String? = nil) -> some View {
    HStack {
        Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Theme.purple)
        Text(L(key)).mcLabel().lineLimit(1)
        Spacer()
        if let trailing { Text(trailing).font(.mcLabel(10)).foregroundStyle(Theme.muted).lineLimit(1) }
    }
}

private func stat(_ key: String, _ bytes: UInt64) -> some View {
    HStack {
        Text(L(key)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
        Spacer()
        SizeText(bytes: Int64(bytes), font: .system(size: 12, design: .monospaced))
    }
}

private func textStat(_ key: String, _ value: String) -> some View {
    HStack {
        Text(L(key)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
        Spacer()
        Text(value).font(.system(size: 12, design: .monospaced)).monospacedDigit()
    }
}

private struct CPUCard: View, Equatable {
    let cpu: Double
    let cores: [Double]
    let history: [Double]

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.cpu", "cpu", trailing: L("monitor.cores", cores.count))
                Text(Format.percent(cpu)).font(.mcHeadline(40)).foregroundStyle(Theme.gold).monospacedDigit().mcNumeric(Format.percent(cpu))
                Sparkline(values: history, maxValue: 1)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(cores.enumerated()), id: \.offset) { _, c in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2).fill(Theme.line2.opacity(0.5))
                            RoundedRectangle(cornerRadius: 2).fill(Theme.purple).frame(height: max(2, 26 * c))
                        }
                        .frame(height: 26)
                    }
                }
            }
        }
    }
}

private struct MemoryCard: View, Equatable {
    let memory: MemoryStats
    let pressure: MemoryStats.Pressure
    let history: [Double]

    private var pressureKey: String {
        switch pressure {
        case .normal: return "monitor.pressure.normal"
        case .warning: return "monitor.pressure.warning"
        case .critical: return "monitor.pressure.critical"
        }
    }

    var body: some View {
        let m = memory
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.memory", "memorychip", trailing: SizeFormat.string(Int64(m.total)))
                HStack(alignment: .firstTextBaseline) {
                    Text(Format.percent(m.usedFraction)).font(.mcHeadline(40)).foregroundStyle(Theme.gold).monospacedDigit()
                        .mcNumeric(Format.percent(m.usedFraction))
                    Spacer()
                    Text(L(pressureKey)).font(.mcLabel(10)).textCase(.uppercase).lineLimit(1)
                        .foregroundStyle(pressure == .normal ? Theme.green : Theme.gold)
                }
                Sparkline(values: history, maxValue: 1)
                VStack(spacing: 4) {
                    stat("monitor.mem.used", m.used); stat("monitor.mem.app", m.app); stat("monitor.mem.wired", m.wired)
                    stat("monitor.mem.compressed", m.compressed); stat("monitor.mem.cached", m.cached)
                }
            }
        }
    }
}

private struct DiskCard: View, Equatable {
    let free: Int64
    let total: Int64

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.disk", "internaldrive", trailing: SizeFormat.string(total))
                SizeText(bytes: free, font: .mcHeadline(40), gold: true, animated: true)
                Text(L("monitor.disk.free")).mcLabel(size: 9.5)
                MeterBar(fraction: total > 0 ? Double(total - free) / Double(total) : 0)
                stat("monitor.disk.used", UInt64(max(0, total - free)))
            }
        }
    }
}

private struct NetworkCard: View, Equatable {
    let down: Double
    let up: Double
    let downHistory: [Double]
    let upHistory: [Double]

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.network", "arrow.up.arrow.down")
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("↓ " + L("monitor.net.down")).mcLabel(size: 9.5).lineLimit(1)
                        Text(Format.rate(down)).font(.mcHeadline(22)).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1)
                            .mcNumeric(Format.rate(down))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("↑ " + L("monitor.net.up")).mcLabel(size: 9.5).lineLimit(1)
                        Text(Format.rate(up)).font(.mcHeadline(22)).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1)
                            .mcNumeric(Format.rate(up))
                    }
                }
                Sparkline(values: downHistory, color: Theme.purple, height: 34)
                Sparkline(values: upHistory, color: Theme.gold, height: 34)
            }
        }
    }
}

private struct BatteryCard: View, Equatable {
    let info: BatteryInfo

    var body: some View {
        let b = info
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.battery", b.isCharging ? "battery.100.bolt" : "battery.75")
                Text(Format.percent(Double(b.percent) / 100)).font(.mcHeadline(40)).foregroundStyle(Theme.gold).monospacedDigit()
                    .mcNumeric(b.percent)
                MeterBar(fraction: Double(b.percent) / 100, tint: b.percent <= 20 && !b.isCharging ? Theme.gold : Theme.purple)
                VStack(spacing: 4) {
                    textStat("monitor.battery.state", L(b.isCharging ? "monitor.battery.charging" : (b.onACPower ? "monitor.battery.plugged" : "monitor.battery.discharging")))
                    if let m = b.minutesRemaining {
                        textStat(b.isCharging ? "monitor.battery.toFull" : "monitor.battery.remaining", Format.duration(minutes: m))
                    }
                    if let c = b.cycleCount { textStat("monitor.battery.cycles", c.formatted()) }
                    if let h = b.healthPercent { textStat("monitor.battery.health", Format.percent(Double(h) / 100)) }
                    if let c = b.condition { textStat("monitor.battery.condition", c) }
                }
            }
        }
    }
}

private struct SystemCard: View, Equatable {
    let uptime: String

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("monitor.system", "clock")
                Text(uptime).font(.mcHeadline(32)).foregroundStyle(Theme.text).monospacedDigit().mcNumeric(uptime)
                Text(L("monitor.uptime")).mcLabel(size: 9.5)
            }
        }
    }
}

private struct ProcessList: View, Equatable {
    enum Metric: Equatable { case cpu, memory }

    let titleKey: String
    let icon: String
    let procs: [ProcessSample]
    let metric: Metric

    private func value(_ p: ProcessSample) -> String {
        switch metric {
        case .cpu: return Format.percent(p.cpu / 100, fractionDigits: 1)
        case .memory: return SizeFormat.string(p.rssBytes)
        }
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Theme.purple)
                    Text(L(titleKey)).mcLabel().lineLimit(1)
                }
                if procs.isEmpty {
                    Text(L("monitor.loading")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                ForEach(procs) { p in
                    HStack(spacing: 8) {
                        Text(p.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        Text(value(p)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.gold).monospacedDigit()
                            .lineLimit(1)
                        if p.canQuit {
                            Button { NSRunningApplication(processIdentifier: p.pid)?.terminate() } label: {
                                Image(systemName: "xmark.circle").font(.system(size: 13)).foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .help(L("monitor.quit"))
                            .accessibilityLabel(L("monitor.quit"))
                        } else {
                            Color.clear.frame(width: 13, height: 13)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
