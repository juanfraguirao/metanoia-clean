import SwiftUI

@MainActor
final class MaintenanceModel: ObservableObject {
    enum State: Equatable {
        case idle, running
        case success(String)
        case failed(String)
    }

    @Published var selection: Set<MaintenanceTask> = []
    @Published private(set) var states: [MaintenanceTask: State] = [:]
    @Published private(set) var lastRun: [MaintenanceTask: Date] = [:]
    @Published private(set) var snapshots: [String]?
    @Published private(set) var isRunningBatch = false

    private let defaults = UserDefaults.standard

    init() {
        for t in MaintenanceTask.allCases {
            if let d = defaults.object(forKey: t.lastRunKey) as? Date { lastRun[t] = d }
        }
    }

    func state(_ t: MaintenanceTask) -> State { states[t] ?? .idle }

    func toggle(_ t: MaintenanceTask) {
        if selection.contains(t) { selection.remove(t) } else { selection.insert(t) }
    }

    var selectedTasks: [MaintenanceTask] { MaintenanceTask.allCases.filter(selection.contains) }
    var selectionNeedsAdmin: Bool { selectedTasks.contains(where: \.needsAdmin) }

    func loadSnapshots() async {
        let out = try? await ProcessRunner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
        snapshots = out.map(ProcessRunner.parseSnapshots) ?? []
    }

    func runSelected() async {
        let tasks = selectedTasks
        guard !tasks.isEmpty, !isRunningBatch else { return }
        isRunningBatch = true
        for t in tasks { await run(t) }
        selection = []
        isRunningBatch = false
    }

    func run(_ t: MaintenanceTask) async {
        guard state(t) != .running else { return }
        states[t] = .running
        do {
            let out: String
            if let admin = t.adminCommand {
                out = try await AdminRunner.run(admin)
            } else if let cmd = t.userCommand {
                out = try await ProcessRunner.run(cmd.path, cmd.args)
            } else { out = "" }
            states[t] = .success(Self.summary(out))
            let now = Date()
            lastRun[t] = now
            defaults.set(now, forKey: t.lastRunKey)
            if t == .thinSnapshots { await loadSnapshots() }
        } catch {
            states[t] = .failed(error.localizedDescription)
        }
    }

    /// Short, readable tail of a command's output.
    private static func summary(_ out: String) -> String {
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.suffix(3).joined(separator: "\n")
    }
}
