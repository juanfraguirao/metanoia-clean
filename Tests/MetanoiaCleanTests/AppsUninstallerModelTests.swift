import XCTest
@testable import MetanoiaClean

final class AppsUninstallerModelTests: XCTestCase {
    private func app(_ name: String, size: Int64, used: Date? = nil, mas: Bool = false) -> InstalledApp {
        InstalledApp(url: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleID: "com.x.\(name.lowercased())",
                     version: nil, size: size, lastUsed: used, isAppStore: mas, isRootOwned: false)
    }

    func testComputeVisibleFiltersAndSorts() {
        let old = Date().addingTimeInterval(-200 * 86_400)
        let apps = [app("Bravo", size: 5, used: old), app("alpha", size: 2_000_000_000, mas: true), app("Charlie", size: 10)]
        typealias M = UninstallerModel
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .all, search: "", sort: .name).map(\.name), ["alpha", "Bravo", "Charlie"])
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .all, search: "", sort: .size).map(\.name), ["alpha", "Charlie", "Bravo"])
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .unused, search: "", sort: .name).map(\.name), ["Bravo"])
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .large, search: "", sort: .name).map(\.name), ["alpha"])
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .appStore, search: "", sort: .name).map(\.name), ["alpha"])
        XCTAssertEqual(M.computeVisible(apps: apps, filter: .all, search: " CHAR ", sort: .name).map(\.name), ["Charlie"])
    }

    @MainActor func testPublishedVisibleAppsFollowsSortFilterSearch() {
        let model = UninstallerModel()
        XCTAssertTrue(model.visibleApps.isEmpty)
        model.search = "zzz"
        XCTAssertTrue(model.visibleApps.isEmpty)
        model.sort = .size
        XCTAssertEqual(model.sort, .size)
        XCTAssertFalse(model.selectApp(at: URL(fileURLWithPath: "/Applications/NotScanned.app")))
        XCTAssertFalse(model.selectApp(at: URL(fileURLWithPath: "/tmp/file.txt")))
    }
}
