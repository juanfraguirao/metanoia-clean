import XCTest
@testable import MetanoiaClean

final class AppsLeftoverTests: XCTestCase {
    var tmp: URL!
    var home: URL!
    var lib: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-apps-\(UUID().uuidString)")
        home = tmp.appendingPathComponent("home")
        lib = home.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func make(_ rel: String, dir: Bool = true) throws {
        let url = lib.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if dir { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        else { try Data("x".utf8).write(to: url) }
    }

    private func names(_ l: [Leftover]) -> Set<String> {
        Set(l.map { $0.url.path.replacingOccurrences(of: lib.path + "/", with: "") })
    }

    func testExactMatchesAreFound() throws {
        let bid = "com.acme.Widget"
        try make("Application Support/Widget")
        try make("Application Support/com.acme.Widget")
        try make("Caches/com.acme.Widget")
        try make("Preferences/com.acme.Widget.plist", dir: false)
        let uuid = UUID().uuidString
        try make("Preferences/ByHost/com.acme.Widget.\(uuid).plist", dir: false)
        try make("Saved Application State/com.acme.Widget.savedState")
        try make("Containers/com.acme.Widget")
        try make("Group Containers/ABCDE12345.com.acme.Widget")
        try make("HTTPStorages/com.acme.Widget")
        try make("WebKit/com.acme.Widget")
        try make("Logs/Widget")
        try make("Cookies/com.acme.Widget.binarycookies", dir: false)
        try make("LaunchAgents/com.acme.Widget.plist", dir: false)

        let found = LeftoverFinder(home: home).find(bundleID: bid, names: ["Widget"])
        XCTAssertEqual(names(found), [
            "Application Support/Widget", "Application Support/com.acme.Widget", "Caches/com.acme.Widget",
            "Preferences/com.acme.Widget.plist", "Preferences/ByHost/com.acme.Widget.\(uuid).plist",
            "Saved Application State/com.acme.Widget.savedState", "Containers/com.acme.Widget",
            "Group Containers/ABCDE12345.com.acme.Widget", "HTTPStorages/com.acme.Widget", "WebKit/com.acme.Widget",
            "Logs/Widget", "Cookies/com.acme.Widget.binarycookies", "LaunchAgents/com.acme.Widget.plist",
        ])
        XCTAssertTrue(found.allSatisfy { !$0.isAmbiguous })
    }

    func testNonMatchesAndAmbiguousAreHandled() throws {
        try make("Application Support/WidgetPro")          // not an exact name
        try make("Caches/com.acme.WidgetPro")              // different bundle id
        try make("Group Containers/group.other.com.acme.Widget")   // bad team prefix
        try make("Group Containers/abc.com.acme.Widget")           // bad team prefix
        try make("LaunchAgents/com.acme.Widget.helper.plist", dir: false)
        let found = LeftoverFinder(home: home).find(bundleID: "com.acme.Widget", names: ["Widget"])
        XCTAssertEqual(names(found), ["LaunchAgents/com.acme.Widget.helper.plist"])
        XCTAssertTrue(found[0].isAmbiguous)
    }

    func testShortAndGenericNamesAreNeverMatched() throws {
        try make("Application Support/Data")
        try make("Application Support/Help")
        try make("Application Support/Abc")
        try make("Caches/Notes")
        for name in ["Data", "Help", "Abc", "Notes"] {
            XCTAssertFalse(LeftoverFinder.isUsableName(name), name)
            XCTAssertTrue(LeftoverFinder.findIsEmpty(home: home, bundleID: nil, name: name), name)
        }
        XCTAssertTrue(LeftoverFinder.isUsableName("Firefox"))
        // A short bundle id fragment is not usable either.
        XCTAssertFalse(LeftoverFinder.isUsableBundleID("a.b"))
        XCTAssertFalse(LeftoverFinder.isUsableBundleID("nodots"))
    }

    func testAppleIDsAreIgnored() throws {
        try make("Caches/com.apple.Safari")
        try make("Preferences/com.apple.Safari.plist", dir: false)
        XCTAssertTrue(LeftoverFinder(home: home).find(bundleID: "com.apple.Safari", names: ["Safari"]).isEmpty)
    }

    func testOrphansOnlyReverseDNSAndNotApple() throws {
        try make("Application Support/com.gone.Tool")
        try make("Application Support/com.still.Here")
        try make("Application Support/com.apple.something")
        try make("Application Support/Plain Folder")
        try make("Application Support/one.dot")
        try make("Preferences/org.gone.thing.plist", dir: false)
        try make("Preferences/com.apple.finder.plist", dir: false)
        let found = LeftoverFinder(home: home).orphans { $0 == "com.still.Here" }
        XCTAssertEqual(names(found), ["Application Support/com.gone.Tool", "Preferences/org.gone.thing.plist"])
        XCTAssertTrue(found.allSatisfy(\.isAmbiguous))   // => unselected by default
    }

    func testExclusionRules() {
        XCTAssertTrue(AppScanner.isExcluded(url: URL(fileURLWithPath: "/Applications/Safari.app"), bundleID: "com.apple.Safari"))
        XCTAssertTrue(AppScanner.isExcluded(url: URL(fileURLWithPath: "/System/Applications/Mail.app"), bundleID: nil))
        XCTAssertTrue(AppScanner.isExcluded(url: URL(fileURLWithPath: "/Applications/Metanoia Clean.app"), bundleID: "x.y.z"))
        XCTAssertTrue(AppScanner.isExcluded(url: URL(fileURLWithPath: "/Applications/Foo.app"), bundleID: "dev.me.app", ownBundleID: "dev.me.app"))
        XCTAssertFalse(AppScanner.isExcluded(url: URL(fileURLWithPath: "/Applications/Foo.app"), bundleID: "com.foo.Foo"))
    }

    func testUninstallGuardAllowsOnlyThatBundle() {
        let g = UninstallGuard(home: home, appURL: URL(fileURLWithPath: "/Applications/Foo.app"))
        XCTAssertTrue(g.policy.isAllowed(URL(fileURLWithPath: "/Applications/Foo.app")))
        XCTAssertTrue(g.permits(URL(fileURLWithPath: "/Applications/Foo.app")))
        XCTAssertFalse(g.permits(URL(fileURLWithPath: "/Applications/Other.app")))
        XCTAssertFalse(g.permits(URL(fileURLWithPath: "/Applications/Foo.app/Contents")))
        XCTAssertTrue(g.permits(lib.appendingPathComponent("Caches/com.foo.Foo")))
        XCTAssertFalse(g.policy.isAllowed(URL(fileURLWithPath: "/System/Applications/Mail.app")))
    }

    func testUninstallCleanerRefusesOtherAppsInSameFolder() async throws {
        let apps = tmp.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: apps.appendingPathComponent("Foo.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps.appendingPathComponent("Bar.app"), withIntermediateDirectories: true)
        // Outside home so the external-root path is exercised.
        let outsideHome = tmp.appendingPathComponent("elsewhere/home")
        try FileManager.default.createDirectory(at: outsideHome, withIntermediateDirectories: true)
        let g = UninstallGuard(home: outsideHome, appURL: apps.appendingPathComponent("Foo.app"))
        let trashed = TrashedBox()
        let cleaner = g.cleaner { url in trashed.add(url.lastPathComponent) }
        let r = await cleaner.clean([
            ScanItem(url: apps.appendingPathComponent("Foo.app"), size: 10, kind: .package),
            ScanItem(url: apps.appendingPathComponent("Bar.app"), size: 10, kind: .package),
        ])
        XCTAssertEqual(trashed.all, ["Foo.app"])
        XCTAssertEqual(r.trashedCount, 1)
        XCTAssertEqual(r.failures.count, 1)
    }
}

final class TrashedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []
    func add(_ n: String) { lock.lock(); names.append(n); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return names }
}

extension LeftoverFinder {
    static func findIsEmpty(home: URL, bundleID: String?, name: String) -> Bool {
        LeftoverFinder(home: home).find(bundleID: bundleID, names: [name]).isEmpty
    }
}
