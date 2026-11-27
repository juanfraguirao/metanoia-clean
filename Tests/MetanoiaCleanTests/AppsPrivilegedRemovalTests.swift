import XCTest
@testable import MetanoiaClean

final class AppsPrivilegedRemovalTests: XCTestCase {
    func testScriptEscapesQuotesAndBackslashes() {
        XCTAssertEqual(PrivilegedRemoval.escape(#"a"b\c"#), #"a\"b\\c"#)
        XCTAssertEqual(PrivilegedRemoval.script(forPath: #"/Applications/My "App".app"#),
                       #"tell application "Finder" to delete (POSIX file "/Applications/My \"App\".app" as alias)"#)
    }

    func testErrorCodeMapping() {
        XCTAssertEqual(RemovalIssue.from(appleEventError: -1743, message: nil), .notAllowed)
        XCTAssertEqual(RemovalIssue.from(appleEventError: -128, message: "x"), .cancelled)
        XCTAssertEqual(RemovalIssue.from(appleEventError: -600, message: "boom"), .failed("boom"))
    }

    func testPermissionErrorDetection() {
        XCTAssertTrue(PrivilegedRemoval.isPermissionError(CocoaError(.fileWriteNoPermission)))
        XCTAssertTrue(PrivilegedRemoval.isPermissionError(POSIXError(.EACCES)))
        let wrapped = NSError(domain: "x", code: 1, userInfo: [NSUnderlyingErrorKey: POSIXError(.EPERM)])
        XCTAssertTrue(PrivilegedRemoval.isPermissionError(wrapped))
        XCTAssertFalse(PrivilegedRemoval.isPermissionError(CocoaError(.fileNoSuchFile)))
    }

    func testFallbackOnlyForSelectedAppBundle() async {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mc-priv-\(UUID().uuidString)")
        let app = home.appendingPathComponent("Applications/Foo.app")
        try? FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let g = UninstallGuard(home: home, appURL: app)
        XCTAssertTrue(g.allowsPrivilegedRemoval(of: app))
        XCTAssertFalse(g.allowsPrivilegedRemoval(of: home.appendingPathComponent("Applications/Other.app")))
        XCTAssertFalse(UninstallGuard(home: home, appURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
            .allowsPrivilegedRemoval(of: URL(fileURLWithPath: "/System/Applications/Calculator.app")))

        let called = RemovalIssueBox()
        let deny: @Sendable (URL) throws -> Void = { _ in throw CocoaError(.fileWriteNoPermission) }
        let cleaner = g.cleaner(trash: deny, privileged: { _ in
            called.set(.cancelled); throw PrivilegedRemovalError(issue: .cancelled)
        }, issues: called)
        let r = await cleaner.clean([ScanItem(url: app, size: 1, kind: .package, name: "Foo")])
        XCTAssertEqual(r.trashedCount, 0)
        XCTAssertEqual(called.issue, .cancelled)
        XCTAssertEqual(r.failures.count, 1)
    }
}
