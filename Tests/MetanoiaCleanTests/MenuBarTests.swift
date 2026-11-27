import XCTest
@testable import MetanoiaClean

final class MenuBarTests: XCTestCase {
    // MARK: networkQuality

    func testSpeedParserFixture() {
        let json = """
        {"dl_throughput": 245000000, "ul_throughput": 38400000, "responsiveness": 1520.4,
         "base_rtt": 12.3, "interface_name": "en0"}
        """
        let r = MenuBarSpeedParser.parse(Data(json.utf8))
        XCTAssertEqual(r?.downMbps ?? 0, 245, accuracy: 0.001)
        XCTAssertEqual(r?.upMbps ?? 0, 38.4, accuracy: 0.001)
        XCTAssertEqual(r?.responsiveness, 1520)
        XCTAssertEqual(r?.summary, "↓ 245 Mbps  ↑ 38 Mbps")
    }

    func testSpeedParserWithoutResponsivenessAndGarbage() {
        let r = MenuBarSpeedParser.parse(Data(#"{"dl_throughput": 5500000, "ul_throughput": 1200000}"#.utf8))
        XCTAssertNil(r?.responsiveness)
        XCTAssertEqual(r?.summary, "↓ 5.5 Mbps  ↑ 1.2 Mbps")
        XCTAssertNil(MenuBarSpeedParser.parse(Data("not json".utf8)))
        XCTAssertNil(MenuBarSpeedParser.parse(Data(#"{"error_code": 5}"#.utf8)))
        XCTAssertNil(MenuBarSpeedParser.parse(Data()))
    }

    // MARK: Volumes

    private func vol(_ path: String, name: String? = nil, internal i: Bool? = nil, removable r: Bool? = nil,
                     ejectable e: Bool? = nil, avail: Int64 = 10, total: Int64 = 100) -> MenuBarVolumeResources {
        MenuBarVolumeResources(url: URL(fileURLWithPath: path), name: name, isInternal: i, isRemovable: r,
                               isEjectable: e, available: avail, total: total)
    }

    struct FixtureProvider: MenuBarVolumeProviding {
        var list: [MenuBarVolumeResources]
        func mountedVolumes() -> [MenuBarVolumeResources] { list }
    }

    func testVolumeFilter() {
        let provider = FixtureProvider(list: [
            vol("/", name: "Macintosh HD", internal: true),
            vol("/System/Volumes/Data", internal: true),
            vol("/System/Volumes/VM", internal: true),
            vol("/private/var/folders/xx/mount", internal: false, ejectable: true),
            vol("/Volumes/Metanoia Clean 1.2", internal: false, removable: true, ejectable: true),
            vol("/Volumes/Zeta SSD", name: "Zeta SSD", internal: false, removable: false, ejectable: true, avail: 400, total: 1000),
            vol("/Volumes/SD Card", name: "SD Card", internal: true, removable: true, ejectable: true),
            vol("/Volumes/Alpha", name: "Alpha", internal: false),
            vol("/Volumes/Backup Internal", internal: true, removable: false, ejectable: false),
        ])
        let result = MenuBarVolumeFilter.externalVolumes(from: provider.mountedVolumes())
        XCTAssertEqual(result.map(\.name), ["Alpha", "SD Card", "Zeta SSD"])
        XCTAssertEqual(result.last?.usedFraction ?? 0, 0.6, accuracy: 0.0001)
    }

    func testVolumeNameFallsBackToFolder() {
        let r = MenuBarVolumeFilter.externalVolumes(from: [vol("/Volumes/Untitled", ejectable: true)])
        XCTAssertEqual(r.first?.name, "Untitled")
    }

    // MARK: Status summary

    func testStatusSummary() {
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: nil, trashBytes: nil), .notScanned)
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: 0, trashBytes: nil), .good)
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: 10_000_000, trashBytes: 20_000_000), .good)
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: 7_000_000_000, trashBytes: nil), .junk(7_000_000_000))
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: 60_000_000, trashBytes: 60_000_000), .junk(120_000_000))
        XCTAssertEqual(MenuBarStatusSummary.make(junkBytes: nil, trashBytes: 2_000_000_000), .junk(2_000_000_000))
    }

    @MainActor func testStatusStorePersists() {
        let suite = "MenuBarTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MenuBarStatusStore(defaults: defaults)
        XCTAssertEqual(store.summary, .notScanned)
        store.record(junkBytes: 3_000_000_000, trashBytes: 5)
        let reloaded = MenuBarStatusStore(defaults: defaults)
        XCTAssertEqual(reloaded.lastJunkBytes, 3_000_000_000)
        XCTAssertEqual(reloaded.lastTrashBytes, 5)
        XCTAssertNotNil(reloaded.lastScanDate)
        reloaded.record(junkBytes: nil, trashBytes: 9)   // keeps the previous junk value
        XCTAssertEqual(reloaded.lastJunkBytes, 3_000_000_000)
        reloaded.clear()
        XCTAssertEqual(MenuBarStatusStore(defaults: defaults).summary, .notScanned)
    }

    // MARK: Sparkline

    func testSparklineBuffer() {
        var b = SparklineBuffer(capacity: 30)
        XCTAssertTrue(b.points().isEmpty)
        for i in 0..<45 { b.append(Double(i) / 100) }
        XCTAssertEqual(b.values.count, 30)
        XCTAssertEqual(b.values.first ?? -1, 0.15, accuracy: 0.0001)   // oldest 15 dropped
        let pts = b.points()
        XCTAssertEqual(pts.count, 30)
        XCTAssertEqual(pts.first?.x ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(pts.last?.x ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(pts.last?.y ?? -1, 1 - 0.44, accuracy: 0.0001)
    }

    func testSparklineClampsAndRightAligns() {
        var b = SparklineBuffer(capacity: 5)
        b.append(2); b.append(-1); b.append(.nan)
        XCTAssertEqual(b.values, [1, 0, 0])
        let pts = b.points()
        XCTAssertEqual(pts.first?.x ?? -1, 0.5, accuracy: 0.0001)   // 3 of 5 samples: starts mid-way
        XCTAssertEqual(pts.last?.x ?? -1, 1, accuracy: 0.0001)
    }

    // MARK: Helpers

    func testFormatAndParsers() {
        XCTAssertEqual(MenuBarFormat.percent(0.456), "46%")
        XCTAssertEqual(MenuBarFormat.percent(3), "100%")
        XCTAssertEqual(MenuBarFormat.rate(500), "0 KB/s")
        XCTAssertEqual(MenuBarFormat.rate(2048), "2 KB/s")
        XCTAssertEqual(MenuBarFormat.rate(3 * 1024 * 1024), "3.0 MB/s")
        XCTAssertNil(MenuBarFormat.hoursMinutes(nil))
        XCTAssertNil(MenuBarFormat.hoursMinutes(-1))
        let hm = MenuBarFormat.hoursMinutes(135)
        XCTAssertEqual(hm?.0, 2); XCTAssertEqual(hm?.1, 15)
        let ps = "  3.1 WindowServer\n  1.0 Google Chrome Helper\n  0.0 ps\n"
        XCTAssertEqual(MenuBarSampler.parseTopProcess(ps), "WindowServer")
        XCTAssertEqual(MenuBarSampler.parseTopProcess("  0.0 ps\ngarbage"), nil)
    }

    func testOptimizeOutcome() {
        XCTAssertEqual(MenuBarOptimizeOutcome.make(before: 1_000_000_000, after: 1_500_000_000), .freed(500_000_000))
        XCTAssertEqual(MenuBarOptimizeOutcome.make(before: 1_000_000_000, after: 1_000_100_000), .done)
        XCTAssertEqual(MenuBarOptimizeOutcome.make(before: 2, after: 1), .done)
        XCTAssertTrue(MenuBarOptimizeOutcome.isUserCancel("User canceled. (-128)"))
        XCTAssertFalse(MenuBarOptimizeOutcome.isUserCancel("purge: command not found"))
    }

    // MARK: Strings

    func testStringTablesHaveSameKeysAndFormats() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MetanoiaClean/Resources")
        func load(_ lang: String) throws -> [String: String] {
            let url = root.appendingPathComponent("\(lang).lproj/MenuBar.strings")
            let dict = NSDictionary(contentsOf: url) as? [String: String]
            return try XCTUnwrap(dict, "\(url.path) is not a valid strings file")
        }
        let en = try load("en"), es = try load("es")
        XCTAssertFalse(en.isEmpty)
        XCTAssertEqual(Set(en.keys), Set(es.keys))
        let spec = try NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:ll)?[@dfs]")
        for (k, v) in en {
            let a = spec.matches(in: v, range: NSRange(v.startIndex..., in: v)).count
            let w = es[k] ?? ""
            let b = spec.matches(in: w, range: NSRange(w.startIndex..., in: w)).count
            XCTAssertEqual(a, b, "format mismatch for \(k)")
        }
        // Every key used by the panel exists.
        let dir = root.deletingLastPathComponent().appendingPathComponent("Features/MenuBar")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let re = try NSRegularExpression(pattern: "L\\(\"(mb\\.[A-Za-z.]+)\"")
        for f in files where f.pathExtension == "swift" {
            let text = try String(contentsOf: f, encoding: .utf8)
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = (text as NSString).substring(with: m.range(at: 1))
                XCTAssertNotNil(en[key], "missing key \(key)")
            }
        }
    }
}
