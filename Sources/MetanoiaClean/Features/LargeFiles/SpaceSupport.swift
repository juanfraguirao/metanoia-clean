import SwiftUI
import AppKit

/// Small helpers shared by the Space modules (Large Files, Space Lens, Duplicates).
enum SpaceFS {
    /// `~`-abbreviated path.
    static func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Cancellable recursive allocated size (skips symlinks, descends packages, includes hidden files).
    static func directorySize(_ url: URL, isCancelled: () -> Bool = { Task.isCancelled }) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                     errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var n = 0
        while let f = e.nextObject() as? URL {
            n += 1
            if n % 256 == 0, isCancelled() { break }
            guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func dateText(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Thread-safe accumulation buffer: background work appends, the main actor drains on a timer (<= 10 updates/s).
final class SpaceBuffer<T>: @unchecked Sendable {
    private var items: [T] = []
    private let lock = NSLock()
    private var finished = false
    func finish() { lock.lock(); finished = true; lock.unlock() }
    var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
    func append(_ item: T) { lock.lock(); items.append(item); lock.unlock() }
    func drain() -> [T] {
        lock.lock(); defer { lock.unlock() }
        let out = items; items = []; return out
    }
}


/// Monotonic token: work started under an older value must not publish results (stale scans, tickers).
struct SpaceGeneration: Sendable, Equatable {
    private(set) var value = 0
    @discardableResult mutating func next() -> Int { value += 1; return value }
    func isCurrent(_ token: Int) -> Bool { token == value }
}

/// Plural-aware lookup in `Space.stringsdict`: `LP("large.scanning", 3)`. Extra args follow the count.
func LP(_ key: String, _ count: Int, _ args: CVarArg...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: key, table: "Space")
    return String(format: format, locale: Locale.current, arguments: [count] + args)
}

/// Small LRU map (most recently used last).
struct SpaceLRU<Key: Hashable, Value> {
    let capacity: Int
    private var storage: [Key: Value] = [:]
    private var order: [Key] = []
    init(capacity: Int) { self.capacity = max(capacity, 1) }

    var count: Int { storage.count }
    var keys: [Key] { order }

    mutating func value(for key: Key) -> Value? {
        guard let v = storage[key] else { return nil }
        touch(key)
        return v
    }
    mutating func set(_ value: Value, for key: Key) {
        storage[key] = value
        touch(key)
        while order.count > capacity { storage[order.removeFirst()] = nil }
    }
    mutating func removeAll() { storage = [:]; order = [] }
    private mutating func touch(_ key: Key) {
        if let i = order.firstIndex(of: key) { order.remove(at: i) }
        order.append(key)
    }
}

/// Icon-only button used by compact action bars.
struct SpaceIconButton: View {
    let symbol: String
    let help: String
    var prominent = false
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Theme.text)
                .frame(width: 34, height: 34)
                .background {
                    if prominent { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.gradient) }
                    else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Wrapping row layout for chips. With no proposed width it lays everything on one line.
struct SpaceFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(bounds.width, subviews)
        for (i, p) in a.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var pts: [CGPoint] = []; var x: CGFloat = 0; var y: CGFloat = 0; var rowH: CGFloat = 0; var maxW: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            pts.append(CGPoint(x: x, y: y))
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxW = max(maxW, x - spacing)
        }
        return (pts, CGSize(width: maxW, height: y + rowH))
    }
}

/// Shared clipboard / Finder helpers for the Space views.
enum SpaceActions {
    static func reveal(_ urls: [URL]) { if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) } }
    static func copyPath(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        ToastCenter.pathCopied()
    }
}
