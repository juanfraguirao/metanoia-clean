import Foundation

// MARK: Sources and categories

/// A browser (or "macOS recent items") whose personal traces can be cleared.
enum PrivacySource: String, CaseIterable, Identifiable, Sendable {
    case safari, chrome, firefox, edge, brave, arc, opera, recents

    var id: String { rawValue }

    enum Family: Sendable { case safari, chromium, firefox, system }

    var family: Family {
        switch self {
        case .safari: return .safari
        case .chrome, .edge, .brave, .arc, .opera: return .chromium
        case .firefox: return .firefox
        case .recents: return .system
        }
    }

    var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .firefox: return "Firefox"
        case .edge: return "Microsoft Edge"
        case .brave: return "Brave"
        case .arc: return "Arc"
        case .opera: return "Opera"
        case .recents: return L("privacy.recents.name")
        }
    }

    var bundleID: String? {
        switch self {
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .firefox: return "org.mozilla.firefox"
        case .edge: return "com.microsoft.edgemac"
        case .brave: return "com.brave.Browser"
        case .arc: return "company.thebrowser.Browser"
        case .opera: return "com.operasoftware.Opera"
        case .recents: return nil
        }
    }

    /// Folder (relative to ~/Library/Application Support and ~/Library/Caches) of Chromium-based browsers.
    fileprivate var chromiumFolder: String? {
        switch self {
        case .chrome: return "Google/Chrome"
        case .edge: return "Microsoft Edge"
        case .brave: return "BraveSoftware/Brave-Browser"
        case .arc: return "Arc/User Data"
        case .opera: return "com.operasoftware.Opera"
        default: return nil
        }
    }
}

enum PrivacyCategory: String, CaseIterable, Identifiable, Sendable {
    case cache, cookies, history, downloads, siteData, autofill, recents

    var id: String { rawValue }
    var titleKey: String { "privacy.cat.\(rawValue)" }
    var subtitleKey: String { "privacy.cat.\(rawValue).sub" }
    var icon: String {
        switch self {
        case .cache: return "internaldrive"
        case .cookies: return "circle.hexagongrid"
        case .history: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.circle"
        case .siteData: return "externaldrive.connected.to.line.below"
        case .autofill: return "text.cursor"
        case .recents: return "clock"
        }
    }
}

/// What a browser offers for a given category.
enum PrivacyAvailability: Equatable, Sendable {
    /// Can be cleared. `noteKey` is an optional localized explanation shown under the row.
    case supported(noteKey: String?)
    /// Deliberately not offered (explained with `reasonKey`).
    case unsupported(reasonKey: String)
    /// Doesn't exist for this browser; the row is hidden.
    case notApplicable
}

// MARK: Targets

