import XCTest
@testable import MetanoiaClean

final class SystemMonitorTests: XCTestCase {
    func testPSParserHandlesHeaderSpacesAndGarbage() {
        let out = """
          PID  %CPU    RSS COMM
            1   0.0  11264 launchd
          412  12.5 204800 Google Chrome Helper
          999 101.3   5120 node
        not a line
          7   x   1 broken
        """
        let procs = PSParser.parse(out)
        XCTAssertEqual(procs.map(\.pid), [1, 412, 999])
        XCTAssertEqual(procs[1].name, "Google Chrome Helper")
        XCTAssertEqual(procs[1].cpu, 12.5, accuracy: 0.001)
        XCTAssertEqual(procs[1].rssBytes, 204_800 * 1024)
        XCTAssertEqual(PSParser.topByCPU(procs, count: 2).map(\.pid), [999, 412])
        XCTAssertEqual(PSParser.topByMemory(procs, count: 1).map(\.pid), [412])
    }

    func testCPUUsageDelta() {
        let a = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let b = CPUTicks(user: 160, system: 70, idle: 920, nice: 0)   // busy +80, total +150
        XCTAssertEqual(CPUTicks.usage(from: a, to: b), 80.0 / 150.0, accuracy: 0.0001)
        XCTAssertEqual(CPUTicks.usage(from: b, to: b), 0)              // no time elapsed
        XCTAssertEqual(CPUTicks.usage(from: b, to: a), 0)              // counters went backwards
        let allBusy = CPUTicks(user: 200, system: 50, idle: 850, nice: 0)
        XCTAssertEqual(CPUTicks.usage(from: a, to: allBusy), 1, accuracy: 0.0001)
    }

    func testNetworkRatesAndWrap() {
        let a = NetCounters(received: 1_000, sent: 500, time: 10)
        let b = NetCounters(received: 3_000, sent: 1_500, time: 12)
        let r = NetCounters.rates(from: a, to: b)
        XCTAssertEqual(r.down, 1_000, accuracy: 0.001)
        XCTAssertEqual(r.up, 500, accuracy: 0.001)
        // 32-bit wrap
        let near = UInt64(UInt32.max) - 99
        XCTAssertEqual(NetCounters.delta(near, 100), 200)
        XCTAssertEqual(NetCounters.rates(from: a, to: a).down, 0)
    }

    func testMemoryAndFormats() {
        let m = MemoryStats(total: 16_000, app: 4_000, wired: 2_000, compressed: 1_000, cached: 3_000)
        XCTAssertEqual(m.used, 7_000)
        XCTAssertEqual(m.usedFraction, 7.0 / 16.0, accuracy: 0.0001)
        XCTAssertEqual(MemoryStats.pressure(fromLevel: 4), .critical)
        XCTAssertEqual(Format.uptime(90_000), "1d 1h 0m")
        XCTAssertEqual(Format.percent(0.456), 0.456.formatted(.percent.precision(.fractionLength(0))))
        XCTAssertTrue(Format.percent(0.456).hasPrefix("46"))
        XCTAssertEqual(Format.duration(minutes: 125), "2h 5m")
    }

    func testSnapshotParsing() {
        let out = "Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-01-120000.local\ncom.apple.TimeMachine.2026-11-02-120000.local\n"
        XCTAssertEqual(ProcessRunner.parseSnapshots(out).count, 2)
    }

    func testSamplerEngineReturnsSaneValues() {
        let engine = SamplerEngine()
        _ = engine.sample()
        let s = engine.sample()
        XCTAssertGreaterThanOrEqual(s.cpu, 0)
        XCTAssertLessThanOrEqual(s.cpu, 1)
        XCTAssertGreaterThan(s.memory.total, 0)
        XCTAssertGreaterThan(s.diskTotal, 0)
        XCTAssertGreaterThan(s.uptime, 0)
    }

    func testAdminWhitelist() {
        for c in AdminRunner.AdminCommand.allCases { XCTAssertTrue(AdminRunner.isWhitelisted(c.rawValue)) }
        XCTAssertFalse(AdminRunner.isWhitelisted("/bin/rm -rf /"))
        XCTAssertFalse(AdminRunner.isWhitelisted("/usr/sbin/purge; /bin/rm -rf ~"))
        XCTAssertTrue(AdminRunner.isWhitelisted("/usr/bin/tmutil thinlocalsnapshots / 10000000000 4"))
        // Every admin maintenance task maps to a whitelisted command; user tasks to none.
        for t in MaintenanceTask.allCases {
            XCTAssertEqual(t.needsAdmin, t.userCommand == nil)
        }
    }

    func testRawAdminRunnerRejectsNonWhitelisted() async {
        do { _ = try await AdminRunner.run(raw: "/bin/echo hi"); XCTFail("should throw") }
        catch AdminRunner.AdminError.notWhitelisted {}
        catch { XCTFail("wrong error \(error)") }
    }
}

final class SystemSamplerSafetyTests: XCTestCase {
    func testProcessSampleDefaultsToNotQuittableAndStaysEquatable() {
        let a = ProcessSample(pid: 1, cpu: 1, rssBytes: 2, name: "x")
        XCTAssertFalse(a.canQuit)
        var b = a; b.canQuit = true
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(SamplerEngine.markingQuittable(ProcessSample(pid: 1, cpu: 0, rssBytes: 0, name: "launchd")).canQuit)
        let me = ProcessInfo.processInfo.processIdentifier
        XCTAssertFalse(SamplerEngine.markingQuittable(ProcessSample(pid: me, cpu: 0, rssBytes: 0, name: "self")).canQuit)
    }

    @MainActor func testHeartbeatWatchdogStopsAbandonedSampler() async throws {
        let sampler = SystemSampler()
        sampler.acquire()
        XCTAssertTrue(sampler.isRunning)
        sampler.heartbeat()
        sampler.release()
        XCTAssertFalse(sampler.isRunning)
        sampler.release()   // extra release never goes negative
        sampler.acquire()
        XCTAssertTrue(sampler.isRunning)
        sampler.release()
        XCTAssertFalse(sampler.isRunning)
    }
}
