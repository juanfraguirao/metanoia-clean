import Foundation

/// Every deletion in the app passes through here. Deny first, then allow.
struct SafetyPolicy: Sendable {
    enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
        var isAllowed: Bool { self == .allowed }
    }

    static let shared = SafetyPolicy()

    let home: String
    /// Absolute paths outside $HOME that are explicitly allowed (e.g. a future "/Library/Caches" cleanup).
    let allowedExternalRoots: [String]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, allowedExternalRoots: [String] = []) {
        self.home = SafetyPolicy.resolvedPath(home)
        self.allowedExternalRoots = allowedExternalRoots
    }

    // MARK: Rules (paths relative to home, as components)

    /// Refused when the path is exactly this (the container itself, never its children).
    private static let protectedRoots: [[String]] = [
        [], ["Library"], ["Documents"], ["Desktop"], ["Pictures"], ["Movies"], ["Music"],
        ["Downloads"], ["Public"], ["Applications"], [".Trash"],
        ["Library", "Containers"], ["Library", "Group Containers"],
        ["Library", "Caches"], ["Library", "Logs"], ["Library", "Application Support"],
        ["Library", "Preferences"],
    ]

    /// Refused when the path is this or anything beneath it.
    private static let protectedTrees: [[String]] = [
        ["Library", "Mobile Documents"], ["Library", "Mail"], ["Library", "Messages"],
        ["Library", "Keychains"], ["Library", "Caches", "CloudKit"], ["Library", "Cloud Storage"],
    ]

    /// Refused when any path component starts with one of these.
    private static let protectedComponentPrefixes = ["com.apple.bird", "com.apple.nsurlsessiond"]

    private static let systemPrefixes = ["/System", "/usr", "/bin", "/sbin", "/etc", "/var/db", "/private/etc",
                                         "/private/var/db", "/Library", "/Applications", "/opt", "/dev", "/cores"]

    // MARK: Verdicts

    func verdict(for url: URL) -> Verdict {
        guard url.isFileURL else { return .refused("not a file URL") }
        let raw = url.path
        if raw.contains("..") { return .refused("path contains '..'") }
        if raw.isEmpty || raw == "/" { return .refused("filesystem root") }
        let path = SafetyPolicy.resolvedPath(url)

        // Allowed external roots win only over the generic "outside home" rule, never over system prefixes
        // other than the one they live in (e.g. /Library/Caches inside /Library).
        let insideHome = path == home || path.hasPrefix(home + "/")
        if !insideHome {
            for root in allowedExternalRoots where path.hasPrefix(root + "/") {
                let hasProtected = path.split(separator: "/").contains { c in
                    Self.protectedComponentPrefixes.contains { c.hasPrefix($0) }
                }
                if hasProtected { return .refused("protected system component") }
                return .allowed
            }
            for p in Self.systemPrefixes where path == p || path.hasPrefix(p + "/") {
                return .refused("system location")
            }
            return .refused("outside the home folder")
        }

        let rel = path == home ? [] : String(path.dropFirst(home.count + 1)).split(separator: "/").map(String.init)

        if Self.protectedRoots.contains(rel) { return .refused("protected folder") }
        for tree in Self.protectedTrees where rel.starts(with: tree) { return .refused("protected data") }
        for c in rel where Self.protectedComponentPrefixes.contains(where: { c.hasPrefix($0) }) {
            return .refused("protected system component")
        }
        return .allowed
    }

    func isAllowed(_ url: URL) -> Bool { verdict(for: url).isAllowed }

    /// Special rule for "Empty Trash": only direct children of ~/.Trash may be permanently deleted.
    func verdictForEmptyTrash(_ url: URL) -> Verdict {
        guard url.isFileURL, !url.path.contains("..") else { return .refused("invalid path") }
        let parent = SafetyPolicy.resolvedPath(url.deletingLastPathComponent())
        guard parent == home + "/.Trash" else { return .refused("not directly inside the Trash") }
        return .allowed
    }

    // MARK: Helpers

    /// Standardized path with the *parent* directory's symlinks resolved (the item itself is not followed).
    static func resolvedPath(_ url: URL) -> String {
        let std = url.standardizedFileURL
        if std.path == "/" { return "/" }
        let parent = std.deletingLastPathComponent().resolvingSymlinksInPath()
        let p = parent.appendingPathComponent(std.lastPathComponent).path
        return p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
    }
}
