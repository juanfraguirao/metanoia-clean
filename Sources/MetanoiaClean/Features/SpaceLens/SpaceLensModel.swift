import SwiftUI
import AppKit

struct SpaceNode: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case item, free, other, merged }
    let id: String
    let url: URL?
    let name: String
    var size: Int64 { didSet { sizeText = SizeFormat.string(size) } }
    let isDirectory: Bool
    let isPackage: Bool
    let isProtected: Bool
    let kind: Kind
    var isPending: Bool
    /// Pre-formatted once whenever `size` changes (tiles and rows draw it on every pass).
    private(set) var sizeText: String
    /// size / largest sibling, set when the list is published (drives the fixed-width bars).
    var fraction: Double = 0
    /// For `.merged` tiles: how many items were folded in.
    var mergedCount = 0

    init(id: String, url: URL?, name: String, size: Int64, isDirectory: Bool, isPackage: Bool,
         isProtected: Bool, kind: Kind, isPending: Bool) {
        self.id = id; self.url = url; self.name = name; self.size = size
        self.isDirectory = isDirectory; self.isPackage = isPackage; self.isProtected = isProtected
        self.kind = kind; self.isPending = isPending
        sizeText = SizeFormat.string(size)
    }

    var isSelectable: Bool { kind == .item && !isProtected && url != nil }
    var canEnter: Bool { kind == .item && isDirectory && url != nil }

    /// Keeps the first `limit` nodes (already sorted by size) and folds the tail into one "N smaller items" tile.
    static func mergedTiles(_ sorted: [SpaceNode], limit: Int, label: (Int) -> String) -> [SpaceNode] {
        guard sorted.count > limit + 1 else { return sorted }
        let tail = sorted[limit...]
        let total = tail.reduce(Int64(0)) { $0 + max($1.size, 0) }
        var tile = SpaceNode(id: "#merged", url: nil, name: label(tail.count), size: total, isDirectory: false,
                             isPackage: false, isProtected: true, kind: .merged, isPending: false)
        tile.mergedCount = tail.count
        return Array(sorted[..<limit]) + [tile]
    }
}

/// Which node the pointer is over. Lives outside `SpaceLensModel` so a mouse move only redraws the
/// small views that observe it (the tile highlight and the list rows), never the whole screen.
@MainActor
final class SpaceHover: ObservableObject {
    @Published var id: String?
}

enum SpaceLensScanner {
    /// Top-level folders skipped in the "Macintosh HD" overview (virtual, mounted volumes or firmlink duplicates).
    static let volumeSkips: Set<String> = ["dev", "Volumes", "cores", "net", "home", "System", "Network"]

    /// Lists the children of a folder; folder sizes are left pending (0). Throws when unreadable.
    static func list(_ url: URL, policy: SafetyPolicy = .shared) throws -> [SpaceNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])
        let atRoot = url.path == "/"
        var out: [SpaceNode] = []
        for u in urls {
            if atRoot && volumeSkips.contains(u.lastPathComponent) { continue }
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
            let isDir = v.isDirectory == true
            let size = isDir ? 0 : Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            out.append(SpaceNode(id: u.path, url: u, name: u.lastPathComponent, size: size, isDirectory: isDir,
                                 isPackage: v.isPackage == true, isProtected: !policy.isAllowed(u),
                                 kind: .item, isPending: isDir))
        }
        return out
    }

    static func capacity() -> (total: Int64, available: Int64)? {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                                        .volumeAvailableCapacityForImportantUsageKey])
        guard let total = v?.volumeTotalCapacity, let avail = v?.volumeAvailableCapacityForImportantUsage else { return nil }
        return (Int64(total), Int64(avail))
    }
}

@MainActor
final class SpaceLensModel: ObservableObject {
    enum Phase { case browsing, cleaning, done }

    /// More than this many entries are folded into one "N smaller items" tile in the treemap.
    static let tileLimit = 300
    static let cacheCapacity = 20

    @Published private(set) var phase: Phase = .browsing
    /// Breadcrumb: first element is the chosen root, last is the folder on screen.
    @Published private(set) var trail: [URL]
    @Published private(set) var nodes: [SpaceNode] = []
    /// Treemap input: `nodes` capped at `tileLimit` + one merged tile. `tilesRevision` bumps on every change
    /// so the layout can be memoised.
    @Published private(set) var tiles: [SpaceNode] = []
    @Published private(set) var tilesRevision = 0
    @Published private(set) var maxSize: Int64 = 1
    @Published private(set) var totalSize: Int64 = 0
    @Published private(set) var isLoading = false
    @Published private(set) var loadFailed = false
    @Published private(set) var capacity: (total: Int64, available: Int64)?
    @Published var selection: Set<String> = []
    @Published private(set) var result: CleanResult?
    @Published private(set) var hasFullDiskAccess = true
    let hover = SpaceHover()

    private var cache = SpaceLRU<URL, [SpaceNode]>(capacity: SpaceLensModel.cacheCapacity)
    private var loadTask: Task<Void, Never>?
    private(set) var loadGeneration = SpaceGeneration()
    private let home = FileManager.default.homeDirectoryForCurrentUser

    init() {
        trail = [FileManager.default.homeDirectoryForCurrentUser]
        capacity = SpaceLensScanner.capacity()
    }

