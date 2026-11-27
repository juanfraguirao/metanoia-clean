import SwiftUI
import ServiceManagement

@MainActor
final class LoginItemsModel: ObservableObject {
    @Published private(set) var items: [LaunchItem] = []
    @Published private(set) var isLoading = false
    @Published var onlyAttention = false
    @Published var pendingDisable: LaunchItem?
    @Published var banner: Banner?
    @Published var entranceDone = false
    @Published private(set) var ownStatus: SMAppService.Status = .notRegistered

    struct Banner: Equatable { let text: String; let isError: Bool }

    let home: URL
    private var task: Task<Void, Never>?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    var visible: [LaunchItem] { onlyAttention ? items.filter(\.needsAttention) : items }
    func items(in scope: LaunchScope) -> [LaunchItem] { visible.filter { $0.scope == scope } }
    var attentionCount: Int { items.filter(\.needsAttention).count }

    func refresh() {
        task?.cancel()
        isLoading = true
        ownStatus = SMAppService.mainApp.status
        let dirs = LaunchItemScanner.directories(home: home)
        task = Task { [weak self] in
            let listed = await Task.detached(priority: .userInitiated) { LaunchItemScanner.list(directories: dirs) }.value
            let enriched = await LaunchItemScanner.enrich(listed)
            guard let self, !Task.isCancelled else { return }
            self.items = enriched
            self.isLoading = false
        }
    }

    func loadIfNeeded() { if items.isEmpty && !isLoading { refresh() } }

    /// Unloads the agent (launchctl bootout) and moves ONLY its plist to the Trash. The program is never touched.
    func disable(_ item: LaunchItem) async {
        pendingDisable = nil
        guard item.scope == .userAgent else { return }
        let agentsDir = SafetyPolicy.resolvedPath(home.appendingPathComponent("Library/LaunchAgents"))
        guard SafetyPolicy.resolvedPath(item.plistURL.deletingLastPathComponent()) == agentsDir else { return }
        let uid = getuid()
        let plistPath = item.plistURL.path
        await Task.detached { _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", plistPath]) }.value
        let size = (try? FileManager.default.attributesOfItem(atPath: plistPath)[.size] as? Int64) ?? 0
        let result = await Cleaner().clean([ScanItem(url: item.plistURL, size: size, kind: .file, name: item.label)])
        if result.trashedCount == 1 {
            items.removeAll { $0.id == item.id }
            banner = Banner(text: L("login.banner.disabled", item.label), isError: false)
        } else {
            let reason = result.failures.first?.reason ?? L("login.banner.refused")
            banner = Banner(text: L("login.banner.failed", item.label, reason), isError: true)
        }
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
            ToastCenter.settingsOpened()
        }
    }

    func reveal(_ item: LaunchItem) { NSWorkspace.shared.activateFileViewerSelecting([item.plistURL]) }

    func revealProgram(_ item: LaunchItem) {
        guard let program = item.program, program.hasPrefix("/") else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: program)])
    }

    func copyLabel(_ item: LaunchItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.label, forType: .string)
        ToastCenter.post(L("toast.copied"))
    }
}
