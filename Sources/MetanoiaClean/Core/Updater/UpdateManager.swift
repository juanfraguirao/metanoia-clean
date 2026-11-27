import SwiftUI
import AppKit

@MainActor
final class UpdateManager: ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloading(received: Int64, total: Int64)
        case installing
        case failed(String)        // localized message
        case manual                // fallback: DMG opened for drag-to-Applications
    }

    @Published var release: UpdateRelease?
    @Published var isRequired = false
    @Published var showSheet = false
    @Published var phase: Phase = .idle
    @Published var isChecking = false

    private var task: Task<Void, Never>?
    private var started = false
    private static let lastCheckKey = "updateLastCheck"

    private var autoEnabled: Bool { UserDefaults.standard.object(forKey: "autoCheckUpdates") as? Bool ?? true }

    /// Called once from RootView: first check ~5 s after launch, then at most every 24 h.
    func startAutoCheck() {
        guard !started else { return }
        started = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, self.autoEnabled else { return }
            if let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date,
               Date().timeIntervalSince(last) < 24 * 3600 { return }
            await self.check(manual: false)
        }
    }

    func checkNow() { Task { await check(manual: true) } }

    private func check(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        do {
            switch try await UpdateChecker.check() {
            case .upToDate:
                if manual { alert(L("update.upToDate.title"), L("update.upToDate.message", AppConfig.version)) }
            case let .available(rel, required):
                release = rel
                isRequired = required
                phase = .idle
                showSheet = !required   // required uses the blocking overlay in RootView
            }
        } catch {
            if manual { alert(L("update.error.title"), L("update.error.message")) }
        }
    }

    private func alert(_ title: String, _ message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: L("common.done"))
        a.runModal()
    }

    func dismiss() { showSheet = false }
    func viewOnGitHub() {
        if let u = release?.pageURL ?? URL(string: AppConfig.repoURL + "/releases/latest") { NSWorkspace.shared.open(u) }
    }
    func quit() { NSApp.terminate(nil) }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func updateNow() {
        guard let rel = release else { return }
        guard let dmgURL = rel.dmgURL, UpdateInstaller.canSelfInstall() else { viewOnGitHub(); return }
        task?.cancel()
        task = Task { await install(rel, dmgURL: dmgURL) }
    }

    private func install(_ rel: UpdateRelease, dmgURL: URL) async {
        phase = .downloading(received: 0, total: rel.dmgSize ?? 0)
        var dmg: URL?
        var mount: URL?
        func cleanup() async {
            if let m = mount { await UpdateInstaller.detach(m) }
            if let d = dmg { try? FileManager.default.removeItem(at: d) }
        }
        do {
            dmg = try await UpdateInstaller.download(from: dmgURL, expectedSize: rel.dmgSize ?? 0) { [weak self] r, t in
                Task { @MainActor in
                    guard let self, case .downloading = self.phase else { return }
                    self.phase = .downloading(received: r, total: t)
                }
            }
            try Task.checkCancellation()
            phase = .installing
            mount = try await UpdateInstaller.mount(dmg: dmg!)
            guard let app = UpdateInstaller.findApp(in: mount!),
                  UpdateInstaller.verify(app: app, expectedVersion: rel.version) else {
                await cleanup()
                phase = .failed(L("update.verifyFailed"))
                return
            }
            if UpdateInstaller.isFolderWritable() {
                try await UpdateInstaller.stageAndLaunchReplace(verifiedApp: app, expectedVersion: rel.version)
                await cleanup()
                NSApp.terminate(nil)
            } else {
                // No admin escalation: hand the DMG to the user to drag into Applications.
                await UpdateInstaller.detach(mount!); mount = nil
                let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? FileManager.default.homeDirectoryForCurrentUser
                let target = downloads.appendingPathComponent("MetanoiaClean-\(rel.version).dmg")
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: dmg!, to: target)
                dmg = nil
                NSWorkspace.shared.open(target)
                phase = .manual
            }
        } catch is CancellationError {
            await cleanup(); phase = .idle
        } catch {
            await cleanup()
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { phase = .idle; return }
            if case InstallError.verification = error { phase = .failed(L("update.verifyFailed")) }
            else { phase = .failed(L("update.installFailed")) }
        }
    }
}
