import SwiftUI

struct MaintenanceView: View {
    @StateObject private var model = MaintenanceModel()
    @State private var confirming = false

    init() {}

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    SectionHeader(label: L("maint.label"), title: L("maint.title"), highlight: L("maint.title.highlight"))
                        .padding(.bottom, 4)
                    Text(L("maint.intro")).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6)
                    ForEach(Array(MaintenanceTask.allCases.enumerated()), id: \.element) { i, task in
                        TaskCard(task: task, model: model).mcEnter(index: i)
                    }
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 20)
            }
            actionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.loadSnapshots() }
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("maint.confirm.title"),
                         message: L(model.selectionNeedsAdmin ? "maint.confirm.admin" : "maint.confirm.message", model.selection.count),
                         confirmTitle: L("maint.runSelected")) {
                confirming = false
                Task { await model.runSelected() }
            } onCancel: { confirming = false }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("common.selected")).mcLabel(size: 9.5)
                Text("\(model.selection.count)").font(.mcHeadline(24)).foregroundStyle(Theme.gold)
            }
            Spacer()
            PrimaryButton(title: L("maint.runSelected"), icon: "play.fill", style: .gradient,
                          isDisabled: model.selection.isEmpty || model.isRunningBatch) { confirming = true }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

private struct TaskCard: View {
    let task: MaintenanceTask
    @ObservedObject var model: MaintenanceModel

    private var state: MaintenanceModel.State { model.state(task) }
    private var busy: Bool { state == .running }

    var body: some View {
        GlassCard {
            HStack(alignment: .top, spacing: 14) {
                CheckBox(state: model.selection.contains(task) ? .all : .none) { model.toggle(task) }
                    .padding(.top, 2).disabled(busy)
                Image(systemName: task.icon).font(.system(size: 18)).foregroundStyle(Theme.purple).frame(width: 26).padding(.top, 1)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(L(task.titleKey)).font(.system(size: 14, weight: .semibold))
                        if task.needsAdmin {
                            Text(L("maint.admin")).font(.mcLabel(9)).textCase(.uppercase).foregroundStyle(Theme.gold)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.5), lineWidth: 1))
                        }
                    }
                    Text(L(task.descriptionKey)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let key = task.warningKey {
                        Text(L(key)).font(.system(size: 11.5)).foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true)
                    }
                    if task == .thinSnapshots, let snaps = model.snapshots {
                        Text(L("maint.thinSnapshots.count", snaps.count)).font(.mcLabel(10)).foregroundStyle(Theme.text.opacity(0.8))
                    }
                    statusLine
                    Text(lastRunText).mcLabel(size: 9.5)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing) {
                    if busy { ProgressView().controlSize(.small).frame(height: 30) }
                    else {
                        SecondaryButton(title: L("maint.run"), icon: "play.fill", isDisabled: model.isRunningBatch) {
                            Task { await model.run(task) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch state {
        case .idle: EmptyView()
        case .running: Text(L("maint.running")).font(.mcLabel(10)).foregroundStyle(Theme.purple)
        case .success(let out):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.circle").foregroundStyle(Theme.green)
                Text(out.isEmpty ? L("maint.success") : out).font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.text).textSelection(.enabled).lineLimit(4)
            }
        case .failed(let msg):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.gold)
                Text(L("maint.failed", msg)).font(.system(size: 11.5)).foregroundStyle(Theme.text).lineLimit(4)
            }
        }
    }

    private var lastRunText: String {
        guard let d = model.lastRun[task] else { return L("maint.neverRun") }
        return L("maint.lastRun", d.formatted(date: .abbreviated, time: .shortened))
    }
}
