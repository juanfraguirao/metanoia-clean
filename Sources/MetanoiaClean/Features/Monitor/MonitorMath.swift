import Foundation

// Pure parsing / delta math used by the sampler (unit tested).

/// Cumulative CPU ticks of one core (or all cores summed).
struct CPUTicks: Equatable, Sendable {
    var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
    var total: UInt64 { user &+ system &+ idle &+ nice }
    var busy: UInt64 { user &+ system &+ nice }

    /// Fraction 0...1 of non-idle time between two readings. 0 when no time elapsed (or counters went backwards).
    static func usage(from prev: CPUTicks, to cur: CPUTicks) -> Double {
        guard cur.total > prev.total, cur.busy >= prev.busy else { return 0 }
        let dt = Double(cur.total - prev.total)
        return min(1, max(0, Double(cur.busy - prev.busy) / dt))
    }
}

/// Cumulative network byte counters (sum over physical interfaces) at a point in time.
struct NetCounters: Equatable, Sendable {
    var received: UInt64
    var sent: UInt64
    var time: TimeInterval

    /// Bytes/second (down, up) between two readings. `if_data` counters are 32-bit and wrap: handled.
    static func rates(from prev: NetCounters, to cur: NetCounters) -> (down: Double, up: Double) {
        let dt = cur.time - prev.time
        guard dt > 0 else { return (0, 0) }
        return (Double(delta(prev.received, cur.received)) / dt, Double(delta(prev.sent, cur.sent)) / dt)
    }

    /// Difference of a monotonically increasing counter that may wrap at 2^32.
    static func delta(_ prev: UInt64, _ cur: UInt64) -> UInt64 {
        if cur >= prev { return cur - prev }
        return prev <= UInt64(UInt32.max) ? (UInt64(UInt32.max) + 1 - prev) + cur : 0
    }
}

/// One line of `ps -Aceo pid,pcpu,rss,comm`.
struct ProcessSample: Equatable, Identifiable, Sendable {
    let pid: Int32
    let cpu: Double          // percent of one core (can exceed 100)
    let rssBytes: Int64
    let name: String
    /// Regular, user-visible app other than ourselves; computed by the sampler off the main thread.
    var canQuit: Bool = false
    var id: Int32 { pid }
}

enum PSParser {
    /// Parses `ps -Aceo pid,pcpu,rss,comm` (header and malformed lines are skipped; `comm` may contain spaces).
    static func parse(_ output: String) -> [ProcessSample] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]),
                  let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  let rssKB = Int64(parts[2]) else { return nil }
            return ProcessSample(pid: pid, cpu: cpu, rssBytes: rssKB * 1024,
                                 name: parts[3].trimmingCharacters(in: .whitespaces))
        }
    }

    static func topByCPU(_ procs: [ProcessSample], count: Int = 5) -> [ProcessSample] {
        Array(procs.sorted { $0.cpu > $1.cpu }.prefix(count))
    }

    static func topByMemory(_ procs: [ProcessSample], count: Int = 5) -> [ProcessSample] {
        Array(procs.sorted { $0.rssBytes > $1.rssBytes }.prefix(count))
    }
}

/// Memory breakdown in bytes, computed like Activity Monitor.
struct MemoryStats: Equatable, Sendable {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0

    var used: UInt64 { app &+ wired &+ compressed }
    var usedFraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }

    enum Pressure: Int, Sendable { case normal = 1, warning = 2, critical = 4 }

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warn, 4 critical.
    static func pressure(fromLevel level: Int) -> Pressure { Pressure(rawValue: level) ?? (level >= 4 ? .critical : .normal) }
}

enum Format {
    /// "1.2 MB/s"
    static func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, bytesPerSecond)), countStyle: .binary) + "/s"
    }

    static func percent(_ fraction: Double, fractionDigits: Int = 0) -> String {
        fraction.formatted(.percent.precision(.fractionLength(fractionDigits)))
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    static func duration(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