/// Maps (browser, category) to the exact files/folders that get moved to the Trash.
///
/// NEVER touched, by design: `Login Data*` / `logins.json` / `key4.db` (saved passwords), the Keychain,
/// `Bookmarks` / `places.sqlite` / Safari `Bookmarks.plist` (bookmarks), `Preferences`, extensions.
/// Only paths that exist are returned. Everything is moved to the Trash by `Cleaner` (so it is undoable).
struct PrivacyTargets: Sendable {
    let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    private var library: URL { home.appendingPathComponent("Library") }
    private var support: URL { library.appendingPathComponent("Application Support") }
    private var caches: URL { library.appendingPathComponent("Caches") }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || (try? url.checkResourceIsReachable()) == true
    }

    private func subdirs(of dir: URL, where match: (String) -> Bool) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter(match).sorted().map { dir.appendingPathComponent($0) }
    }

    // MARK: Profiles

    /// Data folder(s) of the profiles of a browser (empty if it has never been run).
    func profiles(of source: PrivacySource) -> [URL] {
        switch source.family {
        case .chromium:
            guard let folder = source.chromiumFolder else { return [] }
            let root = support.appendingPathComponent(folder)
            if source == .opera { return exists(root) ? [root] : [] }   // Opera keeps a single flat profile
            return subdirs(of: root) { $0 == "Default" || $0.hasPrefix("Profile ") }
        case .firefox:
            return subdirs(of: support.appendingPathComponent("Firefox/Profiles")) { !$0.hasPrefix(".") }
        case .safari:
            let dir = library.appendingPathComponent("Safari")
            return exists(dir) ? [dir] : []
        case .system:
            return []
        }
    }

    /// Whether we found data of that browser on disk (used with the app bundle to decide if it is "installed").
    func hasProfileData(_ source: PrivacySource) -> Bool {
        if source == .recents { return true }
        if source == .safari { return true }   // Safari ships with macOS; its folder is TCC-protected
        return !profiles(of: source).isEmpty
    }

    // MARK: Availability

    func availability(_ source: PrivacySource, _ category: PrivacyCategory) -> PrivacyAvailability {
        switch (source.family, category) {
        case (.system, .recents): return .supported(noteKey: nil)
        case (.system, _), (_, .recents): return .notApplicable

        case (.safari, .autofill): return .notApplicable   // Safari AutoFill lives in the Keychain: never touched
        case (.safari, _): return .supported(noteKey: nil)

        case (.firefox, .history), (.firefox, .downloads):
            // places.sqlite holds history AND bookmarks in one file: we refuse to risk bookmarks.
            return .unsupported(reasonKey: "privacy.note.firefoxPlaces")
        case (.firefox, _): return .supported(noteKey: nil)

        case (.chromium, .downloads): return .notApplicable   // stored inside `History`
        case (.chromium, .history): return .supported(noteKey: "privacy.note.chromiumHistory")
        case (.chromium, .autofill): return .supported(noteKey: "privacy.note.chromiumAutofill")
        case (.chromium, _): return .supported(noteKey: nil)
        }
    }

    // MARK: Paths

    /// Existing files/folders to trash for a category. Empty when nothing applies.
    func urls(_ source: PrivacySource, _ category: PrivacyCategory) -> [URL] {
        guard case .supported = availability(source, category) else { return [] }
        let candidates: [URL]
        switch source.family {
        case .chromium: candidates = chromiumURLs(source, category)
        case .firefox: candidates = firefoxURLs(category)
        case .safari: candidates = safariURLs(category)
        case .system: candidates = recentItemURLs()
        }
        return candidates.filter(exists)
    }

    /// Chromium (Chrome, Edge, Brave, Arc, Opera). Per profile `P`:
    /// - cache: `P/Cache`, `P/Code Cache`, `P/GPUCache` and the same under ~/Library/Caches
    /// - cookies: `P/Cookies*` and `P/Network/Cookies*` (newer versions)
    /// - history: `P/History*` (also contains the download list)
    /// - siteData: `P/Local Storage`, `P/Session Storage`, `P/IndexedDB`
    /// - autofill: `P/Web Data*` (autofill entries, saved cards, search engines). NOT `Login Data` (passwords) nor `Bookmarks`.
    private func chromiumURLs(_ source: PrivacySource, _ category: PrivacyCategory) -> [URL] {
        guard let folder = source.chromiumFolder else { return [] }
        let cacheRoot = caches.appendingPathComponent(folder)
        var out: [URL] = []
        for p in profiles(of: source) {
            func inProfile(_ names: [String]) -> [URL] { names.map { p.appendingPathComponent($0) } }
            switch category {
            case .cache:
                out += inProfile(["Cache", "Code Cache", "GPUCache"])
                let cacheProfile = source == .opera ? cacheRoot : cacheRoot.appendingPathComponent(p.lastPathComponent)
                out += ["Cache", "Code Cache"].map { cacheProfile.appendingPathComponent($0) }
            case .cookies: out += inProfile(["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"])
            case .history: out += inProfile(["History", "History-journal"])
            case .siteData: out += inProfile(["Local Storage", "Session Storage", "IndexedDB"])
            case .autofill: out += inProfile(["Web Data", "Web Data-journal"])
            case .downloads, .recents: break
            }
        }
        return out
    }

    /// Firefox, per profile: `cache2` (in ~/Library/Caches), `cookies.sqlite*`, `formhistory.sqlite*` (autofill form data only),
    /// `storage/default/*` except `moz-extension*` (site data, keeps extension settings).
    /// NOT `places.sqlite` (bookmarks), `logins.json`, `key4.db` (passwords).
    private func firefoxURLs(_ category: PrivacyCategory) -> [URL] {
        var out: [URL] = []
        for p in profiles(of: .firefox) {
            func inProfile(_ names: [String]) -> [URL] { names.map { p.appendingPathComponent($0) } }
            switch category {
            case .cache:
                out.append(caches.appendingPathComponent("Firefox/Profiles/\(p.lastPathComponent)/cache2"))
            case .cookies: out += inProfile(["cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"])
            case .autofill: out += inProfile(["formhistory.sqlite", "formhistory.sqlite-wal", "formhistory.sqlite-shm"])
            case .siteData:
                out += subdirs(of: p.appendingPathComponent("storage/default")) { !$0.hasPrefix("moz-extension") && !$0.hasPrefix(".") }
            case .history, .downloads, .recents: break
            }
        }
        return out
    }

    /// Safari (needs Full Disk Access): `~/Library/Safari/History.db*`, `Downloads.plist` (download list),
    /// `LocalStorage`, `Databases`, `~/Library/Cookies/Cookies.binarycookies`, `~/Library/Caches/com.apple.Safari`.
    /// NOT `Bookmarks.plist`, `ReadingList`, passwords (Keychain).
    private func safariURLs(_ category: PrivacyCategory) -> [URL] {
        let safari = library.appendingPathComponent("Safari")
        let container = library.appendingPathComponent("Containers/com.apple.Safari/Data/Library")
        switch category {
        case .cache: return [caches.appendingPathComponent("com.apple.Safari"), container.appendingPathComponent("Caches/com.apple.Safari")]
        case .cookies: return [library.appendingPathComponent("Cookies/Cookies.binarycookies"),
                               container.appendingPathComponent("Cookies/Cookies.binarycookies")]
        case .history: return ["History.db", "History.db-wal", "History.db-shm", "History.db-lock"].map { safari.appendingPathComponent($0) }
        case .downloads: return [safari.appendingPathComponent("Downloads.plist")]
        case .siteData: return ["LocalStorage", "Databases"].map { safari.appendingPathComponent($0) }
        case .autofill, .recents: return []
        }
    }

    /// "Recent items": `~/Library/Application Support/com.apple.sharedfilelist/**/*RecentDocuments*` (up to two levels).
    private func recentItemURLs() -> [URL] {
        let root = support.appendingPathComponent("com.apple.sharedfilelist")
        var out: [URL] = []
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            let url = root.appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                guard name.contains("RecentDocuments") else { continue }
                for child in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] where child.contains("RecentDocuments") || child.hasSuffix(".sfl3") || child.hasSuffix(".sfl2") {
                    out.append(url.appendingPathComponent(child))
                }
            } else if name.contains("RecentDocuments") {
                out.append(url)
            }
        }
        return out
    }
}
