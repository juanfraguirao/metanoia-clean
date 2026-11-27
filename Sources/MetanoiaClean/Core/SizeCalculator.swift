import Foundation

/// Fast recursive allocated-size computation.
/// - Symlinks are never followed nor counted.
/// - Packages (.app, .bundle, …) are real content: when asked for a package's size we descend into it.
/// - Directory walking runs on a dedicated, bounded queue so the cooperative thread pool is never saturated.
enum SizeCalculator {
    private static let keys: [URLResourceKey] = [
        .isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// Dedicated queue for blocking file-system walks (never the cooperative pool).
    private static let queue = DispatchQueue(label: "com.studiometanoia.clean.sizing", qos: .utility, attributes: .concurrent)

    /// Thread-safe cancellation flag shared between a task and its queue work.
    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    /// Sizes several URLs concurrently, keeping order. Fan-out is bounded (and so is the number of
    /// blocking walks running on the sizing queue). Cancellation-aware.
    static func sizes(of urls: [URL]) async -> [Int64] {
        // Empty input crashed (EXC_BAD_ACCESS) in release builds inside the empty task group.
        guard !urls.isEmpty else { return [] }
        let flag = CancelFlag()
        return await withTaskCancellationHandler {
            await withTaskGroup(of: (Int, Int64).self) { group in
                var next = 0
                var results = [Int64](repeating: 0, count: urls.count)
                let limit = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
                func add(_ i: Int) {
                    group.addTask { (i, await onQueue(urls[i], flag)) }
                }
                for _ in 0..<min(limit, urls.count) { add(next); next += 1 }
                for await (i, s) in group {
                    results[i] = s
                    if Task.isCancelled { group.cancelAll(); break }
                    if next < urls.count { add(next); next += 1 }
                }
                return results
            }
        } onCancel: { flag.set() }
    }

    private static func onQueue(_ url: URL, _ flag: CancelFlag) async -> Int64 {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: syncSize(of: url, isCancelled: { flag.isSet })) }
        }
    }

    /// Synchronous variant (use from background contexts). Honors `Task.isCancelled` when called from a task.
    static func syncSize(of url: URL) -> Int64 {
        syncSize(of: url, isCancelled: { Task.isCancelled })
    }

    static func syncSize(of url: URL, isCancelled: () -> Bool) -> Int64 {
        let fm = FileManager.default
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if v.isSymbolicLink == true { return 0 }
        if v.isRegularFile == true { return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0) }
        var total: Int64 = 0
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                    errorHandler: { _, _ in true }) else { return 0 }
        var finished = false
        while !finished {
            if isCancelled() { break }
            // Batch of 256 entries per autorelease pool so Foundation temporaries don't pile up.
            autoreleasepool {
                for _ in 0..<256 {
                    guard let f = e.nextObject() as? URL else { finished = true; return }
                    guard let fv = try? f.resourceValues(forKeys: Set(keys)) else { continue }
                    if fv.isSymbolicLink == true { continue }
                    if fv.isRegularFile == true {
                        total += Int64(fv.totalFileAllocatedSize ?? fv.fileAllocatedSize ?? 0)
                    }
                }
            }
        }
        return total
    }
}
