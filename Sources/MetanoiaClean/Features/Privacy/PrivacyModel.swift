import SwiftUI
import AppKit

@MainActor
final class PrivacyModel: ObservableObject {
    enum Phase { case idle, scanning, results, cleaning, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var reports: [BrowserReport] = []
    /// Selected rows, keyed "source.category". Empty by default: privacy data is personal.
    @Published var selection: Set<String> = []
    @Published private(set) var runningBundleIDs: Set<String> = []
    @Published private(set) var result: CleanResult?
    @Published private(set) var hasFullDiskAccess = true
    @Published private(set) var entranceDone = false

    private var scanTask: Task<Void, Never>?

    static func key(_ source: PrivacySource, _ category: PrivacyCategory) -> String { "\(source.rawValue).\(category.rawValue)" }

    init() { refreshRunning() }

    func refreshRunning() {
        let ids = RunningApps.bundleIDs()
        if ids != runningBundleIDs { runningBundleIDs = ids }
    }

    /// Keeps the running-browser set current while the view is on screen (cancelled with the view's `.task`).
    func watchRunningApps() async {
        refreshRunning()
        await withTaskGroup(of: Void.self) { group in
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                group.addTask { [weak self] in
                    for await _ in NSWorkspace.shared.notificationCenter.notifications(named: name) {
                        if Task.isCancelled { break }
                        await self?.refreshRunning()
                    }
                }
            }
        }
    }

    func isRunning(_ source: PrivacySource) -> Bool {
        source.bundleID.map { runningBundleIDs.contains($0) } ?? false
    }

    func quit(_ source: PrivacySource) {
        guard let id = source.bundleID else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
    }

    // MARK: Scan

    func startScan() {
        scanTask?.cancel()
        scanTask = Task { await scan() }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        if phase == .scanning { phase = reports.isEmpty ? .idle : .results }
    }

    func scan() async {
        phase = .scanning
        entranceDone = false
        selection = []
        refreshRunning()
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        let fda = hasFullDiskAccess
        let found = await PrivacyScanner.scan(hasFullDiskAccess: fda)
        if Task.isCancelled { phase = reports.isEmpty ? .idle : .results; return }
        reports = found
        phase = .results
    }

    func markEntranceDone() { entranceDone = true }

    // MARK: Selection

    func isSelected(_ source: PrivacySource, _ category: PrivacyCategory) -> Bool {
        selection.contains(Self.key(source, category))
    }

    func toggle(_ source: PrivacySource, _ category: PrivacyCategory) {
        guard !isRunning(source) else { return }
        let k = Self.key(source, category)
        if selection.contains(k) { selection.remove(k) } else { selection.insert(k) }
    }

    /// Items to clean: selected rows of browsers that are NOT running.
    var selectedItems: [ScanItem] {
        var seen = Set<URL>()
        var out: [ScanItem] = []
        for r in reports where !isRunning(r.source) {
            for c in r.categories where c.isSupported && selection.contains(Self.key(r.source, c.category)) {
                for item in c.items where seen.insert(item.url).inserted { out.append(item) }
            }
        }
        return out
    }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Clean

    func cleanSelected() async {
        refreshRunning()
        let items = selectedItems
        guard !items.isEmpty else { return }
        phase = .cleaning
        let res = await Cleaner().clean(items)
        result = res
        let gone = Set(items.filter { !FileManager.default.fileExists(atPath: $0.url.path) }.map(\.url))
        for i in reports.indices {
            for j in reports[i].categories.indices { reports[i].categories[j].items.removeAll { gone.contains($0.url) } }
            reports[i].categories.removeAll { $0.isSupported && $0.items.isEmpty }
        }
        reports.removeAll { $0.categories.isEmpty && !$0.needsFullDiskAccess }
        selection = []
        phase = .done
    }

    func reset() {
        result = nil
        phase = reports.isEmpty ? .idle : .results
    }
}
