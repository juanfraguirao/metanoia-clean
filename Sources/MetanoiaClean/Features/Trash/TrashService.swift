import Foundation

struct TrashSnapshot: Sendable {
    var size: Int64 = 0
    var itemCount = 0
    /// Reading ~/.Trash failed because of missing Full Disk Access.
    var needsAccess = false
}

struct TrashService: Sendable {
    var home: URL = FileManager.default.homeDirectoryForCurrentUser
    var policy: SafetyPolicy = .shared

    var trashURL: URL { home.appendingPathComponent(".Trash") }

    func scan() async -> TrashSnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashURL.path) else { return TrashSnapshot() }
        let children: [URL]
        do {
            children = try fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: [])
        } catch {
            return TrashSnapshot(needsAccess: true)
        }
        let visible = children.filter { $0.lastPathComponent != ".DS_Store" }
        let sizes = await SizeCalculator.sizes(of: visible)
        return TrashSnapshot(size: sizes.reduce(0, +), itemCount: visible.count)
    }

    /// The ONLY permanent deletion in the app. Call only after an explicit user confirmation.
    func emptyTrash() async -> CleanResult {
        var result = CleanResult()
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: []) else {
            return result
        }
        for url in children {
            if Task.isCancelled { break }
            guard policy.verdictForEmptyTrash(url).isAllowed else { result.skippedBySafety.append(url); continue }
            let size = SizeCalculator.syncSize(of: url)
            do {
                try fm.removeItem(at: url)
                result.freedBytes += size
                result.trashedCount += 1
            } catch {
                result.failures.append(.init(url: url, reason: error.localizedDescription))
            }
        }
        return result
    }
}
