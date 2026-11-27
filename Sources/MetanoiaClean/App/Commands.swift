import SwiftUI

// MARK: - Focused values
//
// Views publish actions with `.focusedSceneValue(\.scanAction, enabled ? { … } : nil)`; the menu commands
// below read them, so a menu item is enabled only while the visible section can perform it.
// Publish `nil` (not a no-op) when the action does not apply.

private struct ScanActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct StopActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct TrashSelectionActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct EmptyTrashActionKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    /// Scan / Rescan (⌘R).
    var scanAction: (() -> Void)? {
        get { self[ScanActionKey.self] }
        set { self[ScanActionKey.self] = newValue }
    }
    /// Stop the running scan (⌘.).
    var stopAction: (() -> Void)? {
        get { self[StopActionKey.self] }
        set { self[StopActionKey.self] = newValue }
    }
    /// "Move Selection to Trash…" (⌘⌫). Must open the confirmation, never delete directly.
    var trashSelectionAction: (() -> Void)? {
        get { self[TrashSelectionActionKey.self] }
        set { self[TrashSelectionActionKey.self] = newValue }
    }
    /// "Empty Trash…" (⇧⌘⌫). Must open the confirmation, never delete directly.
    var emptyTrashAction: (() -> Void)? {
        get { self[EmptyTrashActionKey.self] }
        set { self[EmptyTrashActionKey.self] = newValue }
    }
}

// MARK: - Commands

struct AppCommands: Commands {
    @ObservedObject var router: Router
    @ObservedObject var updates: UpdateManager
    @FocusedValue(\.scanAction) private var scan
    @FocusedValue(\.stopAction) private var stop
    @FocusedValue(\.trashSelectionAction) private var trashSelection
    @FocusedValue(\.emptyTrashAction) private var emptyTrash

    /// ⌘1…⌘9 then ⌘0 for the first ten sections; the eleventh gets ⌥⌘1.
    private static func shortcut(at index: Int) -> KeyboardShortcut? {
        switch index {
        case 0...8: return KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
        case 9: return KeyboardShortcut("0", modifiers: .command)
        case 10: return KeyboardShortcut("1", modifiers: [.command, .option])
        default: return nil
        }
    }

    var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .appInfo) {
            Button(L("about.menu")) { router.showAbout = true }
            Button(L("update.menu")) { updates.checkNow() }
        }

        CommandMenu(L("menu.scan")) {
            Button(L("menu.scan.run")) { scan?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(scan == nil)
            Button(L("menu.scan.stop")) { stop?() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(stop == nil)
            Divider()
            Button(L("menu.trashSelection")) { trashSelection?() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(trashSelection == nil)
            Button(L("menu.emptyTrash")) { emptyTrash?() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(emptyTrash == nil)
        }

        CommandMenu(L("menu.go")) {
            ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                if let key = Self.shortcut(at: index) {
                    Button(L(item.titleKey)) { router.selection = item }.keyboardShortcut(key)
                } else {
                    Button(L(item.titleKey)) { router.selection = item }
                }
            }
        }

        CommandGroup(replacing: .help) {
            if let url = URL(string: AppConfig.repoURL) {
                Link(L("menu.help.github"), destination: url)
            }
        }
    }
}
