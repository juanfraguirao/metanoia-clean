import SwiftUI
import AppKit

final class DuplicateProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = DuplicateProgress(phase: .collecting, done: 0, total: 0)
    func set(_ p: DuplicateProgress) { lock.lock(); value = p; lock.unlock() }
    func get() -> DuplicateProgress { lock.lock(); defer { lock.unlock() }; return value }
}

@MainActor
final class DuplicatesModel: ObservableObject {
    enum Phase { case idle, scanning, results, cleaning, done }
    struct Folder: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        var isOn: Bool
    }

    @Published private(set) var phase: Phase = .idle
    @Published var folders: [Folder]
    @Published var includeSmall = false
    @Published private(set) var groups: [DuplicateGroup] = []
    /// Selected copies per group id (the source of truth; groups only ever see their own small set).
    @Published private(set) var selectedByGroup: [String: Set<URL>] = [:]
    @Published private(set) var selectedSize: Int64 = 0
    @Published private(set) var selectedCount = 0
    @Published var expanded: Set<String> = []
    /// Entrance choreography already played for the current scan.
    @Published var entranceDone = false
    @Published private(set) var progress = DuplicateProgress(phase: .collecting, done: 0, total: 0)
    @Published private(set) var result: CleanResult?
    @Published private(set) var hasFullDiskAccess = true

    private var scanTask: Task<Void, Never>?
    private(set) var generation = SpaceGeneration()

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        folders = ["Downloads", "Desktop", "Documents", "Pictures"].map {
            Folder(url: home.appendingPathComponent($0, isDirectory: true), isOn: $0 == "Downloads")
        }.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    var activeFolders: [URL] { folders.filter(\.isOn).map(\.url) }
    var totalWasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }
    var progressFraction: Double { progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0 }
    var hasSelection: Bool { selectedCount > 0 }

    /// Every selected URL (flattened view of `selectedByGroup`).
    var selection: Set<URL> { selectedByGroup.values.reduce(into: Set<URL>()) { $0.formUnion($1) } }
    var selectedFiles: [DuplicateFile] {
        groups.flatMap { g in g.files.filter { selectedByGroup[g.id]?.contains($0.url) == true } }
    }

    // MARK: Folders

    func toggleFolder(_ f: Folder) {
        if let i = folders.firstIndex(of: f) { folders[i].isOn.toggle() }
    }

    /// Adds dropped / picked folders (non-folders are ignored; duplicates are switched on instead).
    func addFolders(_ urls: [URL]) {
        for raw in urls {
            let url = raw.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if let i = folders.firstIndex(where: { $0.url.standardizedFileURL == url }) { folders[i].isOn = true }
            else { folders.append(Folder(url: url, isOn: true)) }
        }
    }

    // MARK: Scan

    func startScan(roots override: [URL]? = nil) {
        let roots = override ?? activeFolders
        guard !roots.isEmpty else { return }
        scanTask?.cancel()
        let token = generation.next()
        groups = []; expanded = []
        entranceDone = false
        setSelection([:])
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        progress = .init(phase: .collecting, done: 0, total: 0)
        phase = .scanning
        let minSize: Int64 = includeSmall ? 1 : 1_000_000
        let box = DuplicateProgressBox()
        scanTask = Task { [weak self] in
            // UI polls the progress box (10 updates/s) instead of being flooded by the workers.
            // The ticker belongs to this scan's generation: an old scan can never repaint a newer one.
            let ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard let self, self.generation.isCurrent(token), self.phase == .scanning else { return }
                    let p = box.get()
                    if self.progress != p { self.progress = p }
                }
            }
            let worker = Task.detached(priority: .userInitiated) {
                await DuplicateFinder.find(roots: roots, minSize: minSize) { box.set($0) }
            }
            let found = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel(); ticker.cancel() }
            ticker.cancel()
            guard let self, !Task.isCancelled, self.generation.isCurrent(token) else { return }
            self.groups = found
            self.phase = .results
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        generation.next()
        phase = groups.isEmpty ? .idle : .results
    }

    /// Test helper: waits for the latest scan task.
    func waitForScan() async { await scanTask?.value }

    // MARK: Selection (always keeps at least one copy per group; every check is O(1))

    func canSelect(_ file: DuplicateFile, in group: DuplicateGroup) -> Bool {
        let selected = selectedByGroup[group.id]
        if selected?.contains(file.url) == true { return true }
        return (selected?.count ?? 0) < group.files.count - 1
    }

    func toggle(_ file: DuplicateFile, in group: DuplicateGroup) {
        var set = selectedByGroup[group.id] ?? []
        if set.remove(file.url) != nil {
            selectedSize -= group.size; selectedCount -= 1
        } else if set.count < group.files.count - 1 {
            set.insert(file.url)
            selectedSize += group.size; selectedCount += 1
        } else { return }
        selectedByGroup[group.id] = set.isEmpty ? nil : set
    }

    /// Keeps `file` and selects every other copy of the group.
    func keepOnly(_ file: DuplicateFile, in group: DuplicateGroup) {
        guard group.files.contains(where: { $0.url == file.url }) else { return }
        var next = selectedByGroup
        next[group.id] = Set(group.files.map(\.url).filter { $0 != file.url })
        setSelection(next, extra: group)
    }

    func smartSelect() {
        var next: [String: Set<URL>] = [:]
        for g in groups where g.files.count > 1 {
            let keep = DuplicateSelection.keeper(in: g)
            next[g.id] = Set(g.files.map(\.url).filter { $0 != keep.url })
        }
        setSelection(next)
    }

    func clearSelection() { setSelection([:]) }

    func toggleExpanded(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    /// Replaces the selection and recomputes the stored totals.
    private func setSelection(_ next: [String: Set<URL>], extra: DuplicateGroup? = nil) {
        selectedByGroup = next
        var sizes = Dictionary(groups.map { ($0.id, $0.size) }, uniquingKeysWith: { a, _ in a })
        if let extra { sizes[extra.id] = extra.size }
        selectedCount = next.values.reduce(0) { $0 + $1.count }
        selectedSize = next.reduce(0) { $0 + Int64($1.value.count) * (sizes[$1.key] ?? 0) }
    }

    // MARK: Clean

    func cleanSelected() async {
        let chosen = selectedFiles
        guard !chosen.isEmpty else { return }
        phase = .cleaning
        let items = chosen.map { ScanItem(url: $0.url, size: $0.size, isSelected: true, kind: .file) }
        result = await Cleaner().clean(items)
        let gone = Set(chosen.map(\.url).filter { !FileManager.default.fileExists(atPath: $0.path) })
        for i in groups.indices { groups[i].files.removeAll { gone.contains($0.url) } }
        groups.removeAll { $0.files.count < 2 }
        var next: [String: Set<URL>] = [:]
        for g in groups { let s = (selectedByGroup[g.id] ?? []).subtracting(gone); if !s.isEmpty { next[g.id] = s } }
        setSelection(next)
        phase = .done
    }

    func reset() {
        result = nil
        phase = groups.isEmpty ? .idle : .results
    }
}