    var current: URL { trail.last ?? home }
    var canGoUp: Bool { trail.count > 1 }
    var isVolumeRoot: Bool { trail.first?.path == "/" }
    var selectedNodes: [SpaceNode] { nodes.filter { selection.contains($0.id) && $0.isSelectable } }
    var selectedSize: Int64 { selectedNodes.reduce(0) { $0 + $1.size } }
    var cachedFolderCount: Int { cache.count }

    // MARK: Navigation

    func start() { if nodes.isEmpty && !isLoading { load(current) } }

    /// Reload the current folder ignoring the cache.
    func reload() {
        cache = SpaceLRU(capacity: Self.cacheCapacity)
        load(current)
    }

    func setRoot(_ url: URL) {
        trail = [url]
        selection = []
        capacity = SpaceLensScanner.capacity()
        load(url)
    }

    func enter(_ node: SpaceNode) {
        guard node.canEnter, let url = node.url else { return }
        trail.append(url)
        selection = []
        hover.id = nil
        load(url)
    }

    func goUp() { if canGoUp { goTo(trail.count - 2) } }

    func goTo(_ index: Int) {
        guard index >= 0, index < trail.count - 1 else { return }
        trail.removeSubrange((index + 1)...)
        selection = []
        hover.id = nil
        load(current)
    }

    /// Test helper: waits for the latest load.
    func waitForLoad() async { await loadTask?.value }

    // MARK: Publishing

    private func publish(_ list: [SpaceNode]) {
        var sorted = list.sorted { $0.size > $1.size }
        let top = max(sorted.first?.size ?? 1, 1)
        for i in sorted.indices { sorted[i].fraction = Double(max(sorted[i].size, 0)) / Double(top) }
        maxSize = top
        totalSize = sorted.reduce(0) { $0 + ($1.kind == .free ? 0 : $1.size) }
        nodes = sorted
        tiles = SpaceNode.mergedTiles(sorted, limit: Self.tileLimit) { LP("lens.smaller", $0) }
        tilesRevision &+= 1
    }

    // MARK: Loading (progressive, cancellable, generation-guarded)

    private func load(_ url: URL) {
        loadTask?.cancel()
        let token = loadGeneration.next()
        loadFailed = false
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        if let cached = cache.value(for: url) { publish(cached); isLoading = false; return }
        publish([])
        isLoading = true
        loadTask = Task { [weak self] in await self?.run(url, token: token) }
    }

    private func run(_ url: URL, token: Int) async {
        let listed: [SpaceNode]? = await Task.detached(priority: .userInitiated) { try? SpaceLensScanner.list(url) }.value
        guard !Task.isCancelled, loadGeneration.isCurrent(token) else { return }
        guard var working = listed else { loadFailed = true; isLoading = false; return }
        publish(working)

        var dirty = false
        // Throttle: publish at most 10 times per second. The ticker is bound to this load's token and is
        // cancelled with it, so an old folder can never repaint over the new one.
        let ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, self.loadGeneration.isCurrent(token) else { return }
                if dirty { dirty = false; self.publish(working) }
            }
        }
        defer { ticker.cancel() }

        let pending = working.indices.filter { working[$0].isPending }
        await withTaskCancellationHandler {
            await withTaskGroup(of: (Int, Int64).self) { group in
                var it = pending.makeIterator()
                for _ in 0..<6 {
                    if let i = it.next(), let u = working[i].url {
                        group.addTask { (i, SpaceFS.directorySize(u)) }
                    }
                }
                while let (i, size) = await group.next() {
                    if Task.isCancelled || !loadGeneration.isCurrent(token) { group.cancelAll(); break }
                    working[i].size = size
                    working[i].isPending = false
                    dirty = true
                    if let j = it.next(), let u = working[j].url {
                        group.addTask { (j, SpaceFS.directorySize(u)) }
                    }
                }
            }
        } onCancel: { ticker.cancel() }
        guard !Task.isCancelled, loadGeneration.isCurrent(token) else { return }

        if url.path == "/", let cap = SpaceLensScanner.capacity() {
            let used = cap.total - cap.available
            let known = working.reduce(0) { $0 + $1.size }
            if used > known {
                working.append(SpaceNode(id: "#other", url: nil, name: L("lens.other"), size: used - known,
                                         isDirectory: false, isPackage: false, isProtected: true, kind: .other, isPending: false))
            }
            working.append(SpaceNode(id: "#free", url: nil, name: L("lens.free"), size: cap.available,
                                     isDirectory: false, isPackage: false, isProtected: true, kind: .free, isPending: false))
        }
        publish(working)
        cache.set(nodes, for: url)
        isLoading = false
    }

    // MARK: Selection & clean

    func toggle(_ node: SpaceNode) {
        guard node.isSelectable else { return }
        if selection.contains(node.id) { selection.remove(node.id) } else { selection.insert(node.id) }
    }

    /// Selects only `node` (used by the context menu's "Move to Trash…").
    func selectOnly(_ node: SpaceNode) {
        guard node.isSelectable else { return }
        selection = [node.id]
    }

    func cleanSelected() async {
        let chosen = selectedNodes
        guard !chosen.isEmpty else { return }
        phase = .cleaning
        let items = chosen.compactMap { n in
            n.url.map { ScanItem(url: $0, size: n.size, isSelected: true, kind: n.isDirectory ? .directory : .file, name: n.name) }
        }
        result = await Cleaner().clean(items)
        selection = []
        cache.removeAll()
        phase = .done
    }

    func reset() {
        result = nil
        phase = .browsing
        load(current)
    }
}
