import SwiftUI
import Darwin
import IOKit.ps
import IOKit

struct BatteryInfo: Equatable, Sendable {
    var percent: Int
    var isCharging: Bool
    var onACPower: Bool
    var cycleCount: Int?
    var healthPercent: Int?
    var condition: String?
    var minutesRemaining: Int?
}

struct SystemSnapshot: Equatable, Sendable {
    var cpu: Double = 0                    // 0...1
    var cores: [Double] = []
    var memory = MemoryStats()
    var pressure: MemoryStats.Pressure = .normal
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var battery: BatteryInfo?
    var netDown: Double = 0                // bytes/s
    var netUp: Double = 0
    var uptime: TimeInterval = 0
    var topCPU: [ProcessSample] = []
    var topMemory: [ProcessSample] = []

    var diskUsedFraction: Double { diskTotal > 0 ? Double(diskTotal - diskFree) / Double(diskTotal) : 0 }
}

/// Reads the system counters. Used from a single serial queue only.
final class SamplerEngine: @unchecked Sendable {
    private var prevCores: [CPUTicks] = []
    private var prevNet: NetCounters?
    private var battery: BatteryInfo?
    private var batteryDetails: (cycles: Int?, health: Int?)?
    private var batteryDetailsRead: ContinuousClock.Instant?
    /// Cycle count and health barely change: read them every 10 minutes.
    static let batteryDetailsInterval: Duration = .seconds(600)
    private var topCPU: [ProcessSample] = []
    private var topMem: [ProcessSample] = []
    private var tick = 0
    /// Mutated only on the sampler queue.
    var processesWanted = false

    func reset() { prevCores = []; prevNet = nil; tick = 0 }

    func sample() -> SystemSnapshot {
        var s = SystemSnapshot()
        let cur = Self.readCores()
        if prevCores.count == cur.count, !cur.isEmpty {
            s.cores = zip(prevCores, cur).map { CPUTicks.usage(from: $0, to: $1) }
            let sum = cur.reduce(CPUTicks(user: 0, system: 0, idle: 0, nice: 0)) {
                CPUTicks(user: $0.user + $1.user, system: $0.system + $1.system, idle: $0.idle + $1.idle, nice: $0.nice + $1.nice)
            }
            let psum = prevCores.reduce(CPUTicks(user: 0, system: 0, idle: 0, nice: 0)) {
                CPUTicks(user: $0.user + $1.user, system: $0.system + $1.system, idle: $0.idle + $1.idle, nice: $0.nice + $1.nice)
            }
            s.cpu = CPUTicks.usage(from: psum, to: sum)
        } else {
            s.cores = Array(repeating: 0, count: cur.count)
        }
        prevCores = cur

        (s.memory, s.pressure) = Self.readMemory()
        (s.diskFree, s.diskTotal) = Self.readDisk()

        let net = Self.readNetwork()
        if let p = prevNet { (s.netDown, s.netUp) = NetCounters.rates(from: p, to: net) }
        prevNet = net

        s.uptime = Self.readUptime()

        if tick % 5 == 0 {
            let now = ContinuousClock.now
            if batteryDetails == nil || batteryDetailsRead.map({ now - $0 >= Self.batteryDetailsInterval }) ?? true {
                batteryDetails = Self.smartBatteryDetails()
                batteryDetailsRead = now
            }
            battery = Self.readBattery(details: batteryDetails)
        }
        s.battery = battery
        if processesWanted, tick % 3 == 0 {
            let all = Self.readProcesses()
            topCPU = PSParser.topByCPU(all).map(Self.markingQuittable)
            topMem = PSParser.topByMemory(all).map(Self.markingQuittable)
        }
        s.topCPU = topCPU
        s.topMemory = topMem
        tick += 1
        return s
    }

    // MARK: CPU

    static func readCores() -> [CPUTicks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let r = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount)
        guard r == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(count)).map { i in
            let b = i * stride
            return CPUTicks(user: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_USER)])),
                            system: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)])),
                            idle: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)])),
                            nice: UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])))
        }
    }

    // MARK: Memory

    static func readMemory() -> (MemoryStats, MemoryStats.Pressure) {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        var m = MemoryStats()
        m.total = ProcessInfo.processInfo.physicalMemory
        if r == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let internalPages = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
            m.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            m.wired = UInt64(stats.wire_count) * page
            m.compressed = UInt64(stats.compressor_page_count) * page
            m.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return (m, MemoryStats.pressure(fromLevel: Int(level)))
    }

    // MARK: Disk

    static func readDisk() -> (free: Int64, total: Int64) {
        let url = URL(fileURLWithPath: "/")
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
    }

    // MARK: Network

    static func readNetwork() -> NetCounters {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ifap: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifap) == 0, let first = ifap {
            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let p = ptr {
                let ifa = p.pointee
                let flags = Int32(ifa.ifa_flags)
                if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                   flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0, let data = ifa.ifa_data {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    rx += UInt64(d.ifi_ibytes); tx += UInt64(d.ifi_obytes)
                }
                ptr = ifa.ifa_next
            }
            freeifaddrs(ifap)
        }
        return NetCounters(received: rx, sent: tx, time: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: Uptime

    static func readUptime() -> TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return ProcessInfo.processInfo.systemUptime }
        return Date().timeIntervalSince1970 - TimeInterval(tv.tv_sec)
    }

    // MARK: Battery

    static func readBattery(details: (cycles: Int?, health: Int?)? = nil) -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let ac = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            var minutes: Int?
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            if let m = d[key] as? Int, m >= 0 { minutes = m }
            var info = BatteryInfo(percent: max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur,
                                   isCharging: charging, onACPower: ac, cycleCount: nil, healthPercent: nil,
                                   condition: d[kIOPSBatteryHealthKey] as? String, minutesRemaining: minutes)
            let (cycles, health) = details ?? smartBatteryDetails()
            info.cycleCount = cycles
            info.healthPercent = health
            return info
        }
        return nil
    }

    /// Cycle count and capacity health from the AppleSmartBattery registry entry.
    static func smartBatteryDetails() -> (Int?, Int?) {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return (nil, nil) }
        defer { IOObjectRelease(svc) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return (nil, nil) }
        let cycles = dict["CycleCount"] as? Int
        let design = dict["DesignCapacity"] as? Int ?? 0
        let rawMax = (dict["AppleRawMaxCapacity"] as? Int) ?? (dict["NominalChargeCapacity"] as? Int) ?? 0
        let health = design > 0 && rawMax > 0 ? min(100, Int((Double(rawMax) / Double(design) * 100).rounded())) : nil
        return (cycles, health)
    }

    // MARK: Processes

    /// Only regular, user-visible apps can be quit from the list (never system daemons, never ourselves).
    static func markingQuittable(_ p: ProcessSample) -> ProcessSample {
        var out = p
        out.canQuit = p.pid != ProcessInfo.processInfo.processIdentifier
            && NSRunningApplication(processIdentifier: p.pid)?.activationPolicy == .regular
        return out
    }

    static func readProcesses() -> [ProcessSample] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pid,pcpu,rss,comm"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return PSParser.parse(String(decoding: data, as: UTF8.self))
    }
}

