import Foundation

enum ScanItemKind: String, Sendable {
    case file, directory, package
}

/// One thing that can be moved to the Trash.
struct ScanItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    var size: Int64
    var isSelected: Bool
    var kind: ScanItemKind
    /// Human-friendly name (defaults to the file name).
    var name: String
    /// Already-localized note shown under the name (e.g. "App is open").
    var note: String?
    /// Bundle id of the app that owns this item, if known.
    var ownerBundleID: String?

    init(url: URL, size: Int64, isSelected: Bool = true, kind: ScanItemKind = .directory,
         name: String? = nil, note: String? = nil, ownerBundleID: String? = nil) {
        self.url = url
        self.size = size
        self.isSelected = isSelected
        self.kind = kind
        self.name = name ?? url.lastPathComponent
        self.note = note
        self.ownerBundleID = ownerBundleID
    }
}

struct ScanCategory: Identifiable, Hashable, Sendable {
    let id: String
    /// Localization key for the title.
    let titleKey: String
    /// Localization key for the subtitle.
    let subtitleKey: String
    /// SF Symbol name.
    let icon: String
    var items: [ScanItem]
    /// Whether items of this category start selected (individual items may still override, e.g. running apps).
    let defaultSelected: Bool

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedItems: [ScanItem] { items.filter(\.isSelected) }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var isEmpty: Bool { items.isEmpty }

    enum SelectionState { case none, some, all }
    var selectionState: SelectionState {
        let n = selectedItems.count
        return n == 0 ? .none : (n == items.count ? .all : .some)
    }
}

/// Outcome of a cleaning run.
struct CleanResult: Sendable {
    var freedBytes: Int64 = 0
    var trashedCount: Int = 0
    var skippedBySafety: [URL] = []
    var failures: [Failure] = []

    struct Failure: Sendable, Identifiable {
        var id: URL { url }
        let url: URL
        let reason: String
    }
}
