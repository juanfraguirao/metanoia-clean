import XCTest
@testable import MetanoiaClean

final class AppsIconCacheTests: XCTestCase {
    func testIconIsCachedAfterFirstLoad() async {
        let cache = IconCache(countLimit: 10)
        let path = "/System/Applications/Calculator.app"
        XCTAssertNil(cache.cached(for: path))
        let first = await cache.icon(for: path)
        XCTAssertNotNil(cache.cached(for: path))
        let second = await cache.icon(for: path)
        XCTAssertTrue(first === second)
        cache.removeAll()
        XCTAssertNil(cache.cached(for: path))
    }
}
