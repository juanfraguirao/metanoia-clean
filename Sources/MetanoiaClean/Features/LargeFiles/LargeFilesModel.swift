import SwiftUI
import UniformTypeIdentifiers

enum LargeFileKind: String, CaseIterable, Sendable {
    case video, archive, diskImage, installer, other

    var titleKey: String { "large.kind.\(rawValue)" }
    /// Localized title, resolved once (used as the Kind column sort key).
    var title: String { Self.titles[self] ?? rawValue }
    private static let titles: [LargeFileKind: String] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, L($0.titleKey)) })
    var icon: String {
        switch self {
        case .video: return "film"
        case .archive: return "archivebox"
        case .diskImage: return "externaldrive"
        case .installer: return "shippingbox"
        case .other: return "doc"
        }
    }

    static func classify(_ url: URL) -> LargeFileKind {
        let ext = url.pathExtension.lowercased()
        if ["dmg", "iso", "sparseimage", "sparsebundle"].contains(ext) { return .diskImage }
        if ["pkg", "mpkg"].contains(ext) { return .installer }
        if ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"].contains(ext) { return .archive }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .diskImage) { return .diskImage }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .archive) { return .archive }
        }
        return .other
    }
}

struct LargeFile: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let size: Int64
    let kind: LargeFileKind
    let isPackage: Bool
    let modified: Date?
    let lastOpened: Date?
    // Precomputed once at scan time (the Table reads them per cell / per sort).
    let name: String
    let folder: String
    let searchKey: String
    let kindTitle: String
    let lastUsed: Date?
    let lastUsedSort: Date
    let isOld: Bool

    init(url: URL, size: Int64, kind: LargeFileKind, isPackage: Bool, modified: Date?, lastOpened: Date?) {
        self.url = url; self.size = size; self.kind = kind; self.isPackage = isPackage
        self.modified = modified; self.lastOpened = lastOpened
        name = url.lastPathComponent
        folder = SpaceFS.abbreviated(url.deletingLastPathComponent().path)
        searchKey = (name + "\n" + folder).lowercased()
        kindTitle = kind.title
        // Last time the user touched it (opened, else modified).
        lastUsed = lastOpened ?? modified
        lastUsedSort = lastUsed ?? .distantPast
        if let d = lastUsed, let cutoff = Calendar.current.date(byAdding: .year, value: -1, to: Date()) { isOld = d < cutoff }
        else { isOld = false }
    }
}

enum LargeFileScanner {
    static let batchSize = 256

    /// Synchronous walk (call off the main thread). Skips ~/Library, hidden items, symlinks and cloud placeholders;
    /// packages (e.g. .app) are reported as one item.
    static func scan(root: URL, minSize: Int64, isCancelled: () -> Bool, emit: (LargeFile) -> Void) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey,
                                      .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
                                      .contentAccessDateKey, .contentModificationDateKey,
                                      .ubiquitousItemDownloadingStatusKey]
        let keySet = Set(keys)
        let skipRoot = root.appendingPathComponent("Library").resolvingSymlinksInPath().path
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                     errorHandler: { _, _ in true }) else { return }

        func visit(_ url: URL) {
            if url.lastPathComponent == "Library", url.resolvingSymlinksInPath().path == skipRoot { e.skipDescendants(); return }
            guard let v = try? url.resourceValues(forKeys: keySet), v.isSymbolicLink != true else { return }
            if v.isPackage == true {
                e.skipDescendants()
                let size = SpaceFS.directorySize(url, isCancelled: isCancelled)
                if size >= minSize {
                    emit(LargeFile(url: url, size: size, kind: LargeFileKind.classify(url), isPackage: true,
                                   modified: v.contentModificationDate, lastOpened: v.contentAccessDate))
                }
                return
            }
            guard v.isRegularFile == true else { return }
            if let status = v.ubiquitousItemDownloadingStatus, status != .current { return }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0)
            guard size >= minSize else { return }
            emit(LargeFile(url: url, size: size, kind: LargeFileKind.classify(url), isPackage: false,
                           modified: v.contentModificationDate, lastOpened: v.contentAccessDate))
        }

        var finished = false
        while !finished {
            if isCancelled() { return }
            // One autorelease pool per batch keeps the temporary URL / resource-value objects from piling up.
            autoreleasepool {
                for _ in 0..<batchSize {
                    guard let url = e.nextObject() as? URL else { finished = true; return }
                    visit(url)
                }
            }
        }
    }
}

@MainActor
final class LargeFilesModel: ObservableObject {
    enum Phase { case idle, scanning, results, cleaning, done }

