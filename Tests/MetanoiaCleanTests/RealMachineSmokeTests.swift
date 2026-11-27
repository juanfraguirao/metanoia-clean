import XCTest
@testable import MetanoiaClean

/// READ-ONLY smoke test against the real home folder. Skipped unless METANOIA_REAL_SCAN=1.
/// Run: METANOIA_REAL_SCAN=1 swift test --filter RealMachineSmokeTests   (also with -c release)
final class RealMachineSmokeTests: XCTestCase {
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let cap: TimeInterval = 90

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METANOIA_REAL_SCAN"] == "1",
                          "Set METANOIA_REAL_SCAN=1 to run")
    }

    /// Runs `body` and cancels it after `seconds`. Returns the result and elapsed time.
    private func timed<T: Sendable>(_ seconds: TimeInterval = 90, _ body: @escaping @Sendable () async -> T) async -> (T, TimeInterval) {
        let start = Date()
        let work = Task.detached { await body() }
        let killer = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); work.cancel() }
        let value = await work.value
        killer.cancel()
        return (value, Date().timeIntervalSince(start))
    }

    private func report(_ module: String, _ detail: String, _ t: TimeInterval) {
        print(String(format: "[SMOKE] %-14@ %@  (%.1fs)", module as NSString, detail as NSString, t))
    }

    func testSystemJunkAllCategories() async {
        let scanner = SystemJunkScanner()
        let running = await RunningApps.snapshot()
        var lines: [String] = []
        let start = Date()
        let cats: [(String, [ScanItem])] = [
            ("userCaches", await scanner.userCaches(running)), ("userLogs", await scanner.userLogs()),
            ("xcode", await scanner.xcode(running)), ("devCaches", await scanner.devCaches()),
            ("browsers", await scanner.browsers(running)), ("mail", await scanner.mailDownloads()),
            ("iosUpdates", await scanner.iosUpdates()),
        ]
        for (n, items) in cats { lines.append("\(n)=\(items.count)/\(SizeFormat.string(items.reduce(0) { $0 + $1.size }))") }
        report("JunkCats", lines.joined(separator: " "), Date().timeIntervalSince(start))

        // Full path the UI calls (SystemJunkModel + SmartScanModel).
        let (full, t) = await timed(cap) { await SystemJunkScanner().scan() }
        report("JunkScan", "\(full.count) categories, \(full.reduce(0) { $0 + $1.items.count }) items, \(SizeFormat.string(full.reduce(0) { $0 + $1.totalSize }))", t)
        XCTAssertFalse(Task.isCancelled)

        // Same path SmartScanModel/SystemJunkModel use (junk + trash in parallel on the main actor).
        let s0 = Date()
        let (junk, trash) = await MainActor.run { (SystemJunkModel(), TrashModel()) }
        async let j: Void = junk.scan()
        async let tr: Void = trash.scan()
        _ = await (j, tr)
        let (cc, sz) = await MainActor.run { (junk.categories.count, junk.totalSize) }
        report("JunkModel", "\(cc) categories, \(SizeFormat.string(sz))", Date().timeIntervalSince(s0))
    }

    func testTrash() async {
        let (snap, t) = await timed(cap) { await TrashService().scan() }
        report("Trash", "\(snap.itemCount) items, \(SizeFormat.string(snap.size)), needsAccess=\(snap.needsAccess)", t)
    }

    func testLargeFiles() async {
        let home = self.home
        let (found, t) = await timed(cap) { () -> [LargeFile] in
            let box = SpaceBuffer<LargeFile>()
            LargeFileScanner.scan(root: home, minSize: 100_000_000, isCancelled: { Task.isCancelled }, emit: { box.append($0) })
            return box.drain()
        }
        report("LargeFiles", "\(found.count) files, \(SizeFormat.string(found.reduce(0) { $0 + $1.size })) (capped \(Int(cap))s)", t)
    }

    func testSpaceLens() async throws {
        let home = self.home
        let (res, t) = await timed(cap) { () -> (Int, Int, Int64, Int, Int64) in
            guard let top = try? SpaceLensScanner.list(home) else { return (-1, 0, 0, 0, 0) }
            var sized = top
            for i in sized.indices where sized[i].isPending {
                if Task.isCancelled { break }
                if let u = sized[i].url { sized[i].size = SpaceFS.directorySize(u) }
            }
            let biggest = sized.filter(\.canEnter).max { $0.size < $1.size }
            var drillCount = 0; var drillSize: Int64 = 0
            if let u = biggest?.url, let kids = try? SpaceLensScanner.list(u) {
                drillCount = kids.count
                for k in kids where k.isPending {
                    if Task.isCancelled { break }
                    if let ku = k.url { drillSize += SpaceFS.directorySize(ku) }
                }
            }
            return (top.count, drillCount, sized.reduce(0) { $0 + $1.size }, 0, drillSize)
        }
        report("SpaceLens", "top=\(res.0) entries \(SizeFormat.string(res.2)); drill=\(res.1) entries \(SizeFormat.string(res.4))", t)
        XCTAssertGreaterThanOrEqual(res.0, 0, "home must be listable")
    }

    func testDuplicatesDownloads() async {
        let dl = home.appendingPathComponent("Downloads")
        let (groups, t) = await timed(cap) { await DuplicateFinder.find(roots: [dl]) }
        report("Duplicates", "\(groups.count) groups in ~/Downloads", t)
    }

    func testUninstaller() async {
        let home = self.home
        let (scan, t) = await timed(cap) { AppScanner.scan(home: home) }
        report("Uninstaller", "\(scan.apps.count) apps, \(scan.ids.ids.count) ids", t)
        XCTAssertFalse(scan.apps.isEmpty, "expected some installed apps")
        let finder = LeftoverFinder(home: home)
        for app in scan.apps.prefix(3) {
            let names = [app.name, app.url.deletingPathExtension().lastPathComponent]
            let found = finder.find(bundleID: app.bundleID, names: names)
            let size = await SizeCalculator.sizes(of: found.map(\.url)).reduce(0, +)
            report("Leftovers", "\(app.name): \(found.count) items, \(SizeFormat.string(size))", 0)
        }
        let ids = scan.ids
        let (orph, t2) = await timed(cap) { finder.orphans { ids.contains($0) } }
        report("Orphans", "\(orph.count) candidates", t2)
    }

    func testLoginItems() async {
        let home = self.home
        let (items, t) = await timed(cap) { () -> [LaunchItem] in
            let listed = LaunchItemScanner.list(directories: LaunchItemScanner.directories(home: home))
            return await LaunchItemScanner.enrich(listed)
        }
        report("LoginItems", "\(items.count) items, \(items.filter(\.needsAttention).count) need attention", t)
    }

    func testPrivacy() async {
        let fda = Permissions.hasFullDiskAccess()
        let (reports, t) = await timed(cap) { await PrivacyScanner.scan(hasFullDiskAccess: fda) }
        let d = reports.map { "\($0.source.rawValue)=\(SizeFormat.string($0.totalSize))\($0.needsFullDiskAccess ? "(needs FDA)" : "")" }
        report("Privacy", "FDA=\(fda) " + d.joined(separator: " "), t)
    }

    func testMonitorAndMaintenance() async throws {
        let engine = SamplerEngine()
        engine.processesWanted = true
        let start = Date()
        var last = SystemSnapshot()
        for _ in 0..<3 {
            last = engine.sample()
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let procs = SamplerEngine.readProcesses()
        report("Monitor", "cores=\(last.cores.count) cpu=\(String(format: "%.2f", last.cpu)) disk=\(SizeFormat.string(last.diskFree))/\(SizeFormat.string(last.diskTotal)) procs=\(procs.count)", Date().timeIntervalSince(start))
        XCTAssertGreaterThan(last.diskTotal, 0)
        XCTAssertFalse(procs.isEmpty, "ps parsing returned nothing")

        let out = try? await ProcessRunner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
        report("Maintenance", "local snapshots=\(out.map(ProcessRunner.parseSnapshots)?.count ?? -1)", 0)
    }
}
