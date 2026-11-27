import XCTest
@testable import MetanoiaClean

final class SystemPrivacyTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mc-priv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func touch(_ rel: String, dir: Bool = false) throws {
        let url = home.appendingPathComponent(rel)
        if dir { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 10).write(to: url)
        }
    }

    func testChromeTargetsNeverIncludePasswordsOrBookmarks() throws {
        let base = "Library/Application Support/Google/Chrome/Default"
        for f in ["History", "History-journal", "Cookies", "Network/Cookies", "Web Data", "Login Data", "Bookmarks", "Preferences"] { try touch("\(base)/\(f)") }
        for d in ["Local Storage", "Cache"] { try touch("\(base)/\(d)", dir: true) }
        try touch("Library/Caches/Google/Chrome/Default/Cache", dir: true)
        let t = PrivacyTargets(home: home)
        var all: [URL] = []
        for c in PrivacyCategory.allCases { all += t.urls(.chrome, c) }
        let names = Set(all.map { $0.lastPathComponent })
        XCTAssertTrue(names.isSuperset(of: ["History", "Cookies", "Web Data", "Local Storage", "Cache"]))
        XCTAssertFalse(names.contains("Login Data"))
        XCTAssertFalse(names.contains("Bookmarks"))
        XCTAssertFalse(names.contains("Preferences"))
        XCTAssertEqual(t.urls(.chrome, .history).count, 2)
        XCTAssertEqual(t.urls(.chrome, .cache).count, 2)   // profile Cache + ~/Library/Caches copy
        // All targets must pass the safety policy.
        let policy = SafetyPolicy(home: home)
        for u in all { XCTAssertTrue(policy.isAllowed(u), "\(u.path) refused") }
    }

    func testFirefoxSkipsPlacesAndExtensions() throws {
        let p = "Library/Application Support/Firefox/Profiles/abc.default"
        for f in ["places.sqlite", "cookies.sqlite", "formhistory.sqlite", "logins.json", "key4.db"] { try touch("\(p)/\(f)") }
        try touch("\(p)/storage/default/https+++example.com", dir: true)
        try touch("\(p)/storage/default/moz-extension+++uuid", dir: true)
        let t = PrivacyTargets(home: home)
        XCTAssertEqual(t.availability(.firefox, .history), .unsupported(reasonKey: "privacy.note.firefoxPlaces"))
        XCTAssertTrue(t.urls(.firefox, .history).isEmpty)
        XCTAssertEqual(t.urls(.firefox, .cookies).map(\.lastPathComponent), ["cookies.sqlite"])
        XCTAssertEqual(t.urls(.firefox, .siteData).map(\.lastPathComponent), ["https+++example.com"])
        XCTAssertEqual(t.urls(.firefox, .autofill).map(\.lastPathComponent), ["formhistory.sqlite"])
    }

    func testSafariAndRecents() throws {
        for f in ["Library/Safari/History.db", "Library/Safari/Bookmarks.plist", "Library/Cookies/Cookies.binarycookies",
                  "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.RecentDocuments.sfl3",
                  "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.FavoriteItems.sfl3"] { try touch(f) }
        let t = PrivacyTargets(home: home)
        XCTAssertEqual(t.urls(.safari, .history).map(\.lastPathComponent), ["History.db"])
        XCTAssertEqual(t.urls(.safari, .cookies).map(\.lastPathComponent), ["Cookies.binarycookies"])
        XCTAssertEqual(t.availability(.safari, .autofill), .notApplicable)
        XCTAssertEqual(t.urls(.recents, .recents).count, 1)
        let policy = SafetyPolicy(home: home)
        for u in t.urls(.safari, .history) + t.urls(.safari, .cookies) + t.urls(.recents, .recents) { XCTAssertTrue(policy.isAllowed(u)) }
    }

    func testNothingInstalledYieldsNothing() {
        let t = PrivacyTargets(home: home)
        for s in PrivacySource.allCases { for c in PrivacyCategory.allCases { XCTAssertTrue(t.urls(s, c).isEmpty) } }
    }
}
