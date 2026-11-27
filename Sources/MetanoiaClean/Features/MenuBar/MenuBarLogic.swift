import Foundation

// Pure, testable logic of the menu bar panel (no UI, no system calls).

// MARK: networkQuality

struct MenuBarSpeedResult: Equatable, Sendable {
    var downMbps: Double
    var upMbps: Double
    var responsiveness: Int?   // RPM

    /// "↓ 245 Mbps ↑ 38 Mbps"
    var summary: String {
        "↓ \(Self.format(downMbps)) Mbps  ↑ \(Self.format(upMbps)) Mbps"
    }

    static func format(_ v: Double) -> String {
        v >= 10 ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }
}

enum MenuBarSpeedParser {
    /// Parses the JSON of `networkQuality -c`. Throughputs are bits per second.
    static func parse(_ data: Data) -> MenuBarSpeedResult? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func number(_ key: String) -> Double? { (obj[key] as? NSNumber)?.doubleValue }
        let dl = number("dl_throughput"), ul = number("ul_throughput")
        guard dl != nil || ul != nil else { return nil }
        return MenuBarSpeedResult(
            downMbps: (dl ?? 0) / 1_000_000,
            upMbps: (ul ?? 0) / 1_000_000,
            responsiveness: number("responsiveness").map { Int($0.rounded()) }
        )
    }
}

// MARK: Volumes

/// Raw resource values of a mounted volume (what FileManager returns), decoupled for tests.
struct MenuBarVolumeResources: Equatable, Sendable {
    var url: URL
    var name: String?
    var isInternal: Bool?
    var isRemovable: Bool?
    var isEjectable: Bool?
    var available: Int64?
    var total: Int64?
}

struct MenuBarVolume: Identifiable, Equatable, Sendable {
    var url: URL
    var name: String
    var available: Int64
    var total: Int64
    var id: String { url.path }
    var usedFraction: Double { total > 0 ? min(1, max(0, Double(total - available) / Double(total))) : 0 }
}

protocol MenuBarVolumeProviding: Sendable {
    func mountedVolumes() -> [MenuBarVolumeResources]
}

struct MenuBarSystemVolumeProvider: MenuBarVolumeProviding {
    func mountedVolumes() -> [MenuBarVolumeResources] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey,
                                      .volumeNameKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return MenuBarVolumeResources(
                url: url, name: v?.volumeName, isInternal: v?.volumeIsInternal,
                isRemovable: v?.volumeIsRemovable, isEjectable: v?.volumeIsEjectable,
                available: v?.volumeAvailableCapacity.map(Int64.init), total: v?.volumeTotalCapacity.map(Int64.init))
        }
    }
}

enum MenuBarVolumeFilter {
    static let excludedPrefixes = ["/System/", "/private/", "/Volumes/Metanoia Clean", "/Library/"]

    static func isExternal(_ r: MenuBarVolumeResources) -> Bool {
        let path = r.url.standardizedFileURL.path
        if path == "/" || path.isEmpty { return false }
        if excludedPrefixes.contains(where: { path.hasPrefix($0) }) || path == "/System" { return false }
        if r.isRemovable == true || r.isEjectable == true { return true }
        return r.isInternal == false
    }

    static func externalVolumes(from all: [MenuBarVolumeResources]) -> [MenuBarVolume] {
        all.filter(isExternal).map {
            MenuBarVolume(url: $0.url, name: $0.name ?? $0.url.lastPathComponent,
                          available: $0.available ?? 0, total: $0.total ?? 0)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: Status summary

enum MenuBarStatusSummary: Equatable {
    case notScanned
    case good
    case junk(Int64)

    /// Below this the Mac is considered in good shape.
    static let goodThreshold: Int64 = 100 * 1024 * 1024

    static func make(junkBytes: Int64?, trashBytes: Int64?) -> MenuBarStatusSummary {
        if junkBytes == nil && trashBytes == nil { return .notScanned }
        let total = max(0, junkBytes ?? 0) + max(0, trashBytes ?? 0)
        return total < goodThreshold ? .good : .junk(total)
    }
}

// MARK: Sparkline

struct SparklineBuffer: Equatable {
    let capacity: Int
    private(set) var values: [Double] = []

    init(capacity: Int = 30) { self.capacity = max(1, capacity) }

    mutating func append(_ v: Double) {
        values.append(min(1, max(0, v.isFinite ? v : 0)))
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    /// Points in a unit square (x 0...1 left to right, y 0 = top). Needs >= 2 values.
    func points() -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let step = 1.0 / Double(capacity - 1)
        let offset = Double(capacity - values.count) * step   // right-aligned: new samples enter on the right
        return values.enumerated().map { CGPoint(x: offset + Double($0.offset) * step, y: 1 - $0.element) }
    }
}

// MARK: Formatting helpers

enum MenuBarFormat {
    static func percent(_ fraction: Double) -> String { "\(Int((min(1, max(0, fraction)) * 100).rounded()))%" }

    static func rate(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        if v < 1024 { return "0 KB/s" }
        if v < 1024 * 1024 { return String(format: "%.0f KB/s", v / 1024) }
        return String(format: "%.1f MB/s", v / 1024 / 1024)
    }

    /// (hours, minutes) for a battery time estimate; nil if unknown.
    static func hoursMinutes(_ minutes: Int?) -> (Int, Int)? {
        guard let m = minutes, m >= 0 else { return nil }
        return (m / 60, m % 60)
    }
}
