import SwiftUI

@MainActor
final class TrashModel: ObservableObject {
    enum Phase { case idle, scanning, ready, emptying, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var snapshot = TrashSnapshot()
    @Published private(set) var result: CleanResult?
    @Published private(set) var progress: Double = 0

    private var task: Task<Void, Never>?
    /// Bumped whenever a scan/empty starts or is cancelled; stale work never writes state.
    private var generation = 0
    nonisolated(unsafe) private var activeObserver: NSObjectProtocol?

    init() {
        // When the user comes back from System Settings after granting Full Disk Access,
        // re-measure the Trash automatically so it's ready to empty.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.snapshot.needsAccess, Permissions.hasFullDiskAccess() else { return }
                await self.refresh()
            }
        }
    }

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    /// Quietly re-measures the Trash without showing the scanning state
    /// (used after Smart Scan / cleaning and when the Trash section appears).
    func refresh() async {
        guard phase != .emptying, phase != .scanning else { return }
        let gen = generation
        let snap = await TrashService().scan()
        guard gen == generation, !Task.isCancelled, phase != .emptying, phase != .scanning else { return }
        snapshot = snap
        if phase == .idle || phase == .ready { phase = .ready }
    }

    @discardableResult
    private func beginScan() -> Task<Void, Never> {
        let old = task
        old?.cancel()
        generation &+= 1
        let gen = generation
        phase = .scanning
        progress = 0
        let t = Task { [weak self] in
            await old?.value
            await self?.run(gen)
        }
        task = t
        return t
    }

    func startScan() { beginScan() }

    func cancelScan() {
        guard phase == .scanning else { return }
        task?.cancel()
        task = nil
        generation &+= 1
        phase = .idle
    }

    /// Awaitable scan (used by Smart Scan). Cancelling the caller cancels the scan.
    func scan() async {
        let t = beginScan()
        await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
    }

    private func run(_ gen: Int) async {
        guard gen == generation else { return }
        let snap = await TrashService().scan()
        guard gen == generation else { return }
        if Task.isCancelled { phase = .idle; return }
        snapshot = snap
        progress = 1
        phase = .ready
    }

    func emptyTrash() {
        guard phase != .emptying else { return }
        task?.cancel()
        generation &+= 1
        let gen = generation
        phase = .emptying
        task = Task {
            let res = await TrashService().emptyTrash()
            guard gen == generation else { return }
            result = res
            snapshot = TrashSnapshot()
            MenuBarStatusStore.shared.record(junkBytes: nil, trashBytes: 0)
            phase = .done
        }
    }

    func reset() { result = nil; phase = .ready }
}
