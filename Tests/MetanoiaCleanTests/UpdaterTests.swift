import XCTest
import Security
@testable import MetanoiaClean

final class UpdaterTests: XCTestCase {
    private func v(_ s: String) -> SemanticVersion { SemanticVersion(s)! }

    func testParsing() {
        XCTAssertEqual(v("1.2"), v("1.2.0"))
        XCTAssertEqual(v("v1.2.3"), v("1.2.3"))
        XCTAssertEqual(v("1.2.3+build5"), v("1.2.3"))
        XCTAssertTrue(v("2.0.0-beta.1").isPrerelease)
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("abc"))
        XCTAssertNil(SemanticVersion("1..2"))
    }

    func testOrdering() {
        XCTAssertTrue(v("1.10.0") > v("1.9.3"))
        XCTAssertTrue(v("1.2") < v("1.2.1"))
        XCTAssertTrue(v("2.0.0") > v("1.99.99"))
        XCTAssertTrue(v("2.0.0-beta") < v("2.0.0"))
        XCTAssertFalse(v("1.2") < v("1.2.0"))
    }

    private let fixture = """
    {"tag_name":"v1.2.0","name":"Metanoia Clean 1.2.0","html_url":"https://github.com/x/y/releases/tag/v1.2.0",
     "published_at":"2026-11-20T10:00:00Z",
     "body":"## Changes\\n- Faster scan\\nminimum-version: 1.1.0\\n",
     "assets":[{"name":"notes.txt","browser_download_url":"https://x/notes.txt","size":3},
               {"name":"MetanoiaClean-1.2.0.dmg","browser_download_url":"https://x/MetanoiaClean-1.2.0.dmg","size":12345}]}
    """

    func testParseRelease() throws {
        let r = try UpdateChecker.parse(Data(fixture.utf8))
        XCTAssertEqual(r.version, "1.2.0")
        XCTAssertEqual(r.dmgURL?.absoluteString, "https://x/MetanoiaClean-1.2.0.dmg")
        XCTAssertEqual(r.dmgSize, 12345)
        XCTAssertEqual(r.minimumVersion, "1.1.0")
        XCTAssertFalse(r.notes.lowercased().contains("minimum-version"))
        XCTAssertTrue(r.notes.contains("Faster scan"))
        XCTAssertNotNil(r.publishedAt)
    }

    func testRequiredVersusOptional() throws {
        let r = try UpdateChecker.parse(Data(fixture.utf8))
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.0.0"), .available(r, required: true))
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.1.0"), .available(r, required: false))
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.2.0"), .upToDate)
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.3.0"), .upToDate)
    }

    func testMinimumVersionCaseInsensitive() {
        XCTAssertEqual(UpdateChecker.splitNotes("hi\nMinimum-Version: 2.0.0").minimum, "2.0.0")
        XCTAssertNil(UpdateChecker.splitNotes("minimum-version: nonsense").minimum)
    }

    func testNoDmgAsset() throws {
        let json = #"{"tag_name":"v9.0.0","body":"","assets":[{"name":"src.zip","browser_download_url":"https://x/s.zip","size":1}]}"#
        let r = try UpdateChecker.parse(Data(json.utf8))
        XCTAssertNil(r.dmgURL)
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.0.0"), .available(r, required: false))
    }

    func testInvalidJSON() {
        XCTAssertThrowsError(try UpdateChecker.parse(Data("{\"message\":\"Not Found\"}".utf8)))
        XCTAssertThrowsError(try UpdateChecker.parse(Data(#"{"tag_name":"nightly"}"#.utf8)))
    }

    func testPrereleaseTagIgnored() throws {
        let r = try UpdateChecker.parse(Data(#"{"tag_name":"v3.0.0-beta.1"}"#.utf8))
        XCTAssertEqual(UpdateChecker.evaluate(r, current: "1.0.0"), .upToDate)
    }

    func testRequirementStringBuilds() {
        var req: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(UpdateInstaller.requirementString as CFString, [], &req), errSecSuccess)
        XCTAssertNotNil(req)
        XCTAssertTrue(UpdateInstaller.requirementString.contains(AppConfig.signingCertificateSHA1))
    }

    func testSelfInstallGuard() {
        XCTAssertFalse(UpdateInstaller.canSelfInstall(bundlePath: "/Volumes/Metanoia Clean/Metanoia Clean.app"))
        XCTAssertFalse(UpdateInstaller.canSelfInstall(bundlePath: "/x/.build/debug/MetanoiaClean"))
        XCTAssertTrue(UpdateInstaller.canSelfInstall(bundlePath: "/Applications/Metanoia Clean.app"))
    }
}
