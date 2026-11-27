import Foundation
import CryptoKit

struct DuplicateFile: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let size: Int64
    let created: Date?
    let modified: Date?
}

struct DuplicateGroup: Identifiable, Hashable, Sendable {
    let id: String
    let size: Int64
    var files: [DuplicateFile]
    /// Space recovered if only one copy is kept.
    var wasted: Int64 { size * Int64(max(files.count - 1, 0)) }
}

struct DuplicateProgress: Sendable, Equatable {
    enum Phase: String, Sendable { case collecting, quickCheck, fullCheck }
    var phase: Phase
    var done: Int
    var total: Int
}

enum DuplicateFinder {
    /// Files up to 2x this are hashed whole in the quick pass (first+last 64 KB covers them entirely).
    static let sampleSize = 64 * 1024
    static let chunkSize = 1024 * 1024
    static let concurrency = 4

    /// Finds sets of identical files: size -> first+last 64 KB -> full SHA-256 (streamed). Cancellable.
    static func find(roots: [URL], minSize: Int64 = 1_000_000,
                     progress: (@Sendable (DuplicateProgress) -> Void)? = nil) async -> [DuplicateGroup] {
        progress?(.init(phase: .collecting, done: 0, total: 0))
        // 1. Same size: only size-collision candidates are ever kept (the rest is dropped while enumerating).
        let sameSize = collect(roots: roots, minSize: max(minSize, 1))
        if Task.isCancelled { return [] }
        let candidates = sameSize.values.map { dedupeHardLinks($0) }.filter { $0.count > 1 }.flatMap { $0 }
        let wholeSize = Int64(sampleSize * 2)

        // 2. Same first+last 64 KB.
        var done = 0
        let quick = await hashAll(candidates, progress: { done += 1; progress?(.init(phase: .quickCheck, done: done, total: candidates.count)) }) {
            partialHash($0.url, size: $0.size)
        }
        if Task.isCancelled { return [] }
        var byQuick: [String: [DuplicateFile]] = [:]
        for (file, h) in quick { if let h { byQuick["\(file.size)-\(h)", default: []].append(file) } }
        byQuick = byQuick.filter { $0.value.count > 1 }

        // 3. Full SHA-256 for groups the quick pass could not settle.
        var groups: [DuplicateGroup] = []
        var needFull: [DuplicateFile] = []
        for (key, files) in byQuick {
            if let size = files.first?.size, size <= wholeSize {
                groups.append(DuplicateGroup(id: key, size: size, files: files))
            } else { needFull.append(contentsOf: files) }
        }
        done = 0
        let full = await hashAll(needFull, progress: { done += 1; progress?(.init(phase: .fullCheck, done: done, total: needFull.count)) }) {
            fullHash($0.url)
        }
        if Task.isCancelled { return [] }
        var byFull: [String: [DuplicateFile]] = [:]
        for (file, h) in full { if let h { byFull["\(file.size)-\(h)", default: []].append(file) } }
        for (key, files) in byFull where files.count > 1 {
            groups.append(DuplicateGroup(id: key, size: files[0].size, files: files))
        }
        for i in groups.indices { groups[i].files.sort { $0.url.path < $1.url.path } }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    // MARK: Stages

    /// Walks the roots and returns only files that share their size with at least one other file (bucketed by size).
    /// Singletons are discarded on the fly, and URLs are rebuilt from their path so no cached resource values stay alive.
    static func collect(roots: [URL], minSize: Int64) -> [Int64: [DuplicateFile]] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                      .creationDateKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        let keySet = Set(keys)
        let libraries = Set(roots.map { $0.appendingPathComponent("Library").resolvingSymlinksInPath().path })
        // Overlapping roots (e.g. ~/Documents and ~/Documents/Work) would list files twice.
        let needsDedupe = roots.count > 1
        var seen = Set<String>()
        var first: [Int64: DuplicateFile] = [:]
        var multi: [Int64: [DuplicateFile]] = [:]

        for root in roots {
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                         errorHandler: { _, _ in true }) else { continue }
            func visit(_ url: URL) {
                if url.lastPathComponent == "Library", libraries.contains(url.resolvingSymlinksInPath().path) { e.skipDescendants(); return }
                guard let v = try? url.resourceValues(forKeys: keySet),
                      v.isRegularFile == true, v.isSymbolicLink != true else { return }
                if let status = v.ubiquitousItemDownloadingStatus, status != .current { return }
                let size = Int64(v.fileSize ?? 0)
                guard size >= minSize else { return }
                let path = url.standardizedFileURL.path
                if needsDedupe, !seen.insert(path).inserted { return }
                let file = DuplicateFile(url: URL(fileURLWithPath: path), size: size,
                                         created: v.creationDate, modified: v.contentModificationDate)
                if multi[size] != nil { multi[size]!.append(file) }
                else if let f = first.removeValue(forKey: size) { multi[size] = [f, file] }
                else { first[size] = file }
            }
            var finished = false
            while !finished {
                if Task.isCancelled { return multi }
                autoreleasepool {
                    for _ in 0..<256 {
                        guard let url = e.nextObject() as? URL else { finished = true; return }
                        visit(url)
                    }
                }
            }
        }
        return multi
    }

    /// Hard links to the same inode are not real duplicates (deleting one frees nothing).
    static func dedupeHardLinks(_ files: [DuplicateFile]) -> [DuplicateFile] {
        var seen = Set<String>()
        return files.filter {
            var st = stat()
            guard stat($0.url.path, &st) == 0 else { return true }
            return seen.insert("\(st.st_dev)-\(st.st_ino)").inserted
        }
    }

    /// Bounded-concurrency hashing; `progress` runs serially in the caller's context.
    private static func hashAll(_ files: [DuplicateFile], progress: () -> Void,
                                work: @escaping @Sendable (DuplicateFile) -> String?) async -> [(DuplicateFile, String?)] {
        var results: [(DuplicateFile, String?)] = []
        await withTaskGroup(of: (DuplicateFile, String?).self) { group in
            var it = files.makeIterator()
            for _ in 0..<concurrency {
                if let f = it.next() { group.addTask { (f, Task.isCancelled ? nil : work(f)) } }
            }
            while let r = await group.next() {
                results.append(r)
                progress()
                if Task.isCancelled { group.cancelAll(); continue }
                if let f = it.next() { group.addTask { (f, Task.isCancelled ? nil : work(f)) } }
            }
        }
        return results
    }

    // MARK: Hashing

    /// SHA-256 of the first and last 64 KB (the whole file when it is small enough).
    static func partialHash(_ url: URL, size: Int64) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        do {
            if size <= Int64(sampleSize * 2) {
                if let d = try fh.readToEnd() { hasher.update(data: d) }
            } else {
                if let d = try fh.read(upToCount: sampleSize) { hasher.update(data: d) }
                try fh.seek(toOffset: UInt64(size) - UInt64(sampleSize))
                if let d = try fh.read(upToCount: sampleSize) { hasher.update(data: d) }
            }
        } catch { return nil }
        return hex(hasher.finalize())
    }

    /// SHA-256 streamed in 1 MB chunks (constant memory). Returns nil if cancelled or unreadable.
    static func fullHash(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        do {
            while true {
                if Task.isCancelled { return nil }
                let ok: Bool = try autoreleasepool {
                    guard let d = try fh.read(upToCount: chunkSize), !d.isEmpty else { return false }
                    hasher.update(data: d)
                    return true
                }
                if !ok { break }
            }
        } catch { return nil }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Which copy survives "Smart select".
enum DuplicateSelection {
    /// Prefers a copy that is not in Downloads, then the oldest one.
    static func keeper(in group: DuplicateGroup) -> DuplicateFile {
        let outside = group.files.filter { !$0.url.path.contains("/Downloads/") }
        let pool = outside.isEmpty ? group.files : outside
        return pool.min { a, b in
            let da = a.created ?? a.modified ?? .distantFuture
            let db = b.created ?? b.modified ?? .distantFuture
            return da == db ? a.url.path < b.url.path : da < db
        }!
    }

    static func smartSelection(_ groups: [DuplicateGroup]) -> Set<URL> {
        var out = Set<URL>()
        for g in groups where g.files.count > 1 {
            let keep = keeper(in: g)
            for f in g.files where f.url != keep.url { out.insert(f.url) }
        }
        return out
    }
}
