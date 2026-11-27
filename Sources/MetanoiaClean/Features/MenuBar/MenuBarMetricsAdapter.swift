import Foundation
import IOKit.ps
import CoreWLAN
import Darwin

/// Everything the panel reads about the machine. Self-contained (does not use `SystemSampler`,
/// which is being refactored). Cheap: one sample every 2 s, only while the panel is visible.

struct MenuBarBattery: Equatable, Sendable {
    var percent: Int
    var isCharging: Bool
    var onAC: Bool
    var minutesRemaining: Int?
}

struct MenuBarMetrics: Equatable, Sendable {
    var cpu: Double = 0                 // 0...1
    var topProcess: String?
    var memUsed: Int64 = 0
    var memTotal: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    var memPressure: Double = 0         // 0...1
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var battery: MenuBarBattery?
    var netDown: Double = 0             // bytes/s
    var netUp: Double = 0
    var wifiName: String?
    var networkConnected = false
    var memFree: Int64 { max(0, memTotal - memUsed) }
}

/// Synchronous sampler. Call only from one thread at a time (the adapter serializes calls).
final class MenuBarSampler: @unchecked Sendable {
    private var prevTicks: (busy: UInt64, total: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64, at: Date)?
    private var tick = 0
    private var topProcess: String?

    func sample() -> MenuBarMetrics {
        var m = MenuBarMetrics()
        m.cpu = readCPU()
        let mem = Self.readMemory()
        m.memUsed = mem.used; m.memTotal = mem.total; m.memPressure = mem.pressure
        let disk = Self.readDisk()
        m.diskFree = disk.free; m.diskTotal = disk.total
        m.battery = Self.readBattery()
        let net = Self.readNetwork()
        let now = Date()
        if let p = prevNet {
            let dt = max(0.1, now.timeIntervalSince(p.at))
            m.netDown = net.rx >= p.rx ? Double(net.rx - p.rx) / dt : 0
            m.netUp = net.tx >= p.tx ? Double(net.tx - p.tx) / dt : 0
        }
        prevNet = (net.rx, net.tx, now)
        m.networkConnected = net.connected
        // Never requests Location: ssid() simply returns nil when it isn't authorized.
        m.wifiName = CWWiFiClient.shared().interface()?.ssid()
        if tick % 2 == 0 { topProcess = Self.readTopProcess() }
        tick += 1
        m.topProcess = topProcess
        return m
    }

    // MARK: CPU

    private func readCPU() -> Double {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return 0 }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(count) {
            let b = i * stride
            let user = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)]))
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        defer { prevTicks = (busy, total) }
        guard let p = prevTicks, total > p.total, busy >= p.busy else { return 0 }
        return min(1, Double(busy - p.busy) / Double(total - p.total))
    }

    // MARK: Memory (also used for the before/after of "Optimize")

    static func readMemory() -> (used: Int64, total: Int64, pressure: Double) {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return (0, total, 0) }
        let page = Int64(getpagesize())
        let appPages = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let used = (max(0, appPages) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
        // kern.memorystatus_level = % of memory that is "free" for the kernel; pressure is its complement.
        var level: Int32 = 100
        var size = MemoryLayout<Int32>.size
        let ok = sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0
        let pressure = ok ? Double(100 - Int(level)) / 100 : Double(used) / Double(max(total, 1))
        return (min(used, total), total, min(1, max(0, pressure)))
    }

    static func readDisk() -> (free: Int64, total: Int64) {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
    }

    // MARK: Battery

    static func readBattery() -> MenuBarBattery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let pct = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let mins = d[key] as? Int
            return MenuBarBattery(percent: pct, isCharging: charging, onAC: onAC, minutesRemaining: (mins ?? -1) >= 0 ? mins : nil)
        }
        return nil
    }

    // MARK: Network

    static func readNetwork() -> (rx: UInt64, tx: UInt64, connected: Bool) {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var connected = false
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return (0, 0, false) }
        defer { freeifaddrs(ifap) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            let flags = Int32(ifa.ifa_flags)
            if let addr = ifa.ifa_addr, flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0 {
                if addr.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    rx += UInt64(d.ifi_ibytes); tx += UInt64(d.ifi_obytes)
                } else if addr.pointee.sa_family == UInt8(AF_INET), flags & IFF_RUNNING != 0 {
                    let name = String(cString: ifa.ifa_name)
                    // Ignore tunnels/bridges; en* = Wi-Fi or Ethernet.
                    if name.hasPrefix("en") { connected = true }
                }
            }
            ptr = ifa.ifa_next
        }
        return (rx, tx, connected)
    }

    // MARK: Top process (one `ps` call, every other sample)

    static func readTopProcess() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pcpu=,comm=", "-r"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseTopProcess(String(decoding: data, as: UTF8.self))
    }

    static func parseTopProcess(_ output: String) -> String? {
        for line in output.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let space = t.firstIndex(of: " "), Double(t[..<space]) != nil else { continue }
            let name = t[space...].trimmingCharacters(in: .whitespaces)
            if name == "ps" || name.isEmpty { continue }
            return name
        }
        return nil
    }
}

/// Publishes metrics every 2 s while started. Stops itself if the view stops rendering for 10 s.
@MainActor
final class MenuBarMetricsAdapter: ObservableObject {
    @Published private(set) var metrics = MenuBarMetrics()
    @Published private(set) var cpuHistory = SparklineBuffer(capacity: 30)
    @Published private(set) var isRunning = false

    private let sampler = MenuBarSampler()
    private var task: Task<Void, Never>?
    private var lastRender = Date()

    static let interval: TimeInterval = 2
    static let idleTimeout: TimeInterval = 10

    /// Called from the view body so the watchdog knows the panel is still on screen.
    func markRendered() { lastRender = Date() }

    func start() {
        lastRender = Date()
        guard task == nil else { return }
        isRunning = true
        let sampler = self.sampler
        task = Task { [weak self] in
            while !Task.isCancelled {
                let m = await Task.detached(priority: .utility) { sampler.sample() }.value
                guard let self, !Task.isCancelled else { return }
                self.metrics = m
                self.cpuHistory.append(m.cpu)
                if Date().timeIntervalSince(self.lastRender) > Self.idleTimeout { self.stop(); return }
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        isRunning = false
    }

    deinit { task?.cancel() }
}
