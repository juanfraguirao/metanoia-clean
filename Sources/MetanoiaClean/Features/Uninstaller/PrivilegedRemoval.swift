import Foundation
import AppKit

/// Why the app bundle could not be removed with the Finder fallback.
enum RemovalIssue: Equatable, Sendable {
    case notAllowed            // Finder automation denied (-1743)
    case cancelled             // user cancelled the password prompt (-128)
    case failed(String)

    /// Maps an Apple Event error number to an issue.
    static func from(appleEventError code: Int, message: String?) -> RemovalIssue {
        switch code {
        case -1743: return .notAllowed
        case -128: return .cancelled
        default: return .failed(message ?? "Error \(code)")
        }
    }
}

struct PrivilegedRemovalError: LocalizedError, Sendable {
    let issue: RemovalIssue
    var errorDescription: String? {
        switch issue {
        case .notAllowed: return L("uninst.fail.notAllowed")
        case .cancelled: return L("uninst.fail.cancelled")
        case .failed(let m): return L("uninst.fail.generic", m)
        }
    }
}

/// Thread-safe holder for the last removal issue reported by the privileged fallback.
final class RemovalIssueBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: RemovalIssue?
    var issue: RemovalIssue? { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ issue: RemovalIssue?) { lock.lock(); value = issue; lock.unlock() }
}

enum PrivilegedRemoval {
    /// True for "no permission" failures (Cocoa 513/257 or POSIX EPERM/EACCES), also when wrapped as an underlying error.
    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code) { return true }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(EPERM) || ns.code == Int(EACCES) { return true }
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isPermissionError(under) }
        return false
    }

    /// Escapes a string for use inside an AppleScript double-quoted literal.
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func script(forPath path: String) -> String {
        "tell application \"Finder\" to delete (POSIX file \"\(escape(path))\" as alias)"
    }

    /// Asks Finder to delete the bundle (native password prompt, supports "Put Back") and verifies it is gone.
    /// Blocking: call off the main thread.
    static func finderDelete(_ url: URL) throws {
        var info: NSDictionary?
        let result = NSAppleScript(source: script(forPath: url.path))?.executeAndReturnError(&info)
        if result == nil {
            let code = (info?[NSAppleScript.errorNumber] as? Int) ?? 0
            let message = info?[NSAppleScript.errorMessage] as? String
            throw PrivilegedRemovalError(issue: .from(appleEventError: code, message: message))
        }
        if FileManager.default.fileExists(atPath: url.path) {
            throw PrivilegedRemovalError(issue: .failed(L("uninst.fail.stillThere")))
        }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
