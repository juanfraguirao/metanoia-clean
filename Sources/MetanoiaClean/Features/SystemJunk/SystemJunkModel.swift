import SwiftUI

@MainActor
final class SystemJunkModel: ObservableObject {
    enum Phase { case idle, scanning, results, cleaning, done }

    @Published private(set) var phase: Phase = .idle
    @Published var categories: [ScanCategory] = []
    @Published private(set) var currentStep = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var result: CleanResult?
    @Published var expanded: Set<String> = []
    /// True once the staggered entrance of results played (don't replay when navigating back).
    @Published var entranceDone = false
    @Published private(set) var hasFullDiskAccess = true

    private var scanTask: Task<Void, Never>?
    /// Bumped whenever a scan starts or is cancelled: a stale scan never writes state after that.
    private var generation = 0

    var totalSize: Int64 { categories.reduce(0) { $0 + $1.totalSize } }
    var selectedSize: Int64 { categories.reduce(0) { $0 + $1.selectedSize } }
    var selectedItems: [ScanItem] { categories.flatMap(\.selectedItems) }
    var isScanning: Bool { phase == .scanning }

    // MARK: Scan

    /// Starts a scan, replacing any running one. The model is the single owner of scans.
    @discardableResult
    private func beginScan() -> Task<Void, Never> {
        let old = scanTask
        old?.cancel()
        generation &+= 1
        let gen = generation
        phase = .scanning
        progress = 0
        currentStep = L("scan.starting")
        entranceDone = false
        let task = Task { [weak self] in
            await old?.value          // never two scans in flight
            await self?.run(gen)
        }
        scanTask = task
        return task
    }

    /// Fire-and-forget scan, cancellable with `cancelScan()`.
    func startScan() { beginScan() }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        generation &+= 1
        if phase == .scanning { phase = categories.isEmpty ? .idle : .results }
    }

    /// Awaitable scan (used by Smart Scan). Cancelling the caller cancels the scan.
    func scan() async {
        let task = beginScan()
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(_ gen: Int) async {
        guard gen == generation else { return }
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        let found = await SystemJunkScanner().scan { [weak self] titleKey, done, total in
            Task { @MainActor [weak self] in
                guard let self, self.generation == gen, self.phase == .scanning else { return }
                self.currentStep = L("scan.scanning", L(titleKey))
                self.progress = Double(done) / Double(max(total, 1))
            }
        }
        guard gen == generation else { return }          // superseded or cancelled: write nothing
        if Task.isCancelled { phase = categories.isEmpty ? .idle : .results; return }
        categories = found
        expanded = []
        progress = 1
        phase = .results
    }

    // MARK: Selection

    func toggleCategory(_ id: String) {
        guard let i = categories.firstIndex(where: { $0.id == id }) else { return }
        let select = categories[i].selectionState != .all
        for j in categories[i].items.indices { categories[i].items[j].isSelected = select }
    }

    func toggleItem(category id: String, item: ScanItem) {
        guard let i = categories.firstIndex(where: { $0.id == id }),
              let j = categories[i].items.firstIndex(where: { $0.id == item.id }) else { return }
        categories[i].items[j].isSelected.toggle()
    }

    func toggleExpanded(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    // MARK: Clean

    func cleanSelected() async {
        let items = selectedItems
        guard !items.isEmpty, phase != .cleaning else { return }
        // Cleaning wins over a scan still running.
        scanTask?.cancel(); scanTask = nil; generation &+= 1
        phase = .cleaning
        let res = await Cleaner().clean(items)
        result = res
        // Drop cleaned items from the list.
        let gone = Set(items.filter { FileManager.default.fileExists(atPath: $0.url.path) == false }.map(\.url))
        for i in categories.indices { categories[i].items.removeAll { gone.contains($0.url) } }
        categories.removeAll { $0.isEmpty }
        phase = .done
    }

    func reset() {
        result = nil
        phase = categories.isEmpty ? .idle : .results
    }
}
