import AppKit

/// One selectable row (a category of one browser).
struct PrivacyCategoryReport: Identifiable, Sendable {
    let category: PrivacyCategory
    var items: [ScanItem]
    var availability: PrivacyAvailability
    var id: String { category.rawValue }
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var isSupported: Bool { if case .supported = availability { return true } else { return false } }
}

struct BrowserReport: Identifiable, Sendable {
    let source: PrivacySource
    var appURL: URL?
    var categories: [PrivacyCategoryReport]
    /// Safari data can't be read without Full Disk Access.
    var needsFullDiskAccess: Bool
    var id: String { source.rawValue }
    var totalSize: Int64 { categories.reduce(0) { $0 + $1.size } }
}

enum PrivacyScanner {
    /// Detects installed browsers (app bundle or profile folder) and sizes what can be cleared. Off the main thread.
    static func scan(targets: PrivacyTargets = PrivacyTargets(), hasFullDiskAccess: Bool) async -> [BrowserReport] {
        var reports: [BrowserReport] = []
        for source in PrivacySource.allCases {
            if Task.isCancelled { break }
            let appURL = source.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            let installed = appURL != nil || (source != .safari && source != .recents && targets.hasProfileData(source))
            guard installed || source == .recents else { continue }

            if source == .safari && !hasFullDiskAccess {
                reports.append(BrowserReport(source: .safari, appURL: appURL, categories: [], needsFullDiskAccess: true))
                continue
            }

            var cats: [PrivacyCategoryReport] = []
            for category in PrivacyCategory.allCases {
                let availability = targets.availability(source, category)
                switch availability {
                case .notApplicable: continue
                case .unsupported:
                    cats.append(.init(category: category, items: [], availability: availability))
                case .supported:
                    let urls = targets.urls(source, category)
                    guard !urls.isEmpty else { continue }
                    let sizes = await SizeCalculator.sizes(of: urls)
                    var items: [ScanItem] = []
                    for (url, size) in zip(urls, sizes) {
                        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                        items.append(ScanItem(url: url, size: size, isSelected: false, kind: isDir ? .directory : .file,
                                              name: displayName(url), ownerBundleID: source.bundleID))
                    }
                    cats.append(.init(category: category, items: items, availability: availability))
                }
            }
            // Hide browsers/recents with nothing to show at all.
            if cats.isEmpty { continue }
            reports.append(BrowserReport(source: source, appURL: appURL, categories: cats, needsFullDiskAccess: false))
        }
        return reports
    }

    private static func displayName(_ url: URL) -> String {
        let comps = url.pathComponents
        return comps.suffix(2).joined(separator: "/")
    }
}
