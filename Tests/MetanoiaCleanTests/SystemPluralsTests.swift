import XCTest
@testable import MetanoiaClean

final class SystemPluralsTests: XCTestCase {
    func testCountStringsPluralize() {
        let one = L("uninst.count", 1), two = L("uninst.count", 2)
        XCTAssertTrue(one.contains("1") && one.hasSuffix("app"), one)
        XCTAssertTrue(two.contains("2") && two.hasSuffix("apps"), two)
        let core = L("monitor.cores", 1), cores = L("monitor.cores", 10)
        XCTAssertFalse(core.hasSuffix("s"), core)
        XCTAssertTrue(cores.hasSuffix("s") && cores.contains("10"), cores)
        XCTAssertNotEqual(L("uninst.confirm.message", 1), L("uninst.confirm.message", 3))
    }
}
