import XCTest
@testable import MetanoiaClean

final class AppsLaunchItemsTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-login-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func write(_ dict: [String: Any], as name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url)
        return url
    }

    func testParsesProgramArgumentsAndFlags() throws {
        let url = try write(["Label": "com.acme.helper", "ProgramArguments": ["/Applications/Acme.app/Contents/MacOS/helper", "--bg"],
                             "RunAtLoad": true], as: "com.acme.helper.plist")
        let p = try XCTUnwrap(LaunchPlistParser.parse(url: url))
        XCTAssertEqual(p.label, "com.acme.helper")
        XCTAssertEqual(p.program, "/Applications/Acme.app/Contents/MacOS/helper")
        XCTAssertEqual(p.arguments.count, 2)
        XCTAssertTrue(p.runAtLoad)
    }

    func testProgramKeyWinsAndLabelFallsBackToFileName() throws {
        let url = try write(["Program": "/usr/local/bin/x", "ProgramArguments": ["other"]], as: "my.agent.plist")
        let p = try XCTUnwrap(LaunchPlistParser.parse(url: url))
        XCTAssertEqual(p.label, "my.agent")
        XCTAssertEqual(p.program, "/usr/local/bin/x")
        XCTAssertFalse(p.runAtLoad)
    }

    func testBundleProgramAndGarbage() throws {
        let url = try write(["Label": "a.b.c", "BundleProgram": "Contents/MacOS/x"], as: "a.b.c.plist")
        let p = try XCTUnwrap(LaunchPlistParser.parse(url: url))
        XCTAssertNil(p.program)
        XCTAssertTrue(p.usesBundleProgram)
        XCTAssertNil(LaunchPlistParser.parse(data: Data("not a plist".utf8), fileName: "x.plist"))
    }

    func testListFlagsMissingProgram() throws {
        let dir = tmp.appendingPathComponent("LaunchAgents")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, prog) in [("one.plist", "/bin/ls"), ("two.plist", "/definitely/not/here")] {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["Label": name, "ProgramArguments": [prog]], format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent(name))
        }
        try Data("junk".utf8).write(to: dir.appendingPathComponent("bad.plist"))
        let items = LaunchItemScanner.list(directories: [(.userAgent, dir)])
        XCTAssertEqual(items.map(\.label), ["one.plist", "two.plist"])
        let enriched = items.map { LaunchItemScanner.enrichOne($0, listed: ["one.plist": true]) }
        XCTAssertEqual(enriched[0].programExists, true)
        XCTAssertEqual(enriched[0].loadState, .running)
        XCTAssertEqual(enriched[1].programExists, false)
        XCTAssertTrue(enriched[1].isMissingProgram)
        XCTAssertTrue(enriched[1].needsAttention)
        XCTAssertEqual(enriched[1].loadState, .notLoaded)
    }

    func testLaunchctlListParsing() {
        let out = "PID\tStatus\tLabel\n123\t0\tcom.run.ning\n-\t0\tcom.idle.one\n-\t78\tcom.failed\n"
        let m = LaunchctlList.parse(out)
        XCTAssertEqual(m["com.run.ning"], true)
        XCTAssertEqual(m["com.idle.one"], false)
        XCTAssertEqual(m.count, 3)
    }

    func testSigningOfSystemBinaryAndUnsignedScript() throws {
        XCTAssertEqual(LaunchItemScanner.signing(ofPath: "/bin/ls"), .signed)
        let script = tmp.appendingPathComponent("s.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        XCTAssertNotEqual(LaunchItemScanner.signing(ofPath: script.path), .signed)
    }

    func testOwnerResolvedFromAppPath() {
        let o = LaunchItemScanner.owner(program: "/Applications/Foo Bar.app/Contents/MacOS/helper", label: "x")
        XCTAssertEqual(o?.path, "/Applications/Foo Bar.app")
        XCTAssertNil(LaunchItemScanner.owner(program: "/usr/bin/true", label: "zz"))
    }
}