/// Shared sampler: runs (1 s) only while at least one consumer (Monitor view, menu panel, menu label) holds it.
///
/// Safety net: `onAppear/onDisappear` of a `MenuBarExtra(.window)` panel can be unreliable, so a consumer that
/// renders the samples should call `heartbeat()` for each one (see `View.samplerConsumer`). Once any consumer has
/// sent a heartbeat during a run, the sampler stops by itself if none arrives for `heartbeatTimeout`.
@MainActor
final class SystemSampler: ObservableObject {
    static let shared = SystemSampler()
    static let historyLength = 60
    static let heartbeatTimeout: Duration = .seconds(5)

    @Published private(set) var snapshot = SystemSnapshot()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memHistory: [Double] = []
    @Published private(set) var downHistory: [Double] = []
    @Published private(set) var upHistory: [Double] = []

    private let engine = SamplerEngine()
    private let queue = DispatchQueue(label: "mc.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var users = 0
    private var processUsers = 0
    private var lastHeartbeat: ContinuousClock.Instant?

    var isRunning: Bool { timer != nil }

    /// Starts sampling. `processes` also enables the (heavier) `ps` readout. Balance with `release`.
    func acquire(processes: Bool = false) {
        users += 1
        if processes { processUsers += 1 }
        if timer == nil { start() }
        syncProcessFlag()
    }

    func release(processes: Bool = false) {
        users = max(0, users - 1)
        if processes { processUsers = max(0, processUsers - 1) }
        if users == 0 { stop() }
        syncProcessFlag()
    }

    /// A consumer is alive and rendering samples. Cheap; not published.
    func heartbeat() { lastHeartbeat = .now }

    private func syncProcessFlag() {
        let engine = engine, wanted = processUsers > 0
        queue.async { engine.processesWanted = wanted }
    }

    private func start() {
        lastHeartbeat = nil
        let engine = engine
        queue.async { engine.reset(); _ = engine.sample() }   // baseline for the first delta
        timer = Self.makeTimer(engine: engine, queue: queue) { [weak self] snap in
            Task { @MainActor in self?.publish(snap) }
        }
    }

    /// Built outside the main actor so the event handler does not inherit its isolation.
    nonisolated private static func makeTimer(engine: SamplerEngine, queue: DispatchQueue,
                                              deliver: @escaping @Sendable (SystemSnapshot) -> Void) -> DispatchSourceTimer {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { @Sendable in deliver(engine.sample()) }
        t.resume()
        return t
    }

    private func stop() {
        timer?.cancel()
        timer = nil
    }

    private func publish(_ s: SystemSnapshot) {
        guard timer != nil else { return }
        if let beat = lastHeartbeat, .now - beat > Self.heartbeatTimeout {
            stop()   // consumers vanished without releasing; a later acquire() restarts the sampler
            return
        }
        snapshot = s
        func push(_ arr: inout [Double], _ v: Double) {
            arr.append(v)
            if arr.count > Self.historyLength { arr.removeFirst(arr.count - Self.historyLength) }
        }
        push(&cpuHistory, s.cpu)
        push(&memHistory, s.memory.usedFraction)
        push(&downHistory, s.netDown)
        push(&upHistory, s.netUp)
    }
}

/// Holds the sampler while the view is on screen and heartbeats on every published sample.
private struct SamplerConsumer: ViewModifier {
    let processes: Bool
    @ObservedObject private var sampler = SystemSampler.shared
    @State private var holding = false

    init(processes: Bool) { self.processes = processes }

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !holding else { return }
                holding = true
                sampler.acquire(processes: processes)
            }
            .onDisappear {
                guard holding else { return }
                holding = false
                sampler.release(processes: processes)
            }
            .onChange(of: sampler.snapshot) { _, _ in sampler.heartbeat() }
    }
}

extension View {
    /// Acquire/release the shared sampler with the view's lifetime, plus the heartbeat safety net.
    func samplerConsumer(processes: Bool = false) -> some View { modifier(SamplerConsumer(processes: processes)) }
}
