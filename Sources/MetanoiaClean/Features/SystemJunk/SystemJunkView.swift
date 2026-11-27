import SwiftUI

struct SystemJunkView: View {
    @EnvironmentObject private var model: SystemJunkModel
    @State private var confirming = false

    var body: some View {
        ZStack {
            if model.phase == .scanning || model.phase == .idle { PurpleGlow().offset(y: -40) }
            switch model.phase {
            case .idle: idle
            case .scanning: scanning
            case .results: results
            case .cleaning: cleaning
            case .done: done
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusedSceneValue(\.scanAction, (model.phase == .idle || model.phase == .results) ? { model.startScan() } : nil)
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .focusedSceneValue(\.trashSelectionAction,
                           (model.phase == .results && !model.selectedItems.isEmpty) ? { confirming = true } : nil)
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("junk.confirm.title"),
                         message: L("junk.confirm.message", model.selectedItems.count),
                         bytes: model.selectedSize, confirmTitle: L("common.clean")) {
                confirming = false
                Task { await model.cleanSelected() }
            } onCancel: { confirming = false }
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionHeader(label: L("junk.label"), title: L("junk.title"), highlight: L("junk.title.highlight"))
            Text(L("junk.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted).frame(maxWidth: 460, alignment: .leading)
                .multilineTextAlignment(.leading)
            PrimaryButton(title: L("common.scan"), icon: "magnifyingglass", style: .gradient, size: .large) { model.startScan() }
            FullDiskAccessCard().frame(maxWidth: 560)
        }
        .frame(maxWidth: 1100, alignment: .topLeading)
        .padding(.horizontal, 32).padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mcEnter()
    }

    private var scanning: some View {
        VStack(spacing: 22) {
            ProgressRing(progress: model.progress, active: true)
            BlurFadeText(text: model.currentStep)
            SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    SectionHeader(label: L("junk.label"), title: L("junk.results.title"), highlightBytes: model.totalSize,
                                  countUp: !model.entranceDone)
                        .padding(.bottom, 8)
                        .mcReveal(index: 0, animate: !model.entranceDone)
                    if !model.hasFullDiskAccess { FullDiskAccessCard() }
                    ForEach(Array(model.categories.enumerated()), id: \.element.id) { i, cat in
                        CategoryRow(category: cat, isExpanded: model.expanded.contains(cat.id), index: i + 1,
                                    animateEntrance: !model.entranceDone,
                                    onToggleCategory: { model.toggleCategory(cat.id) },
                                    onToggleItem: { model.toggleItem(category: cat.id, item: $0) },
                                    onToggleExpanded: { model.toggleExpanded(cat.id) })
                    }
                    if model.categories.isEmpty {
                        EmptyState(icon: "checkmark.seal", title: L("junk.empty.title"), message: L("junk.empty.message"))
                    }
                }
                .frame(maxWidth: 1100)
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            .task { try? await Task.sleep(for: .milliseconds(900)); model.entranceDone = true }
            actionBar.mcReveal(index: 8, animate: !model.entranceDone)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("common.selected")).mcLabel(size: 10)
                SizeText(bytes: model.selectedSize, font: .mcHeadline(24), gold: true, animated: true)
            }
            Spacer()
            SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
            PrimaryButton(title: L("common.clean"), icon: "sparkles", style: .gradient,
                          isDisabled: model.selectedItems.isEmpty) { confirming = true }
        }
        .frame(maxWidth: 1100)
        .padding(.horizontal, 32).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var cleaning: some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large)
            Text(L("common.cleaning")).mcLabel()
        }
    }

    private var done: some View {
        CleanResultView(result: model.result ?? CleanResult()) { model.reset() }
    }
}

/// Result screen: freed space in gold, plus the list of anything that failed or was skipped.
struct CleanResultView: View {
    let result: CleanResult
    var showTrashNote = true
    let onDone: () -> Void
    @State private var showProblems = false

    private var problemCount: Int { result.failures.count + result.skippedBySafety.count }

    var body: some View {
        ZStack {
            PurpleGlow()
            VStack(spacing: 14) {
                // Celebration (once): check draws itself + gold ring burst, then the number counts up.
                DrawCheck(size: 64).padding(.bottom, 4)
                Text(L("result.freed")).mcLabel().mcReveal(index: 2)
                CountingSizeText(bytes: result.freedBytes, font: .mcHeadline(78), gold: true, delay: 0.45)
                Text(L("result.items", result.trashedCount)).font(.system(size: 14)).foregroundStyle(Theme.text)
                    .mcReveal(index: 4)
                if showTrashNote { Text(L("result.trashNote")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: 420).mcReveal(index: 5) }
                if problemCount > 0 { problems }
                SecondaryButton(title: L("common.done"), action: onDone).padding(.top, 10).mcReveal(index: 6)
                if result.freedBytes > 0 {
                    DonateButton(style: .card).frame(maxWidth: 380).padding(.top, 12).mcReveal(index: 7)
                }
            }
        }
    }

    private var problems: some View {
        DisclosureGroup(isExpanded: $showProblems) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(result.failures.prefix(100)) { f in
                        problemRow(url: f.url, reason: f.reason)
                    }
                    ForEach(result.skippedBySafety.prefix(100), id: \.self) { url in
                        problemRow(url: url, reason: L("result.skipped.reason"))
                    }
                }
            }
            .frame(maxHeight: 190)
            .padding(.top, 6)
        } label: {
            Text(L("result.problems", problemCount)).font(.mcLabel(10.5)).foregroundStyle(Theme.gold)
        }
        .tint(Theme.gold)
        .frame(maxWidth: 520)
        .animation(.mcOut(0.2), value: showProblems)
    }

    private func problemRow(url: URL, reason: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                Text(reason).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer()
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                Image(systemName: "magnifyingglass.circle").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(PressableButtonStyle(focusRadius: 8))
            .focusEffectDisabled()
            .accessibilityLabel(L("common.revealInFinder"))
            .help(L("common.revealInFinder"))
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text(L("common.revealInFinder"))) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
