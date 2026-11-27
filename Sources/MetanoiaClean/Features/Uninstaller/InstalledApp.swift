import AppKit
import CoreServices

/// One removable application found on disk.
struct InstalledApp: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?
    var size: Int64
    let lastUsed: Date?
    let isAppStore: Bool
    let isRootOwned: Bool

    static let unusedDays = 90
    static let largeBytes: Int64 = 1_000_000_000

    /// Unknown last-used dates are NOT considered unused (we never guess).
    var isUnused: Bool {
        guard let lastUsed else { return false }
        return lastUsed < Date().addingTimeInterval(-Double(Self.unusedDays) * 86_400)
    }
    var isLarge: Bool { size >= Self.largeBytes }
}

/// Every bundle id known to be installed; used to decide whether a support folder is orphaned.
struct InstalledIDs: Sendable {
    var ids: Set<String>

    func contains(_ id: String) -> Bool {
        let lower = id.lowercased()
        // Helpers share a prefix with their parent app ("com.foo.app.helper" vs "com.foo.app").
        if ids.contains(where: { $0 == lower || lower.hasPrefix($0 + ".") || $0.hasPrefix(lower + ".") }) { return true }
        // Launch Services knows apps installed anywhere (external volumes, ~/Downloads, Setapp...).
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
           FileManager.default.fileExists(atPath: url.path) { return true }
        return false
    }
}

enum AppScanner {
    static func roots(home: URL) -> [URL] {
        [URL(fileURLWithPath: "/Applications"),
         URL(fileURLWithPath: "/Applications/Utilities"),
         home.appendingPathComponent("Applications")]
    }

    /// Apple system apps and this app itself are never removable.
    static func isExcluded(url: URL, bundleID: String?, ownBundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        let path = url.standardizedFileURL.path
        if path.hasPrefix("/System/") { return true }
        if let id = bundleID?.lowercased() {
            if id.hasPrefix("com.apple.") { return true }
            if let own = ownBundleID?.lowercased(), id == own { return true }
        }
        if url.lastPathComponent == "\(AppConfig.appName).app" { return true }
        if url.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL { return true }
        return false
    }

    /// Synchronous listing (call off the main thread). Sizes are left at 0 and filled in later.
    static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (apps: [InstalledApp], ids: InstalledIDs) {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        var ids = Set<String>()
        var seen = Set<String>()
        for root in roots(home: home) {
            let entries = (try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
            for url in entries where url.pathExtension.lowercased() == "app" {
                if Task.isCancelled { return (apps, InstalledIDs(ids: ids)) }
                let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
                let bundleID = (plist?["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespaces)
                if let bundleID, !bundleID.isEmpty { ids.insert(bundleID.lowercased()) }
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
                if isExcluded(url: url, bundleID: bundleID) { continue }
                guard seen.insert(url.standardizedFileURL.path).inserted else { continue }

                let fileName = url.deletingPathExtension().lastPathComponent
                let name = (plist?["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (plist?["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? fileName
                let owner = (try? fm.attributesOfItem(atPath: url.path))?[.ownerAccountID] as? NSNumber
                apps.append(InstalledApp(
                    url: url, name: name, bundleID: bundleID?.isEmpty == true ? nil : bundleID,
                    version: plist?["CFBundleShortVersionString"] as? String,
                    size: 0, lastUsed: lastUsedDate(url),
                    isAppStore: fm.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path),
                    isRootOwned: owner?.intValue == 0))
            }
        }
        return (apps, InstalledIDs(ids: ids))
    }

    static func lastUsedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