    static let thresholds: [Int64] = [50, 100, 500, 1000].map { $0 * 1_000_000 }
    /// "50 MB" ... "1 GB", locale aware.
    static func thresholdLabel(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var visible: [LargeFile] = []
    @Published private(set) var foundCount = 0
    /// Entrance choreography already played for the current scan (not persisted across scans).
    @Published var entranceDone = false
    @Published private(set) var totalSize: Int64 = 0
    @Published private(set) var selectedSize: Int64 = 0
    @Published var selection: Set<URL> = [] { didSet { selectionChanged(from: oldValue) } }
    @Published private(set) var result: CleanResult?
    @Published private(set) var hasFullDiskAccess = true

    @Published var threshold: Int64 = 100_000_000 { didSet { thresholdChanged(from: oldValue) } }
    @Published var kindFilter: Set<LargeFileKind> = [] { didSet { refilter() } }
    @Published var olderThanYear = false { didSet { refilter() } }
    @Published var sortOrder: [KeyPathComparator<LargeFile>] = [KeyPathComparator(\LargeFile.size, order: .reverse)] {
        didSet { sortVisible() }
    }
    /// Debounced (150 ms) before the list is refiltered.
    @Published var search = "" { didSet { searchChanged() } }

    private(set) var items: [LargeFile] = []
    private var index: [URL: LargeFile] = [:]
    private var scannedThreshold: Int64 = 0
    private var scanTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private(set) var generation = SpaceGeneration()

    init() {}

    var selectedItems: [LargeFile] { selection.compactMap { index[$0] } }

    // MARK: Scan

    func startScan(root: URL? = nil) {
        scanTask?.cancel()
        let token = generation.next()
        items = []; index = [:]; visible = []; foundCount = 0; totalSize = 0
        entranceDone = false
        selection = []; selectedSize = 0
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        phase = .scanning
        let minSize = threshold
        scannedThreshold = minSize
        let scanRoot = root ?? FileManager.default.homeDirectoryForCurrentUser
        let buffer = SpaceBuffer<LargeFile>()
        scanTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                LargeFileScanner.scan(root: scanRoot, minSize: minSize,
                                      isCancelled: { Task.isCancelled }, emit: { buffer.append($0) })
                buffer.finish()
            }
            // Throttled UI updates (10/s) while the worker streams results.
            await withTaskCancellationHandler {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    let batch = buffer.drain()
                    if !batch.isEmpty { self?.ingest(batch, generation: token) }
                    if buffer.isFinished { break }
                }
            } onCancel: { worker.cancel() }
            worker.cancel()
            guard let self else { return }
            self.ingest(buffer.drain(), generation: token)
            self.finishScan(generation: token)
        }
    }

    func cancelScan() {
        guard phase == .scanning else { return }
        scanTask?.cancel()
        scanTask = nil
        generation.next()   // anything the cancelled scan still delivers is dropped
        phase = items.isEmpty ? .idle : .results
    }

    /// Test helper: waits for the latest scan task.
    func waitForScan() async { await scanTask?.value }

    /// Appends a batch from the scan started under `generation`. Stale batches are ignored (returns false).
    @discardableResult
    func ingest(_ batch: [LargeFile], generation token: Int) -> Bool {
        guard generation.isCurrent(token), phase == .scanning else { return false }
        guard !batch.isEmpty else { return true }
        items.append(contentsOf: batch)
        for f in batch { index[f.url] = f; totalSize += f.size }
        foundCount = items.count
        let now = batch.filter(matches)
        if !now.isEmpty { visible.append(contentsOf: now); sortVisible() }
        return true
    }

    /// Ends the scan started under `generation` (no-op when a newer scan or a cancel superseded it).
    func finishScan(generation token: Int) {
        guard generation.isCurrent(token), phase == .scanning else { return }
        phase = .results
    }

    private func thresholdChanged(from old: Int64) {
        if (phase == .results || phase == .scanning), threshold < scannedThreshold { startScan(); return }
        refilter()
    }

    // MARK: Filtering

    private var query: String { search.trimmingCharacters(in: .whitespaces).lowercased() }

    private func matches(_ f: LargeFile) -> Bool {
        let q = query
        return f.size >= threshold
            && (kindFilter.isEmpty || kindFilter.contains(f.kind))
            && (!olderThanYear || f.isOld)
            && (q.isEmpty || f.searchKey.contains(q))
    }

    func refilter() {
        visible = items.filter(matches)
        sortVisible()
    }

    private func sortVisible() { visible.sort(using: sortOrder) }

    private func searchChanged() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.refilter()
        }
    }

    // MARK: Selection

    private func selectionChanged(from old: Set<URL>) {
        for u in selection.subtracting(old) { selectedSize += index[u]?.size ?? 0 }
        for u in old.subtracting(selection) { selectedSize -= index[u]?.size ?? 0 }
    }
    func clearSelection() { selection = [] }

    // MARK: Clean

    func cleanSelected() async {
        let chosen = selectedItems
        guard !chosen.isEmpty else { return }
        phase = .cleaning
        let scanItems = chosen.map { ScanItem(url: $0.url, size: $0.size, isSelected: true,
                                              kind: $0.isPackage ? .package : .file, name: $0.name) }
        result = await Cleaner().clean(scanItems)
        let gone = Set(chosen.map(\.url).filter { !FileManager.default.fileExists(atPath: $0.path) })
        items.removeAll { gone.contains($0.url) }
        for u in gone { totalSize -= index[u]?.size ?? 0 }
        selection.subtract(gone)   // while still indexed, so selectedSize drops
        for u in gone { index[u] = nil }
        foundCount = items.count
        refilter()
        phase = .done
    }

    func reset() {
        result = nil
        phase = items.isEmpty ? .idle : .results
    }
}
