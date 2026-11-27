import SwiftUI
import AppKit

@MainActor
final class UninstallerModel: ObservableObject {
    enum Tab { case apps, leftovers }
    enum Sort { case name, size, lastUsed }
    enum Filter { case all, unused, large, appStore }
    enum Phase { case browsing, cleaning, done }

    let home: URL

    @Published var tab: Tab = .apps
    @Published var sort: Sort = .name { didSet { if sort != oldValue { recomputeVisible() } } }
    @Published var filter: Filter = .all { didSet { if filter != oldValue { recomputeVisible() } } }
    @Published var search = "" { didSet { if search != oldValue { recomputeVisible() } } }
    @Published private(set) var apps: [InstalledApp] = [] {
        didSet {
            appIndex = Dictionary(apps.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { a, _ in a })
            recomputeVisible()
        }
    }
    /// Filtered + sorted list shown in the UI; recomputed only when apps, filter, sort or search change.
    @Published private(set) var visibleApps: [InstalledApp] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false

    @Published var selectedApp: InstalledApp?
    @Published var leftovers: [ScanItem] = []
    @Published private(set) var isFindingLeftovers = false
    @Published private(set) var appIsRunning = false

    @Published var orphans: [ScanItem] = []
    @Published private(set) var isScanningOrphans = false
    @Published private(set) var orphansScanned = false

    @Published var phase: Phase = .browsing
    @Published var result: CleanResult?
    /// nil for flows that do not remove an app; false when the app bundle itself could not be removed.
    @Published private(set) var appRemoved: Bool?
    @Published private(set) var removalIssue: RemovalIssue?
    @Published private(set) var removedApp: InstalledApp?
    @Published var entranceDone = false

    private var appIndex: [URL: Int] = [:]
    private var runningWatchers: [Task<Void, Never>] = []
    private var installedIDs = InstalledIDs(ids: [])
    private var loadTask: Task<Void, Never>?
    private var leftoverTask: Task<Void, Never>?
    private var orphanTask: Task<Void, Never>?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    // MARK: Apps list

    private func recomputeVisible() {
        visibleApps = Self.computeVisible(apps: apps, filter: filter, search: search, sort: sort)
    }

