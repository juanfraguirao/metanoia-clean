import Foundation

/// Moves items to the Trash. Never uses `rm`; everything goes through `SafetyPolicy` first.
struct Cleaner: Sendable {
    var policy: SafetyPolicy = .shared

    /// Trash backend, injectable for tests.
    var trash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// - Parameter progress: called after each item with (done, total).
    func clean(_ items: [ScanItem], progress: (@Sendable (Int, Int) -> Void)? = nil) async -> CleanResult {
        var result = CleanResult()
        let total = items.count
        for (i, item) in items.enumerated() {
            if Task.isCancelled { break }
            switch policy.verdict(for: item.url) {
            case .refused:
                result.skippedBySafety.append(item.url)
            case .allowed:
                guard FileManager.default.fileExists(atPath: item.url.path) ||
                      (try? item.url.checkResourceIsReachable()) == true else { break } // already gone
                do {
                    try trash(item.url)
                    result.freedBytes += item.size
                    result.trashedCount += 1
                } catch {
                    result.failures.append(.init(url: item.url, reason: error.localizedDescription))
                }
            }
            progress?(i + 1, total)
            await Task.yield()
        }
        return result
    }
}
