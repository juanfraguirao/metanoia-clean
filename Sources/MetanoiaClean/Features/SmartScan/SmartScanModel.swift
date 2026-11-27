import SwiftUI

/// Orchestrates the System Junk and Trash scans in parallel. State of each lives in its own model.
@MainActor
final class SmartScanModel: ObservableObject {
    enum Phase { case idle, scanning, results, cleaning, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result: CleanResult?
    @Published var entranceDone = false

    let junk: SystemJunkModel
    let trash: TrashModel
    private var task: Task<Void, Never>?

    init(junk: SystemJunkModel, trash: TrashModel) {
        self.junk = junk
        self.trash = trash
    }

    /// Bumped on every start/cancel so an old task never overwrites newer state.
    private var generation = 0

    func startScan() {
        task?.cancel()
        generation &+= 1
        let gen = generation
        phase = .scanning
        entranceDone = false
        task = Task { await scan(gen) }
    }

    func cancelScan() {
        task?.cancel()
        task = nil
        generation &+= 1
        junk.cancelScan()
        trash.cancelScan()
        phase = .idle
    }

    private func scan(_ gen: Int) async {
        async let j: Void = junk.scan()
        async let t: Void = trash.scan()
        _ = await (j, t)
        guard gen == generation else { return }
        if Task.isCancelled { phase = .idle; return }
        MenuBarStatusStore.shared.record(junkBytes: junk.totalSize,
                                         trashBytes: trash.snapshot.needsAccess ? nil : trash.snapshot.size)
        phase = .results
    }

    func cleanSafeItems() {
        task?.cancel()
        generation &+= 1
        let gen = generation
        phase = .cleaning
        task = Task {
            await junk.cleanSelected()
            guard gen == generation else { return }
            // Cleaned items went to the Trash: update the Trash section so it's ready to empty.
            await trash.refresh()
            guard gen == generation else { return }
            result = junk.result
            MenuBarStatusStore.shared.record(junkBytes: 0, trashBytes: trash.snapshot.size)
            junk.reset()
            phase = .done
        }
    }

    func reset() {
        result = nil
        phase = .idle
    }
}
