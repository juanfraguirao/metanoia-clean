import Foundation

/// Finds cleanable junk. Pure scanning: nothing is deleted here.
struct SystemJunkScanner: Sendable {
    var home: URL = FileManager.default.homeDirectoryForCurrentUser
    var policy: SafetyPolicy = .shared

    /// (category titleKey, categories finished, total categories)
    typealias Progress = @Sendable (String, Int, Int) -> Void

    private struct Spec {
        let id: String, titleKey: String, subtitleKey: String, icon: String, defaultSelected: Bool
        let build: @Sendable (SystemJunkScanner, Set<String>) async -> [ScanItem]
    }

    private static let specs: [Spec] = [
        Spec(id: "userCaches", titleKey: "junk.userCaches", subtitleKey: "junk.userCaches.sub", icon: "folder.badge.gearshape", defaultSelected: true) { s, r in await s.userCaches(r) },
        Spec(id: "userLogs", titleKey: "junk.userLogs", subtitleKey: "junk.userLogs.sub", icon: "doc.text", defaultSelected: true) { s, _ in await s.userLogs() },
        Spec(id: "xcode", titleKey: "junk.xcode", subtitleKey: "junk.xcode.sub", icon: "hammer", defaultSelected: true) { s, r in await s.xcode(r) },
        Spec(id: "devCaches", titleKey: "junk.devCaches", subtitleKey: "junk.devCaches.sub", icon: "terminal", defaultSelected: true) { s, _ in await s.devCaches() },
        Spec(id: "browsers", titleKey: "junk.browsers", subtitleKey: "junk.browsers.sub", icon: "globe", defaultSelected: true) { s, r in await s.browsers(r) },
        Spec(id: "mailDownloads", titleKey: "junk.mail", subtitleKey: "junk.mail.sub", icon: "envelope", defaultSelected: false) { s, _ in await s.mailDownloads() },
        Spec(id: "iosUpdates", titleKey: "junk.iosUpdates", subtitleKey: "junk.iosUpdates.sub", icon: "iphone.gen3", defaultSelected: true) { s, _ in await s.iosUpdates() },
    ]

    func scan(progress: Progress? = nil) async -> [ScanCategory] {
        let running = await RunningApps.snapshot()
        let total = Self.specs.count
        let counter = Counter()
        var out: [(Int, ScanCategory)] = []
        await withTaskGroup(of: (Int, ScanCategory).self) { group in
            for (i, spec) in Self.specs.enumerated() {
                group.addTask {
                    progress?(spec.titleKey, await counter.value, total)
                    var items = await spec.build(self, running)
                    items = items.filter { $0.size > 0 && self.policy.isAllowed($0.url) }
                    items.sort { $0.size > $1.size }
                    let cat = ScanCategory(id: spec.id, titleKey: spec.titleKey, subtitleKey: spec.subtitleKey,
                                           icon: spec.icon, items: items, defaultSelected: spec.defaultSelected)
                    progress?(spec.titleKey, await counter.increment(), total)
                    return (i, cat)
                }
            }
            for await r in group { out.append(r) }
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1).filter { !$0.isEmpty }
    }

    private actor Counter {
        var value = 0
        func increment() -> Int { value += 1; return value }
    }

    // MARK: Helpers

    private func lib(_ path: String) -> URL { home.appendingPathComponent("Library/\(path)") }

