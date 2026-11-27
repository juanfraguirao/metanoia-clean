import Foundation

/// A maintenance action. Nothing here ever runs by itself: the user picks and confirms.
enum MaintenanceTask: String, CaseIterable, Identifiable, Sendable {
    case freeRAM, flushDNS, reindexSpotlight, rebuildLaunchServices, quickLook, verifyDisk, thinSnapshots

    var id: String { rawValue }
    var titleKey: String { "maint.\(rawValue)" }
    var descriptionKey: String { "maint.\(rawValue).desc" }
    var warningKey: String? {
        switch self {
        case .reindexSpotlight, .thinSnapshots, .verifyDisk, .rebuildLaunchServices: return "maint.\(rawValue).warn"
        default: return nil
        }
    }

    var icon: String {
        switch self {
        case .freeRAM: return "memorychip"
        case .flushDNS: return "network"
        case .reindexSpotlight: return "magnifyingglass"
        case .rebuildLaunchServices: return "square.on.square"
        case .quickLook: return "eye"
        case .verifyDisk: return "internaldrive"
        case .thinSnapshots: return "clock.arrow.2.circlepath"
        }
    }

    /// Whitelisted admin command (macOS password prompt) or nil when it runs as the current user.
    var adminCommand: AdminRunner.AdminCommand? {
        switch self {
        case .freeRAM: return .purgeMemory
        case .flushDNS: return .flushDNS
        case .reindexSpotlight: return .reindexSpotlight
        case .thinSnapshots: return .thinLocalSnapshots
        case .rebuildLaunchServices, .quickLook, .verifyDisk: return nil
        }
    }

    var needsAdmin: Bool { adminCommand != nil }

    /// Executable + arguments for non-admin tasks.
    var userCommand: (path: String, args: [String])? {
        switch self {
        case .rebuildLaunchServices:
            return ("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                    ["-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"])
        case .quickLook: return ("/usr/bin/qlmanage", ["-r", "cache"])
        case .verifyDisk: return ("/usr/sbin/diskutil", ["verifyVolume", "/"])
        default: return nil
        }
    }

    /// UserDefaults key with the last successful run date.
    var lastRunKey: String { "maint.lastRun.\(rawValue)" }
}

/// Runs a user-level (non-admin) command off the main thread and returns merged stdout+stderr.
enum ProcessRunner {
    struct Failure: LocalizedError {
        let status: Int32
        let output: String
        var errorDescription: String? {
            let tail = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return tail.isEmpty ? "Exit status \(status)" : String(tail.suffix(400))
        }
    }

    static func run(_ path: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()   // drains before waiting: no pipe deadlock
                p.waitUntilExit()
                let out = String(decoding: data, as: UTF8.self)
                if p.terminationStatus == 0 { cont.resume(returning: out) }
                else { cont.resume(throwing: Failure(status: p.terminationStatus, output: out)) }
            }
        }
    }

    /// Local Time Machine snapshot names from `tmutil listlocalsnapshots /` output.
    static func parseSnapshots(_ output: String) -> [String] {
        output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }
    }
}
