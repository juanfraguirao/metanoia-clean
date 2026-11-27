import XCTest
@testable import MetanoiaClean

final class CoreTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testSizeCalculatorCountsFilesAndSkipsSymlinks() async throws {
        let dir = tmp.appendingPathComponent("a/b")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: dir.appendingPathComponent("f1"))
        try Data(count: 50_000).write(to: tmp.appendingPathComponent("a/f2"))
        let big = tmp.appendingPathComponent("big")
        try Data(count: 5_000_000).write(to: big)
        try FileManager.default.createSymbolicLink(at: tmp.appendingPathComponent("a/link"), withDestinationURL: big)
        let size = await SizeCalculator.sizes(of: [tmp.appendingPathComponent("a")])[0]
        XCTAssertGreaterThanOrEqual(size, 150_000)
        XCTAssertLessThan(size, 400_000)   // the 5 MB symlink target is not counted
        let missing = await SizeCalculator.sizes(of: [tmp.appendingPathComponent("nope")])[0]
        XCTAssertEqual(missing, 0)
    }

    func testCleanerSkipsRefusedAndTrashesAllowed() async throws {
        let home = tmp.appendingPathComponent("home")
        let allowed = home.appendingPathComponent("Library/Caches/com.x.app")
        try FileManager.default.createDirectory(at: allowed, withIntermediateDirectories: true)
        let documents = home.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)

        let trashed = Box()
        var cleaner = Cleaner(policy: SafetyPolicy(home: home))
        cleaner.trash = { url in trashed.add(url); try FileManager.default.removeItem(at: url) }   // test double, temp dir only

        let items = [ScanItem(url: allowed, size: 1234), ScanItem(url: documents, size: 999)]
        let result = await cleaner.clean(items)
        XCTAssertEqual(result.freedBytes, 1234)
        XCTAssertEqual(result.trashedCount, 1)
        XCTAssertEqual(result.skippedBySafety.map(\.lastPathComponent), ["Documents"])
        XCTAssertEqual(trashed.urls.map(\.lastPathComponent), ["com.x.app"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path))
    }

    func testCleanerReportsFailures() async throws {
        let home = tmp.appendingPathComponent("home")
        let f = home.appendingPathComponent("Library/Logs/x.log")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 10).write(to: f)
        var cleaner = Cleaner(policy: SafetyPolicy(home: home))
        cleaner.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
        let result = await cleaner.clean([ScanItem(url: f, size: 10)])
        XCTAssertEqual(result.freedBytes, 0)
        XCTAssertEqual(result.failures.count, 1)
    }

    func testEmptyTrashOnlyDeletesInsideTrash() async throws {
        let home = tmp.appendingPathComponent("home")
        let trash = home.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data(count: 1000).write(to: trash.appendingPathComponent("a"))
        let keep = home.appendingPathComponent("keep.txt")
        try Data(count: 10).write(to: keep)
        let service = TrashService(home: home, policy: SafetyPolicy(home: home))
        let snap = await service.scan()
        XCTAssertEqual(snap.itemCount, 1)
        let res = await service.emptyTrash()
        XCTAssertEqual(res.trashedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
    }

    func testScannerFindsCachesAndMarksRunningApps() async throws {
        let home = tmp.appendingPathComponent("home")
        let caches = home.appendingPathComponent("Library/Caches")
        for name in ["com.idle.app", "com.running.app", "com.apple.bird"] {
            let d = caches.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try Data(count: 20_000).write(to: d.appendingPathComponent("blob"))
        }
        let scanner = SystemJunkScanner(home: home, policy: SafetyPolicy(home: home))
        let items = await scanner.userCaches(["com.running.app"])
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        XCTAssertEqual(byName["com.idle.app"]?.isSelected, true)
        XCTAssertEqual(byName["com.running.app"]?.isSelected, false)
        XCTAssertNotNil(byName["com.running.app"]?.note)
        // com.apple.bird is listed by the raw folder scan but the full scan filters it with SafetyPolicy.
        let cats = await scanner.scan()
        let urls = cats.flatMap(\.items).map(\.url.lastPathComponent)
        XCTAssertFalse(urls.contains("com.apple.bird"))
        XCTAssertTrue(urls.contains("com.idle.app"))
    }

    func testAdminRunnerWhitelist() async {
        XCTAssertTrue(AdminRunner.isWhitelisted(AdminRunner.AdminCommand.purgeMemory.rawValue))
        XCTAssertFalse(AdminRunner.isWhitelisted("rm -rf /"))
        do { _ = try await AdminRunner.run(raw: "rm -rf /"); XCTFail("should throw") } catch {}
    }

    func testRunningAppsMatching() {
        XCTAssertTrue(RunningApps.matches(folderName: "com.google.Chrome", running: ["com.google.Chrome"]))
        XCTAssertTrue(RunningApps.matches(folderName: "com.google.Chrome.helper", running: ["com.google.Chrome"]))
        XCTAssertFalse(RunningApps.matches(folderName: "com.google.Chromium", running: ["com.google.Chrome"]))
    }

    func testLocalizationBothLanguages() throws {
        for lang in ["en", "es"] {
            let path = try XCTUnwrap(Bundle.module.path(forResource: lang, ofType: "lproj"))
            let b = try XCTUnwrap(Bundle(path: path))
            XCTAssertNotEqual(b.localizedString(forKey: "common.scan", value: "MISSING", table: nil), "MISSING")
        }
        XCTAssertEqual(Bundle(path: Bundle.module.path(forResource: "es", ofType: "lproj")!)!
            .localizedString(forKey: "common.scan", value: nil, table: nil), "Analizar")
    }

    func testCategoryTotals() {
        let a = ScanItem(url: URL(fileURLWithPath: "/a"), size: 10, isSelected: true)
        let b = ScanItem(url: URL(fileURLWithPath: "/b"), size: 5, isSelected: false)
        let c = ScanCategory(id: "x", titleKey: "t", subtitleKey: "s", icon: "i", items: [a, b], defaultSelected: true)
        XCTAssertEqual(c.totalSize, 15)
        XCTAssertEqual(c.selectedSize, 10)
        XCTAssertEqual(c.selectionState, .some)
    }
}

final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return _urls }
    func add(_ u: URL) { lock.lock(); _urls.append(u); lock.unlock() }
}
