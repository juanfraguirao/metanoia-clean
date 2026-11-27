import Foundation

/// A support file/folder that belongs to an app (or looks orphaned).
struct Leftover: Hashable, Sendable {
    let url: URL
    /// Library sub-folder it was found in ("Application Support", "Caches"…).
    let location: String
    /// Ambiguous matches are shown but start unselected.
    let isAmbiguous: Bool
}

/// Conservative leftover matching. Only EXACT bundle ids and EXACT app-name folders; never substring matches.
struct LeftoverFinder: Sendable {
    let home: URL
    var library: URL { home.appendingPathComponent("Library") }

    /// Names too generic to match on their own (a folder called "Data" can belong to anything).
    static let genericNames: Set<String> = [
        "data", "help", "app", "apps", "tool", "tools", "test", "tests", "player", "editor", "notes", "note", "mail",
        "music", "photo", "photos", "video", "videos", "game", "games", "studio", "helper", "update", "updater",
        "desktop", "client", "server", "setup", "install", "installer", "preview", "utility", "utilities",
        "calculator", "terminal", "console", "browser", "manager", "assistant", "launcher", "store", "cloud",
        "sync", "backup", "files", "file", "text", "code", "chat", "remote", "shared", "common", "system", "cache",
        "caches", "logs", "log", "preferences", "settings", "support", "library", "default", "main", "user", "users",
        "agent", "service", "services", "plugin", "plugins", "temp", "tmp", "resources", "documents", "download",
        "downloads", "media", "audio", "image", "images", "office", "work", "project", "projects", "free", "pro",
    ]

    static func isUsableName(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 4 && !genericNames.contains(t.lowercased())
    }

    /// Reverse-DNS style id that is specific enough to match on. Apple ids are ignored on purpose.
    static func isUsableBundleID(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.count >= 5 && lower.contains(".") && !lower.hasPrefix("com.apple.")
    }

    private enum Match { case exact, ambiguous }

    private func entries(_ sub: String) -> [String] {
        let dir = sub.hasPrefix("/") ? URL(fileURLWithPath: sub) : library.appendingPathComponent(sub)
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// Leftovers of an app, by bundle id and by exact app names (e.g. display name, file name).
    func find(bundleID: String?, names: [String]) -> [Leftover] {
        let bid: String? = bundleID.flatMap { Self.isUsableBundleID($0) ? $0 : nil }
        if let raw = bundleID, raw.lowercased().hasPrefix("com.apple.") { return [] }
        var usable: [String] = []
        for n in names where Self.isUsableName(n) && !usable.contains(where: { Self.same($0, n) }) { usable.append(n) }
        guard bid != nil || !usable.isEmpty else { return [] }

        var found: [Leftover] = []
        var seen = Set<String>()
        func add(_ sub: String, _ name: String, _ match: Match) {
            let url = library.appendingPathComponent(sub).appendingPathComponent(name)
            guard seen.insert(url.path).inserted else { return }
            found.append(Leftover(url: url, location: sub, isAmbiguous: match == .ambiguous))
        }
        func scan(_ sub: String, _ matcher: (String) -> Match?) {
            for name in entries(sub).sorted() { if let m = matcher(name) { add(sub, name, m) } }
        }
        func nameOrID(_ n: String) -> Match? {
            if let bid, Self.same(n, bid) { return .exact }
            if usable.contains(where: { Self.same($0, n) }) { return .exact }
            return nil
        }

        scan("Application Support", nameOrID)
        scan("Caches", nameOrID)
        scan("Logs", nameOrID)
        if let bid {
            scan("Preferences") { Self.same($0, bid + ".plist") ? .exact : nil }
            scan("Preferences/ByHost") { n in
                let lower = n.lowercased(), prefix = bid.lowercased() + "."
                guard lower.hasPrefix(prefix), lower.hasSuffix(".plist") else { return nil }
                let middle = String(n.dropFirst(prefix.count).dropLast(".plist".count))
                return UUID(uuidString: middle) != nil ? .exact : nil
            }
            scan("Saved Application State") { Self.same($0, bid + ".savedState") ? .exact : nil }
            scan("Containers") { Self.same($0, bid) ? .exact : nil }
            scan("Group Containers") { n in
                if Self.same(n, bid) || Self.same(n, "group." + bid) { return .exact }
                // "<TEAMID>.<bundle id>": the team id is exactly 10 uppercase letters/digits.
                guard n.lowercased().hasSuffix("." + bid.lowercased()) else { return nil }
                let team = String(n.dropLast(bid.count + 1))
                let ok = team.count == 10 && team.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
                return ok ? .exact : nil
            }
            scan("HTTPStorages") { n in
                (Self.same(n, bid) || Self.same(n, bid + ".binarycookies")) ? .exact : nil
            }
            scan("WebKit") { Self.same($0, bid) ? .exact : nil }
            scan("Cookies") { Self.same($0, bid + ".binarycookies") ? .exact : nil }
            scan("Application Scripts") { Self.same($0, bid) ? .exact : nil }
            scan("LaunchAgents") { n in
                if Self.same(n, bid + ".plist") { return .exact }
                let lower = n.lowercased()
                return lower.hasPrefix(bid.lowercased() + ".") && lower.hasSuffix(".plist") ? .ambiguous : nil
            }
        }
        return found
    }

    /// Reverse-DNS names (at least two dots), excluding com.apple.*. Cheap string rule shared by both scans.
    static func isOrphanCandidateID(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.filter { $0 == "." }.count >= 2 && !lower.hasPrefix("com.apple.")
            && !lower.hasPrefix(".") && !lower.contains("com.apple.")
    }

    /// Support folders / prefs in Application Support and Preferences whose id belongs to no installed app.
    func orphans(isInstalled: (String) -> Bool) -> [Leftover] {
        var out: [Leftover] = []
        for name in entries("Application Support").sorted() where Self.isOrphanCandidateID(name) && !isInstalled(name) {
            out.append(Leftover(url: library.appendingPathComponent("Application Support/\(name)"),
                                location: "Application Support", isAmbiguous: true))
        }
        for name in entries("Preferences").sorted() where name.hasSuffix(".plist") {
            let id = String(name.dropLast(".plist".count))
            guard Self.isOrphanCandidateID(id), !isInstalled(id) else { continue }
            out.append(Leftover(url: library.appendingPathComponent("Preferences/\(name)"),
                                location: "Preferences", isAmbiguous: true))
        }
        return out
    }
}

/// Decides what may be trashed for an uninstall: the app bundle itself, plus anything under the home folder.
/// The shared `SafetyPolicy` is built so that ONLY the chosen app's folder root is allowed outside home.
struct UninstallGuard: Sendable {
    let home: URL
    let appURL: URL

