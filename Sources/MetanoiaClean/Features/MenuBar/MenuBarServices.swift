import Foundation
import AppKit

// MARK: Speed test

enum MenuBarSpeedTestError: Error { case unavailable, failed, timedOut }

enum MenuBarSpeedTest {
    static let toolPath = "/usr/bin/networkQuality"

    /// Runs `networkQuality -c -s`. Cancelling the task terminates the process.
    static func run(toolPath: String = toolPath, timeout: TimeInterval = 70) async throws -> MenuBarSpeedResult {
        guard FileManager.default.isExecutableFile(atPath: toolPath) else { throw MenuBarSpeedTestError.unavailable }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: toolPath)
        process.arguments = ["-c", "-s"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<MenuBarSpeedResult, Error>) in
                DispatchQueue.global(qos: .utility).async {
                    do { try process.run() } catch { cont.resume(throwing: MenuBarSpeedTestError.unavailable); return }
                    let flag = NSLock(); var didTimeOut = false
                    let killer = DispatchWorkItem { if process.isRunning { flag.lock(); didTimeOut = true; flag.unlock(); process.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    killer.cancel()
                    flag.lock(); let timedOut = didTimeOut; flag.unlock()
                    if Task.isCancelled { cont.resume(throwing: CancellationError()); return }
                    if let result = MenuBarSpeedParser.parse(data) { cont.resume(returning: result) }
                    else { cont.resume(throwing: timedOut ? MenuBarSpeedTestError.timedOut : MenuBarSpeedTestError.failed) }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

// MARK: Memory optimize

enum MenuBarOptimizeOutcome: Equatable {
    case freed(Int64)
    case done
    case cancelled
    case failed(String)

    /// The system password prompt answered "Cancel" (AppleScript error -128).
    static func isUserCancel(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("-128") || m.contains("user canceled") || m.contains("user cancelled") || m.contains("cancel")
    }

    static func make(before: Int64, after: Int64) -> MenuBarOptimizeOutcome {
        after - before > 1_048_576 ? .freed(after - before) : .done
    }
}

enum MenuBarOptimizer {
    /// Runs the whitelisted purge command and compares free memory before/after.
    static func run() async -> MenuBarOptimizeOutcome {
        let before = MenuBarSampler.readMemory()
        do {
            _ = try await AdminRunner.run(.purgeMemory)
        } catch {
            let msg = error.localizedDescription
            return MenuBarOptimizeOutcome.isUserCancel(msg) ? .cancelled : .failed(msg)
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        let after = MenuBarSampler.readMemory()
        return .make(before: before.total - before.used, after: after.total - after.used)
    }
}

// MARK: External drives

@MainActor
final class MenuBarVolumesModel: ObservableObject {
    @Published private(set) var volumes: [MenuBarVolume] = []
    @Published private(set) var ejecting: Set<String> = []
    @Published var ejectError: String?

    private let provider: MenuBarVolumeProviding
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?

    init(provider: MenuBarVolumeProviding = MenuBarSystemVolumeProvider()) {
        self.provider = provider
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
    }

    func refresh() {
        refreshTask?.cancel()
        let provider = self.provider
        refreshTask = Task {
            let list = await Task.detached(priority: .utility) {
                MenuBarVolumeFilter.externalVolumes(from: provider.mountedVolumes())
            }.value
            guard !Task.isCancelled else { return }
            volumes = list
        }
    }

    func eject(_ volume: MenuBarVolume) {
        guard !ejecting.contains(volume.id) else { return }
        ejecting.insert(volume.id)
        ejectError = nil
        let url = volume.url
        Task {
            let error: Error? = await Task.detached(priority: .userInitiated) {
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: url); return nil } catch { return error }
            }.value
            ejecting.remove(volume.id)
            if let error { ejectError = Self.message(for: error, name: volume.name) }
            refresh()
        }
    }

    static func message(for error: Error, name: String) -> String {
        let ns = error as NSError
        let text = ns.localizedDescription.lowercased()
        let isBusy = (ns.domain == NSPOSIXErrorDomain && ns.code == Int(EBUSY)) || text.contains("busy") || text.contains("in use")
        return isBusy ? L("mb.eject.busy", name) : L("mb.eject.failed", name)
    }
}
