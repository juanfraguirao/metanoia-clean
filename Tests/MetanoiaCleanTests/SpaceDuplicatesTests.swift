import XCTest
@testable import MetanoiaClean

final class SpaceDuplicatesTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-dup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func write(_ data: Data, _ path: String) throws -> URL {
        let url = tmp.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func blob(_ n: Int, seed: UInt8) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) }) }

    func testFindsIdenticalFilesAndIgnoresSameSizeDifferentContent() async throws {
        let a = blob(300_000, seed: 1)
        var b = a; b[150_000] ^= 0xFF            // same size, differs only in the middle (needs the full hash)
        var c = a; c[10] ^= 0xFF                 // differs in the first bytes (caught by the quick check)
        _ = try write(a, "one/a.bin")
        _ = try write(a, "two/a-copy.bin")
        _ = try write(a, "three/a-copy2.bin")
        _ = try write(b, "one/b.bin")
        _ = try write(c, "one/c.bin")
        _ = try write(blob(5_000, seed: 9), "one/small.bin")
        _ = try write(blob(5_000, seed: 9), "two/small2.bin")
        _ = try write(blob(777, seed: 3), "one/unique.bin")

        let groups = await DuplicateFinder.find(roots: [tmp], minSize: 1)
        XCTAssertEqual(groups.count, 2)
        let big = try XCTUnwrap(groups.first { $0.size == 300_000 })
        XCTAssertEqual(Set(big.files.map { $0.url.lastPathComponent }), ["a.bin", "a-copy.bin", "a-copy2.bin"])
        XCTAssertEqual(big.wasted, 600_000)
        let small = try XCTUnwrap(groups.first { $0.size == 5_000 })
        XCTAssertEqual(small.files.count, 2)
        XCTAssertEqual(groups.first?.size, 300_000, "sorted by wasted space")
    }

    func testMinimumSizeSkipsSmallFiles() async throws {
        _ = try write(blob(5_000, seed: 1), "a")
        _ = try write(blob(5_000, seed: 1), "b")
        let none = await DuplicateFinder.find(roots: [tmp], minSize: 1_000_000)
        XCTAssertTrue(none.isEmpty)
        let some = await DuplicateFinder.find(roots: [tmp], minSize: 1)
        XCTAssertEqual(some.count, 1)
    }

    func testHardLinksAreNotDuplicates() async throws {
        let a = try write(blob(2_000, seed: 4), "a")
        try FileManager.default.linkItem(at: a, to: tmp.appendingPathComponent("hard"))
        let groups = await DuplicateFinder.find(roots: [tmp], minSize: 1)
        XCTAssertTrue(groups.isEmpty)
    }

    func testFullHashStreamsAndMatchesForSameContent() throws {
        let data = blob(3_000_000, seed: 7)   // > 1 MB chunk
        let x = try write(data, "x"), y = try write(data, "y")
        XCTAssertEqual(DuplicateFinder.fullHash(x), DuplicateFinder.fullHash(y))
        XCTAssertNotNil(DuplicateFinder.fullHash(x))
    }

    func testSmartSelectKeepsOldestOutsideDownloads() {
        let old = Date(timeIntervalSince1970: 1_000), new = Date(timeIntervalSince1970: 9_000)
        func f(_ p: String, _ d: Date) -> DuplicateFile { .init(url: URL(fileURLWithPath: p), size: 10, created: d, modified: d) }
        let g1 = DuplicateGroup(id: "1", size: 10, files: [f("/u/Downloads/a", old), f("/u/Documents/a", new), f("/u/Desktop/a", new.addingTimeInterval(5))])
        XCTAssertEqual(DuplicateSelection.keeper(in: g1).url.path, "/u/Documents/a")
        let g2 = DuplicateGroup(id: "2", size: 10, files: [f("/u/Downloads/b", new), f("/u/Downloads/c", old)])
        XCTAssertEqual(DuplicateSelection.keeper(in: g2).url.path, "/u/Downloads/c")
        let sel = DuplicateSelection.smartSelection([g1, g2])
        XCTAssertEqual(sel.count, 3)
        XCTAssertFalse(sel.contains(URL(fileURLWithPath: "/u/Documents/a")))
    }

    @MainActor
    func testNeverAllowsSelectingEveryCopy() {
        let model = DuplicatesModel()
        let files = ["a", "b", "c"].map { DuplicateFile(url: URL(fileURLWithPath: "/x/\($0)"), size: 1, created: nil, modified: nil) }
        let g = DuplicateGroup(id: "g", size: 1, files: files)
        model.toggle(files[0], in: g)
        model.toggle(files[1], in: g)
        model.toggle(files[2], in: g)
        XCTAssertEqual(model.selection.count, 2)
        XCTAssertFalse(model.canSelect(files[2], in: g))
    }

    @MainActor
    func testStoredTotalsAndPerGroupCountsStayInSync() {
        let model = DuplicatesModel()
        let fa = ["a", "b", "c"].map { DuplicateFile(url: URL(fileURLWithPath: "/x/\($0)"), size: 10, created: nil, modified: nil) }
        let fb = ["d", "e"].map { DuplicateFile(url: URL(fileURLWithPath: "/y/\($0)"), size: 7, created: nil, modified: nil) }
        let ga = DuplicateGroup(id: "ga", size: 10, files: fa), gb = DuplicateGroup(id: "gb", size: 7, files: fb)
        model.toggle(fa[0], in: ga)
        model.toggle(fb[0], in: gb)
        XCTAssertEqual(model.selectedSize, 17)
        XCTAssertEqual(model.selectedCount, 2)
        XCTAssertFalse(model.canSelect(fb[1], in: gb), "would leave no copy")
        model.toggle(fa[0], in: ga)
        XCTAssertEqual(model.selectedSize, 7)
        model.toggle(fb[0], in: gb)            // group B off (these groups are not in model.groups)
        model.keepOnly(fa[1], in: ga)
        XCTAssertEqual(model.selection, [fa[0].url, fa[2].url])
        XCTAssertEqual(model.selectedSize, 20)
        model.clearSelection()
        XCTAssertEqual(model.selectedSize, 0)
        XCTAssertFalse(model.hasSelection)
    }

    @MainActor
    func testCollectKeepsOnlySizeCollisionsWithPlainURLs() throws {
        _ = try write(blob(4_000, seed: 1), "a")
        _ = try write(blob(4_000, seed: 2), "b")
        _ = try write(blob(5_000, seed: 3), "c")
        let buckets = DuplicateFinder.collect(roots: [tmp], minSize: 1)
        XCTAssertEqual(Array(buckets.keys), [4_000])
        XCTAssertEqual(buckets[4_000]?.count, 2)
    }

    @MainActor
    func testScanStartedLaterWinsAndAddFoldersFiltersNonFolders() async throws {
        _ = try write(blob(3_000, seed: 5), "one/x")
        _ = try write(blob(3_000, seed: 5), "two/x")
        let model = DuplicatesModel()
        model.includeSmall = true
        model.startScan(roots: [tmp.appendingPathComponent("one")])
        let first = model.generation.value
        model.startScan(roots: [tmp])
        XCTAssertNotEqual(first, model.generation.value)
        await model.waitForScan()
        XCTAssertEqual(model.groups.count, 1)
        XCTAssertEqual(model.phase, .results)

        let before = model.folders.count
        model.addFolders([tmp.appendingPathComponent("one/x"), tmp])
        XCTAssertEqual(model.folders.count, before + 1, "files are ignored, folders added")
    }
}