    var appPath: String { SafetyPolicy.resolvedPath(appURL) }
    private var homePath: String { SafetyPolicy.resolvedPath(home) }
    private var appIsInHome: Bool { appPath.hasPrefix(homePath + "/") }

    /// `SafetyPolicy` only supports whole external roots, so we allow the folder holding the bundle and
    /// then `permits` narrows it back down to exactly the bundle.
    var policy: SafetyPolicy {
        let parent = SafetyPolicy.resolvedPath(appURL.deletingLastPathComponent())
        return SafetyPolicy(home: home, allowedExternalRoots: appIsInHome ? [] : [parent])
    }

    func permits(_ url: URL) -> Bool {
        let p = SafetyPolicy.resolvedPath(url)
        if p == appPath { return appURL.pathExtension.lowercased() == "app" }
        return p.hasPrefix(homePath + "/")
    }

    /// The privileged (Finder) fallback applies only to exactly the selected `.app` bundle, never to system or Apple apps.
    func allowsPrivilegedRemoval(of url: URL) -> Bool {
        let p = SafetyPolicy.resolvedPath(url)
        guard p == appPath, appURL.pathExtension.lowercased() == "app", !p.hasPrefix("/System/") else { return false }
        let plist = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        if let id = (plist?["CFBundleIdentifier"] as? String)?.lowercased(), id.hasPrefix("com.apple.") { return false }
        return true
    }

    /// `privileged` is tried when the normal move to the Trash fails for lack of permissions; pass nil to disable.
    func cleaner(trash: (@Sendable (URL) throws -> Void)? = nil,
                 privileged: (@Sendable (URL) throws -> Void)? = PrivilegedRemoval.finderDelete,
                 issues: RemovalIssueBox? = nil) -> Cleaner {
        var c = Cleaner(policy: policy)
        let backend = trash ?? c.trash
        let guardCopy = self
        c.trash = { url in
            guard guardCopy.permits(url) else {
                throw NSError(domain: "MetanoiaClean", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Path not permitted for uninstall"])
            }
            do { try backend(url) } catch {
                guard let privileged, PrivilegedRemoval.isPermissionError(error),
                      guardCopy.allowsPrivilegedRemoval(of: url) else { throw error }
                do { try privileged(url) } catch {
                    if let e = error as? PrivilegedRemovalError { issues?.set(e.issue) }
                    throw error
                }
            }
        }
        return c
    }
}