    private func children(of dir: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [])) ?? []
        return urls.filter { ![".DS_Store", ".localized"].contains($0.lastPathComponent) }
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Builds items for URLs, computing sizes concurrently. Owners/names are plain dictionaries (no closures:
    /// optional closures in this async function crashed the release build).
    private func makeItems(_ urls: [URL], selected: Bool = true, running: Set<String> = [],
                           owners: [URL: String] = [:], names: [URL: String] = [:]) async -> [ScanItem] {
        guard !urls.isEmpty else { return [] }
        let sizes = await SizeCalculator.sizes(of: urls)
        var out: [ScanItem] = []
        out.reserveCapacity(urls.count)
        for i in 0..<min(urls.count, sizes.count) {
            let url = urls[i]
            let ownerID = owners[url]
            let isRunning = ownerID.map { RunningApps.matches(folderName: $0, running: running) } ?? false
            var item = ScanItem(url: url, size: sizes[i], isSelected: selected && !isRunning,
                                kind: .directory, name: names[url], ownerBundleID: ownerID)
            if isRunning { item.note = L("junk.appIsOpen") }
            out.append(item)
        }
        return out
    }

    // MARK: Categories

    func userCaches(_ running: Set<String>) async -> [ScanItem] {
        // Folders handled by other categories (avoid counting twice).
        let excluded: Set<String> = ["Homebrew", "pip", "CocoaPods", "Yarn", "Google", "Firefox", "Microsoft Edge",
                                     "BraveSoftware", "com.apple.Safari", "CloudKit"]
        let urls = children(of: lib("Caches")).filter { !excluded.contains($0.lastPathComponent) }
        var owners: [URL: String] = [:]
        for u in urls { owners[u] = u.lastPathComponent }
        return await makeItems(urls, running: running, owners: owners)
    }

    func userLogs() async -> [ScanItem] {
        await makeItems(children(of: lib("Logs")))
    }

    private static let xcodeID = "com.apple.dt.Xcode"

    private func xcodeItems(_ dir: String, label: String, selected: Bool = true,
                            running: Set<String>) async -> [ScanItem] {
        let urls = children(of: lib(dir))
        let id = Self.xcodeID
        var owners: [URL: String] = [:]
        var names: [URL: String] = [:]
        for u in urls { owners[u] = id; names[u] = "\(label) / \(u.lastPathComponent)" }
        var items = await makeItems(urls, selected: selected, running: running, owners: owners, names: names)
        if !selected { for i in items.indices { items[i].note = L("junk.notSelectedByDefault") } }
        return items
    }

    func xcode(_ running: Set<String>) async -> [ScanItem] {
        // Sequential on purpose: nested local funcs captured by `async let` crashed at runtime.
        var all: [ScanItem] = []
        all += await xcodeItems("Developer/Xcode/DerivedData", label: "DerivedData", running: running)
        all += await xcodeItems("Developer/Xcode/iOS DeviceSupport", label: "iOS DeviceSupport", running: running)
        all += await xcodeItems("Developer/CoreSimulator/Caches", label: "CoreSimulator Caches", running: running)
        all += await xcodeItems("Developer/Xcode/Archives", label: "Archives", selected: false, running: running)
        return all
    }

    func devCaches() async -> [ScanItem] {
        let candidates: [(String, URL)] = [
            ("npm", home.appendingPathComponent(".npm/_cacache")),
            ("Yarn", lib("Caches/Yarn")), ("Yarn", home.appendingPathComponent(".cache/yarn")),
            ("pnpm store", lib("pnpm/store")), ("pnpm store", home.appendingPathComponent(".local/share/pnpm/store")),
            ("pip", lib("Caches/pip")), ("pip", home.appendingPathComponent(".cache/pip")),
            ("Homebrew", lib("Caches/Homebrew")),
            ("CocoaPods", lib("Caches/CocoaPods")),
            ("Gradle", home.appendingPathComponent(".gradle/caches")),
        ]
        let present = candidates.filter { exists($0.1) }
        let names = Dictionary(present.map { ($0.1, $0.0) }, uniquingKeysWith: { a, _ in a })
        return await makeItems(present.map(\.1), names: names)
    }

    func browsers(_ running: Set<String>) async -> [ScanItem] {
        let candidates: [(String, String, URL)] = [
            ("Google Chrome", "com.google.Chrome", lib("Caches/Google/Chrome")),
            ("Microsoft Edge", "com.microsoft.edgemac", lib("Caches/Microsoft Edge")),
            ("Brave", "com.brave.Browser", lib("Caches/BraveSoftware/Brave-Browser")),
            ("Firefox", "org.mozilla.firefox", lib("Caches/Firefox")),
            ("Safari", "com.apple.Safari", lib("Caches/com.apple.Safari")),
        ].filter { exists($0.2) }
        let info = Dictionary(candidates.map { ($0.2, ($0.0, $0.1)) }, uniquingKeysWith: { a, _ in a })
        var owners: [URL: String] = [:]
        var names: [URL: String] = [:]
        for (url, v) in info { names[url] = v.0; owners[url] = v.1 }
        return await makeItems(candidates.map(\.2), running: running, owners: owners, names: names)
    }

    func mailDownloads() async -> [ScanItem] {
        let dir = lib("Containers/com.apple.mail/Data/Library/Mail Downloads")
        var items = await makeItems(children(of: dir), selected: false)
        for i in items.indices { items[i].note = L("junk.notSelectedByDefault") }
        return items
    }

    func iosUpdates() async -> [ScanItem] {
        let dirs = children(of: lib("iTunes")).filter { $0.lastPathComponent.hasSuffix("Software Updates") }
        let urls = dirs.flatMap { children(of: $0) }
        return await makeItems(urls)
    }
}
