import AppKit

enum Permissions {
    static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Probes TCC-protected locations. EPERM/EACCES on an existing path means Full Disk Access is missing.
    /// If no probe path exists the answer is inconclusive and we return true (don't nag).
    static func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let probes = ["\(home)/Library/Safari/Bookmarks.plist", "\(home)/Library/Mail",
                      "\(home)/Library/Safari", "\(home)/.Trash"]
        for path in probes {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            if errno == EPERM || errno == EACCES { return false }
        }
        return true
    }

    /// Quits and reopens the app (macOS applies a new Full Disk Access grant on relaunch).
    @MainActor static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(fullDiskAccessURL)
    }
}
