import Foundation

/// String tables searched in order. Each feature group owns its own table so
/// modules can be developed in parallel without editing the same file:
/// Localizable (shell/core), Space, Apps, System, Updater.
private let stringTables = ["Localizable", "Space", "Apps", "System", "Updater", "MenuBar"]

/// Localized string lookup (English + Spanish) backed by the SwiftPM resource bundle.
/// Usage: `L("sidebar.smartScan")` or `L("junk.items", count)` for format strings.
func L(_ key: String, _ args: CVarArg...) -> String {
    var format = key
    for table in stringTables {
        let value = Bundle.module.localizedString(forKey: key, value: "\u{0}", table: table)
        if value != "\u{0}" { format = value; break }
    }
    return args.isEmpty ? format : String(format: format, locale: Locale.current, arguments: args)
}
