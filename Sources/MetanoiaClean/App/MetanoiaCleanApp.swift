import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // Dark only, app-wide (windows, sheets, menu bar panel, Settings).
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate()
        WindowSnapshot.runIfRequested()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar when that option is on (default).
        let showInMenuBar = UserDefaults.standard.object(forKey: "showInMenuBar") as? Bool ?? true
        return !showInMenuBar
    }
}

@main
struct MetanoiaCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var router = Router()
    @StateObject private var junk: SystemJunkModel
    @StateObject private var trash: TrashModel
    @StateObject private var smart: SmartScanModel
    @StateObject private var updates = UpdateManager()
    // App-level models: their state (results, selections, running scans) survives sidebar navigation.
    @StateObject private var largeFiles = LargeFilesModel()
    @StateObject private var duplicates = DuplicatesModel()
    @StateObject private var spaceLens = SpaceLensModel()
    @StateObject private var uninstaller = UninstallerModel()
    @StateObject private var privacy = PrivacyModel()
    @AppStorage("showInMenuBar") private var showInMenuBar = true

    init() {
        let j = SystemJunkModel(), t = TrashModel()
        _junk = StateObject(wrappedValue: j)
        _trash = StateObject(wrappedValue: t)
        _smart = StateObject(wrappedValue: SmartScanModel(junk: j, trash: t))
    }

    var body: some Scene {
        // Single main window: reopened (never duplicated) from the menu bar panel and the Dock.
        Window(AppConfig.appName, id: "main") {
            RootView()
                .environmentObject(router)
                .environmentObject(junk)
                .environmentObject(trash)
                .environmentObject(smart)
                .environmentObject(updates)
                .environmentObject(largeFiles)
                .environmentObject(duplicates)
                .environmentObject(spaceLens)
                .environmentObject(uninstaller)
                .environmentObject(privacy)
                .frame(minWidth: 780, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1120, height: 740)
        .commands { AppCommands(router: router, updates: updates) }

        Settings {
            SettingsView().environmentObject(updates)
        }

        // Menu bar widget of the Monitor module (toggle in Settings).
        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuBarPanelView(onOpenSection: { router.selection = $0 })
                .environmentObject(router)
        } label: {
            MenuBarLabelView().accessibilityLabel(AppConfig.appName)
        }
        .menuBarExtraStyle(.window)
    }
}

struct SettingsView: View {
    @AppStorage("showInMenuBar") private var showInMenuBar = true
    @AppStorage("menuBarShowCPU") private var menuBarShowCPU = false
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true

    var body: some View {
        Form {
            Section {
                Toggle(L("settings.menuBar"), isOn: $showInMenuBar)
                Toggle(L("settings.menuBar.cpu"), isOn: $menuBarShowCPU).disabled(!showInMenuBar)
            } header: {
                Text(L("settings.section.menuBar"))
            } footer: {
                Text(L("settings.menuBar.hint")).foregroundStyle(Theme.muted)
            }
            Section(L("update.settings.title")) {
                Toggle(L("update.settings.auto"), isOn: $autoCheckUpdates)
                LabeledContent(L("update.settings.version", AppConfig.versionLabel)) { UpdateCheckButton() }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 460, height: 330)
    }
}


/// Developer helper: `--capture <file.png> [--size WxH]` renders the main window at Retina
/// resolution into a PNG (for README/website screenshots), then quits.
enum WindowSnapshot {
    @MainActor static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--capture"), i + 1 < args.count else { return }
        let out = URL(fileURLWithPath: args[i + 1])
        var size = NSSize(width: 1280, height: 820)
        if let j = args.firstIndex(of: "--size"), j + 1 < args.count {
            let p = args[j + 1].split(separator: "x").compactMap { Double($0) }
            if p.count == 2 { size = NSSize(width: p[0], height: p[1]) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let win = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }) else { exit(1) }
            win.setContentSize(size)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let view = win.contentView?.superview ?? win.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out)
                exit(0)
            }
        }
    }
}
