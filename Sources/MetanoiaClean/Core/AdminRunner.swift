import Foundation

/// Runs a whitelisted shell command with administrator privileges (system password prompt).
enum AdminRunner {
    enum AdminCommand: String, CaseIterable, Sendable {
        case flushDNS = "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"
        case reindexSpotlight = "/usr/bin/mdutil -E /"
        case purgeMemory = "/usr/sbin/purge"
        case rebuildLaunchServices = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -kill -r -domain local -domain system -domain user"
        /// Thins Time Machine local snapshots: asks to free up to 10 GB, urgency 4.
        case thinLocalSnapshots = "/usr/bin/tmutil thinlocalsnapshots / 10000000000 4"
    }

    enum AdminError: LocalizedError {
        case notWhitelisted
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .notWhitelisted: return "Command is not whitelisted."
            case .failed(let m): return m
            }
        }
    }

    static func isWhitelisted(_ command: String) -> Bool {
        AdminCommand.allCases.contains { $0.rawValue == command }
    }

    static func run(_ command: AdminCommand) async throws -> String {
        try await run(raw: command.rawValue)
    }

    /// Runs a raw string only if it is exactly one of the whitelisted commands.
    static func run(raw command: String) async throws -> String {
        guard isWhitelisted(command) else { throw AdminError.notWhitelisted }
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var error: NSDictionary?
                let output = NSAppleScript(source: source)?.executeAndReturnError(&error)
                if let error {
                    cont.resume(throwing: AdminError.failed((error[NSAppleScript.errorMessage] as? String) ?? "Unknown error"))
                } else {
                    cont.resume(returning: output?.stringValue ?? "")
                }
            }
        }
    }
}
