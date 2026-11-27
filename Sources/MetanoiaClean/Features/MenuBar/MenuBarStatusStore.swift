import Foundation

/// Last scan results shown in the panel header. Persisted in UserDefaults.
/// Hooks: after a scan call `MenuBarStatusStore.shared.record(junkBytes:trashBytes:)`.
@MainActor
final class MenuBarStatusStore: ObservableObject {
    static let shared = MenuBarStatusStore()

    @Published private(set) var lastJunkBytes: Int64?
    @Published private(set) var lastTrashBytes: Int64?
    @Published private(set) var lastScanDate: Date?

    private let defaults: UserDefaults
    private enum Key {
        static let junk = "menuBarLastJunkBytes"
        static let trash = "menuBarLastTrashBytes"
        static let date = "menuBarLastScanDate"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastJunkBytes = defaults.object(forKey: Key.junk) as? Int64
        lastTrashBytes = defaults.object(forKey: Key.trash) as? Int64
        lastScanDate = defaults.object(forKey: Key.date) as? Date
    }

    /// Pass nil for a value that was not measured in this scan (it keeps the previous one).
    func record(junkBytes: Int64? = nil, trashBytes: Int64? = nil, date: Date = Date()) {
        if let junkBytes { lastJunkBytes = junkBytes; defaults.set(junkBytes, forKey: Key.junk) }
        if let trashBytes { lastTrashBytes = trashBytes; defaults.set(trashBytes, forKey: Key.trash) }
        lastScanDate = date
        defaults.set(date, forKey: Key.date)
    }

    /// Call after a clean/empty so the header doesn't keep announcing space that is gone.
    func clear() {
        lastJunkBytes = nil; lastTrashBytes = nil; lastScanDate = nil
        [Key.junk, Key.trash, Key.date].forEach { defaults.removeObject(forKey: $0) }
    }

    var summary: MenuBarStatusSummary { .make(junkBytes: lastJunkBytes, trashBytes: lastTrashBytes) }
}
