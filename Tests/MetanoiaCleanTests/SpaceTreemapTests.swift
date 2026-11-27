import XCTest
@testable import MetanoiaClean

final class SpaceTreemapTests: XCTestCase {
    private let bounds = CGRect(x: 10, y: 20, width: 800, height: 500)

    func testRectsFillTheAreaProportionallyWithoutOverlap() {
        let values: [Double] = [600, 300, 200, 150, 100, 50, 40, 30, 20, 10, 5]
        let rects = Treemap.layout(values: values, in: bounds)
        XCTAssertEqual(rects.count, values.count)

        let totalArea = rects.reduce(0.0) { $0 + Double($1.width * $1.height) }
        XCTAssertEqual(totalArea, Double(bounds.width * bounds.height), accuracy: 1)

        let sum = values.reduce(0, +)
        for (r, v) in zip(rects, values) {
            let expected = v / sum * Double(bounds.width * bounds.height)
            XCTAssertEqual(Double(r.width * r.height), expected, accuracy: expected * 0.001 + 0.01)
            XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(r), "\(r) outside bounds")
        }
        for i in rects.indices {
            for j in rects.indices where j > i {
                let inter = rects[i].intersection(rects[j])
                XCTAssertTrue(inter.isNull || inter.width * inter.height < 0.01, "overlap between \(i) and \(j)")
            }
        }
    }

    func testZeroValuesGetEmptyRectsAndOrderIsKept() {
        let rects = Treemap.layout(values: [0, 10, 0, 30], in: bounds)
        XCTAssertEqual(rects[0], .zero)
        XCTAssertEqual(rects[2], .zero)
        XCTAssertGreaterThan(rects[3].width * rects[3].height, rects[1].width * rects[1].height)
    }

    func testSingleValueFillsEverything() {
        XCTAssertEqual(Treemap.layout(values: [42], in: bounds), [bounds])
    }

    func testEmptyInput() {
        XCTAssertTrue(Treemap.layout(values: [], in: bounds).isEmpty)
    }

    func testReasonableAspectRatios() {
        let rects = Treemap.layout(values: Array(repeating: 1, count: 16), in: CGRect(x: 0, y: 0, width: 400, height: 400))
        for r in rects { XCTAssertEqual(r.width / r.height, 1, accuracy: 0.01) }
    }

    private func node(_ id: String, _ size: Int64) -> SpaceNode {
        SpaceNode(id: id, url: URL(fileURLWithPath: "/x/\(id)"), name: id, size: size, isDirectory: false,
                  isPackage: false, isProtected: false, kind: .item, isPending: false)
    }

    func testLayoutCacheIsReusedUntilNodesOrSizeChange() {
        let cache = TreemapLayoutCache()
        let tiles = [node("a", 10), node("b", 5)]
        let size = CGSize(width: 400, height: 300)
        let first = cache.rects(for: tiles, revision: 1, size: size)
        XCTAssertEqual(cache.rects(for: tiles, revision: 1, size: size), first)
        XCTAssertEqual(cache.computeCount, 1, "same revision and size must not re-layout")
        _ = cache.rects(for: tiles, revision: 1, size: CGSize(width: 500, height: 300))
        XCTAssertEqual(cache.computeCount, 2)
        _ = cache.rects(for: tiles, revision: 2, size: CGSize(width: 500, height: 300))
        XCTAssertEqual(cache.computeCount, 3)
    }

    func testTailIsMergedIntoOneTile() {
        let nodes = (0..<400).map { node("n\($0)", Int64(1000 - $0)) }
        let tiles = SpaceNode.mergedTiles(nodes, limit: 300) { "\($0) smaller" }
        XCTAssertEqual(tiles.count, 301)
        let tail = tiles.last!
        XCTAssertEqual(tail.kind, .merged)
        XCTAssertEqual(tail.mergedCount, 100)
        XCTAssertEqual(tail.size, nodes[300...].reduce(0) { $0 + $1.size })
        XCTAssertFalse(tail.isSelectable)
        XCTAssertEqual(SpaceNode.mergedTiles(Array(nodes[..<301]), limit: 300) { "\($0)" }.count, 301, "a single leftover is not merged")
    }

    func testSizeTextFollowsSize() {
        var n = node("a", 0)
        n.size = 5_000_000
        XCTAssertEqual(n.sizeText, SizeFormat.string(5_000_000))
    }

    func testLRUEvictsLeastRecentlyUsed() {
        var lru = SpaceLRU<String, Int>(capacity: 2)
        lru.set(1, for: "a"); lru.set(2, for: "b")
        _ = lru.value(for: "a")           // "b" is now the oldest
        lru.set(3, for: "c")
        XCTAssertNil(lru.value(for: "b"))
        XCTAssertEqual(lru.value(for: "a"), 1)
        XCTAssertEqual(lru.count, 2)
    }

    @MainActor
    func testOldFolderNeverRepaintsTheNewOne() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("mc-lens-\(UUID().uuidString)")
        let a = base.appendingPathComponent("A"), b = base.appendingPathComponent("B")
        try fm.createDirectory(at: a.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try Data(count: 50_000).write(to: a.appendingPathComponent("sub/file-in-a"))
        try Data(count: 70_000).write(to: b.appendingPathComponent("only-in-b"))

        let model = SpaceLensModel()
        model.setRoot(a)
        let old = model.loadGeneration.value
        model.setRoot(b)
        XCTAssertNotEqual(old, model.loadGeneration.value)
        await model.waitForLoad()
        try await Task.sleep(for: .milliseconds(350))   // let any stray ticker fire
        XCTAssertEqual(model.nodes.map(\.name), ["only-in-b"])
        XCTAssertEqual(model.tiles.map(\.name), ["only-in-b"])
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.cachedFolderCount, 1)
    }
}
