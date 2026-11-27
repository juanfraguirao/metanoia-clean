import XCTest
@testable import MetanoiaClean

final class SpaceLargeFilesTests: XCTestCase {
    func testScannerFindsLargeFilesAndSkipsLibraryAndHidden() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-large-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default
        try fm.createDirectory(at: tmp.appendingPathComponent("Library"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("Movies"), withIntermediateDirectories: true)
        try Data(count: 2_000_000).write(to: tmp.appendingPathComponent("Movies/clip.mp4"))
        try Data(count: 2_000_000).write(to: tmp.appendingPathComponent("Library/cache.bin"))
        try Data(count: 2_000_000).write(to: tmp.appendingPathComponent(".hidden.bin"))
        try Data(count: 1_000).write(to: tmp.appendingPathComponent("tiny.txt"))

        var found: [LargeFile] = []
        LargeFileScanner.scan(root: tmp, minSize: 1_000_000, isCancelled: { false }, emit: { found.append($0) })
        XCTAssertEqual(found.map(\.name), ["clip.mp4"])
        XCTAssertEqual(found.first?.kind, .video)
    }

    func testKindClassification() {
        XCTAssertEqual(LargeFileKind.classify(URL(fileURLWithPath: "/a/x.dmg")), .diskImage)
        XCTAssertEqual(LargeFileKind.classify(URL(fileURLWithPath: "/a/x.pkg")), .installer)
        XCTAssertEqual(LargeFileKind.classify(URL(fileURLWithPath: "/a/x.zip")), .archive)
        XCTAssertEqual(LargeFileKind.classify(URL(fileURLWithPath: "/a/x.mov")), .video)
        XCTAssertEqual(LargeFileKind.classify(URL(fileURLWithPath: "/a/x.txt")), .other)
    }

    private func file(_ name: String, _ size: Int64) -> LargeFile {
        LargeFile(url: URL(fileURLWithPath: "/tmp/\(name)"), size: size, kind: .other, isPackage: false, modified: nil, lastOpened: nil)
    }

    @MainActor
    func testStaleBatchesAndFinishAreIgnoredAfterANewScanStarted() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data(count: 1_500_000).write(to: tmp.appendingPathComponent("new.bin"))

        let model = LargeFilesModel()
        model.threshold = 1_000_000
        model.startScan(root: tmp)
        let old = model.generation.value
        model.startScan(root: tmp)             // a newer scan supersedes the first one
        XCTAssertNotEqual(old, model.generation.value)
        XCTAssertFalse(model.ingest([file("stale", 9_000_000)], generation: old), "stale batch must be dropped")
        model.finishScan(generation: old)
        XCTAssertEqual(model.phase, .scanning, "a stale scan must not flip the phase")
        await model.waitForScan()
        XCTAssertEqual(model.phase, .results)
        XCTAssertEqual(model.visible.map(\.name), ["new.bin"])
        XCTAssertFalse(model.items.contains { $0.name == "stale" })
    }

    @MainActor
    func testCancelDropsLateResults() {
        let model = LargeFilesModel()
        model.startScan(root: FileManager.default.temporaryDirectory.appendingPathComponent("mc-none-\(UUID().uuidString)"))
        let token = model.generation.value
        model.cancelScan()
        XCTAssertFalse(model.ingest([file("late", 5_000_000)], generation: token))
        XCTAssertEqual(model.foundCount, 0)
    }

    @MainActor
    func testSelectedSizeAndTotalsAreIncremental() {
        let model = LargeFilesModel()
        model.startScan(root: FileManager.default.temporaryDirectory.appendingPathComponent("mc-none-\(UUID().uuidString)"))
        let a = file("a", 300_000_000), b = file("b", 200_000_000), c = file("c", 100_000_000)
        XCTAssertTrue(model.ingest([a, b, c], generation: model.generation.value))
        XCTAssertEqual(model.totalSize, 600_000_000)
        XCTAssertEqual(model.visible.map(\.name), ["a", "b", "c"], "default sort is size, largest first")
        model.selection = [a.url, c.url]
        XCTAssertEqual(model.selectedSize, 400_000_000)
        model.selection = [c.url]
        XCTAssertEqual(model.selectedSize, 100_000_000)
        model.sortOrder = [KeyPathComparator(\LargeFile.name, order: .reverse)]
        XCTAssertEqual(model.visible.map(\.name), ["c", "b", "a"])
        model.kindFilter = [.video]
        XCTAssertTrue(model.visible.isEmpty)
    }

    @MainActor
    func testSearchIsDebounced() async throws {
        let model = LargeFilesModel()
        model.startScan(root: FileManager.default.temporaryDirectory.appendingPathComponent("mc-none-\(UUID().uuidString)"))
        model.ingest([file("alpha", 200_000_000), file("beta", 200_000_000)], generation: model.generation.value)
        model.search = "alp"
        XCTAssertEqual(model.visible.count, 2, "not filtered immediately")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.visible.map(\.name), ["alpha"])
    }

    func testPluralStringsResolveInBothLanguages() throws {
        // Resolved in the system language (en or es): the number leads and singular differs from plural.
        let one = LP("dup.copies", 1), three = LP("dup.copies", 3)
        XCTAssertTrue(one.hasPrefix("1 ")); XCTAssertTrue(three.hasPrefix("3 "))
        XCTAssertNotEqual(one.dropFirst(), three.dropFirst())
        for lang in ["en", "es"] {
            let url = try XCTUnwrap(Bundle.module.url(forResource: "Space", withExtension: "stringsdict", subdirectory: nil,
                                                      localization: lang))
            let dict = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
            for key in ["large.scanning", "large.confirm.message", "lens.confirm.message", "lens.smaller",
                        "dup.summary", "dup.copies", "dup.confirm.message"] {
                let entry = try XCTUnwrap(dict[key] as? [String: Any], "\(lang) missing \(key)")
                let count = try XCTUnwrap(entry["count"] as? [String: Any])
                XCTAssertNotNil(count["one"]); XCTAssertNotNil(count["other"])
            }
        }
    }
}
