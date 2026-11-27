import SwiftUI

struct SmartScanView: View {
    @EnvironmentObject private var model: SmartScanModel
    @EnvironmentObject private var junk: SystemJunkModel
    @EnvironmentObject private var trash: TrashModel
    @EnvironmentObject private var router: Router
    @State private var confirming = false

    var body: some View {
        ZStack {
            if model.phase != .done { PurpleGlow().offset(y: -30) }
            switch model.phase {
            case .idle: hero
            case .scanning: scanning
            case .results: results
            case .cleaning:
                VStack(spacing: 18) { ProgressView().controlSize(.large); Text(L("common.cleaning")).mcLabel() }
            case .done:
                CleanResultView(result: model.result ?? CleanResult()) { model.reset() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusedSceneValue(\.scanAction, (model.phase == .idle || model.phase == .results) ? { model.startScan() } : nil)
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .focusedSceneValue(\.trashSelectionAction,
                           (model.phase == .results && !junk.selectedItems.isEmpty) ? { confirming = true } : nil)
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("junk.confirm.title"),
                         message: L("smart.confirm.message", junk.selectedItems.count),
                         bytes: junk.selectedSize, confirmTitle: L("common.clean")) {
                confirming = false
                model.cleanSafeItems()
            } onCancel: { confirming = false }
        }
    }

    private var hero: some View {
        VStack(spacing: 26) {
            Image(nsImage: ResourceImage.icon ?? NSImage())
                .resizable().scaledToFit().frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
            VStack(spacing: 8) {
                Text(L("smart.label")).mcLabel()
                HStack(spacing: 10) {
                    Text(L("smart.title")).mcHeadline(size: 46)
                    Text(L("smart.title.highlight")).font(.mcHeadline(46)).tracking(-0.9).gradientFill()
                }
                Text(L("smart.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: 470)
            }
            PrimaryButton(title: L("common.scan"), icon: "sparkle.magnifyingglass", style: .gradient, size: .large) { model.startScan() }
            FullDiskAccessCard().frame(maxWidth: 560)
        }
        .padding(.horizontal, 32)
        .mcEnter()
    }

    private var scanning: some View {
        let fraction = (junk.progress * 7 + trash.progress) / 8   // 7 junk categories + the Trash
        return VStack(spacing: 24) {
            ZStack {
                ProgressRing(progress: fraction, size: 170)
                Text("\(Int(fraction * 100))%").font(.mcHeadline(34)).monospacedDigit()
            }
            Text(junk.currentStep).mcLabel()
            SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private var results: some View {
        ScrollView {
            VStack(spacing: 18) {
                SectionHeader(label: L("smart.label"), title: L("smart.results.title"),
                              highlight: SizeFormat.string(junk.totalSize + trash.snapshot.size))
                HStack(alignment: .top, spacing: 14) {
                    SummaryCard(icon: "externaldrive.badge.minus", label: L("sidebar.systemJunk"),
                                value: SizeFormat.string(junk.totalSize),
                                detail: L("smart.junk.detail", SizeFormat.string(junk.selectedSize)),
                                actionTitle: L("common.review")) { router.selection = .systemJunk }
                        .mcEnter(index: 0, animate: !model.entranceDone)
                    SummaryCard(icon: "trash", label: L("sidebar.trash"),
                                value: trash.snapshot.needsAccess ? "—" : SizeFormat.string(trash.snapshot.size),
                                detail: trash.snapshot.needsAccess ? L("smart.trash.needsAccess") : L("trash.items", trash.snapshot.itemCount),
                                actionTitle: (!trash.snapshot.needsAccess && trash.snapshot.itemCount > 0)
                                    ? L("trash.empty") : L("common.review")) { router.selection = .trash }
                        .mcEnter(index: 1, animate: !model.entranceDone)
                    SummaryCard(icon: "doc.zipper", label: L("sidebar.largeFiles"),
                                value: L("smart.large.value"), detail: L("smart.large.detail"),
                                actionTitle: L("common.open")) { router.selection = .largeFiles }
                        .mcEnter(index: 2, animate: !model.entranceDone)
                }
                if !junk.hasFullDiskAccess || trash.snapshot.needsAccess { FullDiskAccessCard() }
                VStack(spacing: 10) {
                    PrimaryButton(title: L("smart.clean", SizeFormat.string(junk.selectedSize)), icon: "sparkles",
                                  style: .gradient, size: .large, isDisabled: junk.selectedItems.isEmpty) { confirming = true }
                    Text(L("smart.safeNote")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
                }
                .padding(.top, 14)
            }
            .frame(maxWidth: 1100)
            .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .task { try? await Task.sleep(for: .milliseconds(700)); model.entranceDone = true }
    }
}

private struct SummaryCard: View {
    let icon: String, label: String, value: String, detail: String, actionTitle: String
    let action: () -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Theme.purple)
                Text(label).mcLabel(size: 10)
                Text(value).font(.mcHeadline(30)).foregroundStyle(Theme.gold).lineLimit(1).minimumScaleFactor(0.6)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                SecondaryButton(title: actionTitle, action: action)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