    nonisolated static func computeVisible(apps: [InstalledApp], filter: Filter, search: String, sort: Sort) -> [InstalledApp] {
        var list = apps
        switch filter {
        case .all: break
        case .unused: list = list.filter(\.isUnused)
        case .large: list = list.filter(\.isLarge)
        case .appStore: list = list.filter(\.isAppStore)
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.bundleID?.localizedCaseInsensitiveContains(q) ?? false) }
        }
        switch sort {
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .size: list.sort { $0.size > $1.size }
        case .lastUsed: list.sort { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
        return list
    }

    /// Selects the app at `url` (drag and drop). Only apps in the scanned list qualify; excluded ones never are listed.
    @discardableResult
    func selectApp(at url: URL) -> Bool {
        let key = url.standardizedFileURL
        guard url.pathExtension.lowercased() == "app",
              let i = appIndex[key] ?? appIndex[url] else { return false }
        tab = .apps
        select(apps[i])
        return true
    }

    func loadIfNeeded() { if !hasLoaded && !isLoading { reload() } }

    func reload() {
        loadTask?.cancel()
        isLoading = true
        let home = self.home
        loadTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) { AppScanner.scan(home: home) }.value
            guard let self, !Task.isCancelled else { return }
            self.apps = scanned.apps
            self.installedIDs = scanned.ids
            self.hasLoaded = true
            self.isLoading = false
            // Sizes arrive progressively so the list is usable immediately.
            let urls = scanned.apps.map(\.url)
            var index = 0
            while index < urls.count, !Task.isCancelled {
                let chunk = Array(urls[index..<min(index + 12, urls.count)])
                let sizes = await SizeCalculator.sizes(of: chunk)
                if Task.isCancelled { return }
                var updated = self.apps
                for (url, size) in zip(chunk, sizes) {
                    if let i = self.appIndex[url], i < updated.count, updated[i].url == url { updated[i].size = size }
                    if self.selectedApp?.url == url { self.selectedApp?.size = size }
                }
                self.apps = updated
                index += chunk.count
            }
        }
    }

    // MARK: Selected app

    func select(_ app: InstalledApp) {
        selectedApp = app
        leftovers = []
        isFindingLeftovers = true
        refreshRunning()
        watchRunning()
        leftoverTask?.cancel()
        let home = self.home
        leftoverTask = Task { [weak self] in
            let names = [app.name, app.url.deletingPathExtension().lastPathComponent]
            let found = await Task.detached(priority: .userInitiated) {
                LeftoverFinder(home: home).find(bundleID: app.bundleID, names: names)
            }.value
            let items = await Self.makeItems(found, owner: app.bundleID, selectUnambiguous: true)
            guard let self, !Task.isCancelled, self.selectedApp?.url == app.url else { return }
            self.leftovers = items
            self.isFindingLeftovers = false
        }
    }

    func backToList() {
        leftoverTask?.cancel()
        stopWatchingRunning()
        selectedApp = nil
        leftovers = []
        isFindingLeftovers = false
    }

    func refreshRunning() {
        let running = selectedApp?.bundleID.map { RunningApps.isRunning(bundleID: $0) } ?? false
        if running != appIsRunning { appIsRunning = running }
    }

    /// Follows app launch/quit notifications instead of polling.
    private func watchRunning() {
        stopWatchingRunning()
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        runningWatchers = names.map { name in
            Task { [weak self] in
                for await _ in NSWorkspace.shared.notificationCenter.notifications(named: name) {
                    if Task.isCancelled { break }
                    self?.refreshRunning()
                }
            }
        }
    }

    private func stopWatchingRunning() {
        runningWatchers.forEach { $0.cancel() }
        runningWatchers = []
    }

    func quitSelectedApp() {
        guard let id = selectedApp?.bundleID else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
    }

    func toggle(_ item: ScanItem) {
        if let i = leftovers.firstIndex(where: { $0.id == item.id }) { leftovers[i].isSelected.toggle() }
    }

    var selectedLeftovers: [ScanItem] { leftovers.filter(\.isSelected) }
    var uninstallSize: Int64 { (selectedApp?.size ?? 0) + selectedLeftovers.reduce(0) { $0 + $1.size } }
    var leftoversSelection: ScanCategory.SelectionState {
        let n = selectedLeftovers.count
        return n == 0 ? .none : (n == leftovers.count ? .all : .some)
    }
    func toggleAllLeftovers() {
        let value = leftoversSelection != .all
        for i in leftovers.indices { leftovers[i].isSelected = value }
    }

    // MARK: Uninstall

    func uninstall() async {
        guard let app = selectedApp else { return }
        refreshRunning()
        guard !appIsRunning else { return }
        phase = .cleaning
        let guardRail = UninstallGuard(home: home, appURL: app.url)
        let issues = RemovalIssueBox()
        let cleaner = guardRail.cleaner(issues: issues)
        let appItem = ScanItem(url: app.url, size: app.size, kind: .package, name: app.name, ownerBundleID: app.bundleID)
        // The app goes first: if it cannot be moved (e.g. owned by root) its data stays untouched.
        var total = await cleaner.clean([appItem])
        let appMoved = total.trashedCount == 1
        if appMoved, !selectedLeftovers.isEmpty {
            let more = await cleaner.clean(selectedLeftovers)
            total.freedBytes += more.freedBytes
            total.trashedCount += more.trashedCount
            total.skippedBySafety += more.skippedBySafety
            total.failures += more.failures
        }
        result = total
        appRemoved = appMoved
        removedApp = app
        removalIssue = appMoved ? nil : (issues.issue ?? total.failures.first.map { .failed($0.reason) })
        phase = .done
        if appMoved { apps.removeAll { $0.url == app.url } }
    }

    // MARK: Leftovers tab

    func scanOrphansIfNeeded() {
        guard !orphansScanned, !isScanningOrphans else { return }
        scanOrphans()
    }

    func scanOrphans() {
        orphanTask?.cancel()
        isScanningOrphans = true
        let home = self.home
        orphanTask = Task { [weak self] in
            guard let self else { return }
            if !self.hasLoaded {   // need the installed ids first
                let scanned = await Task.detached(priority: .userInitiated) { AppScanner.scan(home: home) }.value
                self.installedIDs = scanned.ids
            }
            let ids = self.installedIDs
            let found = await Task.detached(priority: .userInitiated) {
                LeftoverFinder(home: home).orphans { ids.contains($0) }
            }.value
            let items = await Self.makeItems(found, owner: nil, selectUnambiguous: false)
            guard !Task.isCancelled else { return }
            self.orphans = items
            self.isScanningOrphans = false
            self.orphansScanned = true
        }
    }

    var selectedOrphans: [ScanItem] { orphans.filter(\.isSelected) }
    var orphansSize: Int64 { selectedOrphans.reduce(0) { $0 + $1.size } }
    func toggleOrphan(_ item: ScanItem) {
        if let i = orphans.firstIndex(where: { $0.id == item.id }) { orphans[i].isSelected.toggle() }
    }

    func cleanOrphans() async {
        let items = selectedOrphans
        guard !items.isEmpty else { return }
        phase = .cleaning
        appRemoved = nil
        removalIssue = nil
        result = await Cleaner().clean(items)
        phase = .done
        let gone = Set(items.map(\.url))
        orphans.removeAll { gone.contains($0.url) }
    }

    func finish() {
        phase = .browsing
        result = nil
        appRemoved = nil
        removalIssue = nil
        removedApp = nil
        if selectedApp != nil && !apps.contains(where: { $0.url == selectedApp?.url }) { backToList() }
        else if let app = selectedApp { select(app) }
    }

    // MARK: Helpers

    nonisolated private static func makeItems(_ found: [Leftover], owner: String?, selectUnambiguous: Bool) async -> [ScanItem] {
        let sizes = await SizeCalculator.sizes(of: found.map(\.url))
        var items: [ScanItem] = []
        for (l, size) in zip(found, sizes) {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: l.url.path, isDirectory: &isDir)
            items.append(ScanItem(url: l.url, size: size,
                                  isSelected: selectUnambiguous && !l.isAmbiguous,
                                  kind: isDir.boolValue ? .directory : .file,
                                  name: l.url.lastPathComponent,
                                  note: l.location, ownerBundleID: owner))
        }
        return items.sorted { $0.size > $1.size }
    }
}
