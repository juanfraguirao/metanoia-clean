import AppKit

enum RunningApps {
    /// Snapshot of bundle identifiers of running applications.
    @MainActor static func bundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    static func snapshot() async -> Set<String> {
        await MainActor.run { bundleIDs() }
    }

    @MainActor static func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Whether a cache folder named `name` (usually a bundle id, maybe a helper's) belongs to a running app.
    static func matches(folderName name: String, running: Set<String>) -> Bool {
        running.contains(name) || running.contains { name.hasPrefix($0 + ".") || $0.hasPrefix(name + ".") }
    }
}
