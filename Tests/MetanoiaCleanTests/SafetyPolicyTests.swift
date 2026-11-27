import XCTest
@testable import MetanoiaClean

final class SafetyPolicyTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/tester")
    var policy: SafetyPolicy { SafetyPolicy(home: home) }

    private func h(_ rel: String) -> URL { home.appendingPathComponent(rel) }

    func testAllowsTypicalJunk() {
        for rel in ["Library/Caches/com.example.app", "Library/Logs/Some.log", ".npm/_cacache",
                    "Library/Developer/Xcode/DerivedData/Proj-abc", "Library/Caches/Homebrew",
                    "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/file.pdf",
                    "Downloads/old.dmg", ".Trash/thing"] {
            XCTAssertTrue(policy.isAllowed(h(rel)), rel)
        }
    }

    func testRefusesProtectedRoots() {
        for rel in ["", "Library", "Documents", "Desktop", "Pictures", "Movies", "Music", "Downloads",
                    "Library/Containers", "Library/Group Containers", "Library/Caches", ".Trash"] {
            XCTAssertFalse(policy.isAllowed(h(rel)), "root \(rel)")
        }
        XCTAssertFalse(policy.isAllowed(home))
    }

    func testRefusesProtectedTrees() {
        for rel in ["Library/Mobile Documents", "Library/Mobile Documents/com~apple~CloudDocs/x",
                    "Library/Mail", "Library/Mail/V10/Mailboxes", "Library/Messages", "Library/Messages/chat.db",
                    "Library/Keychains", "Library/Keychains/login.keychain-db",
                    "Library/Caches/CloudKit", "Library/Caches/CloudKit/abc",
                    "Library/Caches/com.apple.bird", "Library/Caches/com.apple.bird/x",
                    "Library/Caches/com.apple.nsurlsessiond", "Library/Caches/com.apple.nsurlsessiond/Downloads"] {
            XCTAssertFalse(policy.isAllowed(h(rel)), rel)
        }
    }

    func testRefusesSystemAndOutsideHome() {
        for p in ["/System", "/System/Library/x", "/usr/bin/ls", "/bin/sh", "/Library", "/Library/Caches/foo",
                  "/", "/Applications/Safari.app", "/Users/other/Library/Caches/x", "/tmp/x", "/private/etc/hosts",
                  "/Users", "/Users/tester2/Documents"] {
            XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: p)), p)
        }
    }

    func testRefusesDotDot() {
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/Users/tester/Library/Caches/../Documents")))
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/Users/tester/Library/Caches/x/../../..")))
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/Users/tester/Library/Caches/a..b")))
    }

    func testPrefixLookalikesAreNotRefused() {
        // "Library/Mail Downloads"-style names must not be caught by the "Library/Mail" tree.
        XCTAssertTrue(policy.isAllowed(h("Library/MailStuff/cache")))
        XCTAssertTrue(policy.isAllowed(h("Documents2/x")))
        // But Documents contents are fine to evaluate: only the root is protected.
        XCTAssertTrue(policy.isAllowed(h("Documents/old.zip")))
    }

    func testAllowedExternalRootsStillRespectsSystem() {
        let p = SafetyPolicy(home: home, allowedExternalRoots: ["/Library/Caches"])
        XCTAssertTrue(p.isAllowed(URL(fileURLWithPath: "/Library/Caches/com.foo")))
        XCTAssertFalse(p.isAllowed(URL(fileURLWithPath: "/Library/Caches")))
        XCTAssertFalse(p.isAllowed(URL(fileURLWithPath: "/Library/Caches/com.apple.bird/x")))
        XCTAssertFalse(p.isAllowed(URL(fileURLWithPath: "/Library/Preferences/x")))
        XCTAssertFalse(p.isAllowed(URL(fileURLWithPath: "/System/Library/Caches/x")))
    }

    func testEmptyTrashRule() {
        XCTAssertTrue(policy.verdictForEmptyTrash(h(".Trash/file")).isAllowed)
        XCTAssertFalse(policy.verdictForEmptyTrash(h(".Trash/dir/file")).isAllowed)
        XCTAssertFalse(policy.verdictForEmptyTrash(h("Documents/file")).isAllowed)
        XCTAssertFalse(policy.verdictForEmptyTrash(h(".Trash/../Documents")).isAllowed)
    }

    func testNonFileURLRefused() {
        XCTAssertFalse(policy.isAllowed(URL(string: "https://example.com/Library/Caches/x")!))
    }
}
