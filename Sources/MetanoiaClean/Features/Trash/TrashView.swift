import SwiftUI

struct TrashView: View {
    @EnvironmentObject private var model: TrashModel
    @State private var confirming = false

    var body: some View {
        ZStack {
            PurpleGlow().offset(y: -40).opacity(model.phase == .done ? 0 : 1)
            switch model.phase {
            case .idle:
                VStack(spacing: 22) {
                    Image(systemName: "trash").font(.system(size: 44, weight: .light)).gradientFill()
                    Text(L("trash.title")).mcHeadline(size: 34)
                    Text(L("trash.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).frame(maxWidth: 440)
                    PrimaryButton(title: L("trash.check"), icon: "magnifyingglass", style: .gradient, size: .large) { model.startScan() }
                }
                .mcEnter()
            case .scanning:
                VStack(spacing: 18) {
                    ProgressView().controlSize(.large)
                    Text(L("trash.scanning")).mcLabel()
                    SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
                        .keyboardShortcut(.cancelAction)
                }
            case .ready: ready
            case .emptying:
                VStack(spacing: 18) { ProgressView().controlSize(.large); Text(L("trash.emptying")).mcLabel() }
            case .done:
                CleanResultView(result: model.result ?? CleanResult(), showTrashNote: false) { model.reset() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusedSceneValue(\.scanAction, (model.phase == .idle || model.phase == .ready) ? { model.startScan() } : nil)
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .focusedSceneValue(\.emptyTrashAction,
                           (model.phase == .ready && !model.snapshot.needsAccess && model.snapshot.itemCount > 0)
                           ? { confirming = true } : nil)
        // Always show up-to-date numbers: measure on entry (fast), no extra click needed.
        .task { await model.refresh() }
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("trash.confirm.title"), message: L("trash.confirm.message"),
                         bytes: model.snapshot.size, confirmTitle: L("trash.empty"), destructive: true) {
                confirming = false
                model.emptyTrash()
            } onCancel: { confirming = false }
        }
    }

    @ViewBuilder private var ready: some View {
        if model.snapshot.needsAccess {
            VStack(spacing: 18) {
                FullDiskAccessCard().frame(maxWidth: 560)
                SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
            }
            .padding(32).mcEnter()
        } else if model.snapshot.itemCount == 0 {
            VStack(spacing: 18) {
                EmptyState(icon: "checkmark.seal", title: L("trash.empty.title"), message: L("trash.empty.message"))
                SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
            }
        } else {
            VStack(spacing: 16) {
                Text(L("trash.label")).mcLabel()
                CountingSizeText(bytes: model.snapshot.size, font: .mcHeadline(78), gold: true, memoryKey: "trash.size")
                Text(L("trash.items", model.snapshot.itemCount)).font(.system(size: 14))
                HStack(spacing: 10) {
                    SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
                    SecondaryButton(title: L("trash.openFinder"), icon: "folder") {
                        NSWorkspace.shared.open(TrashService().trashURL)
                    }
                    PrimaryButton(title: L("trash.empty"), icon: "trash", style: .solid) { confirming = true }
                }
                .padding(.top, 8)
            }
            .mcEnter()
        }
    }
}
