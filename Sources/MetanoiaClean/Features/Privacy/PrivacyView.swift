import SwiftUI
import AppKit

struct PrivacyView: View {
    @EnvironmentObject private var model: PrivacyModel
    @State private var confirming = false

    init() {}

    var body: some View {
        ZStack {
            if model.phase == .scanning || model.phase == .idle { PurpleGlow().offset(y: -40) }
            switch model.phase {
            case .idle: idle
            case .scanning: scanning
            case .results: results
            case .cleaning:
                VStack(spacing: 18) { ProgressView().controlSize(.large); Text(L("common.cleaning")).mcLabel() }
            case .done:
                CleanResultView(result: model.result ?? CleanResult()) { model.reset() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.watchRunningApps() }
        .focusedSceneValue(\.scanAction, (model.phase == .idle || model.phase == .results) ? { model.startScan() } : nil)
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("privacy.confirm.title"),
                         message: L("privacy.confirm.message", model.selectedItems.count),
                         bytes: model.selectedSize, confirmTitle: L("common.clean"), destructive: true) {
                confirming = false
                Task { await model.cleanSelected() }
            } onCancel: { confirming = false }
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionHeader(label: L("privacy.label"), title: L("privacy.title"), highlight: L("privacy.title.highlight"))
            Text(L("privacy.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted).frame(maxWidth: 480, alignment: .leading)
                .multilineTextAlignment(.leading)
            PrimaryButton(title: L("common.scan"), icon: "magnifyingglass", style: .gradient, size: .large) { model.startScan() }
        }
        .padding(.horizontal, 32).padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mcEnter()
    }

    private var scanning: some View {
        VStack(spacing: 22) {
            ProgressView().controlSize(.large)
            Text(L("privacy.scanning")).mcLabel()
            SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    SectionHeader(label: L("privacy.label"), title: L("privacy.results.title"),
                                  highlightBytes: model.reports.reduce(0) { $0 + $1.totalSize }, countUp: !model.entranceDone)
                        .padding(.bottom, 4)
                        .mcReveal(index: 0, animate: !model.entranceDone)
                    Text(L("privacy.passwordsNote")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6)
                        .mcReveal(index: 1, animate: !model.entranceDone)
                    ForEach(Array(model.reports.enumerated()), id: \.element.id) { i, report in
                        BrowserCard(report: report, model: model)
                            .mcEnter(index: i + 2, animate: !model.entranceDone)
                    }
                    if model.reports.isEmpty {
                        EmptyState(icon: "checkmark.seal", title: L("privacy.empty.title"), message: L("privacy.empty.message"))
                    }
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 20)
            }
            .task { try? await Task.sleep(for: .milliseconds(900)); model.markEntranceDone() }
            actionBar.mcReveal(index: 8, animate: !model.entranceDone)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("common.selected")).mcLabel(size: 9.5)
                SizeText(bytes: model.selectedSize, font: .mcHeadline(24), gold: true, animated: true)
            }
            Spacer()
            SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
            PrimaryButton(title: L("common.clean"), icon: "sparkles", style: .gradient,
                          isDisabled: model.selectedItems.isEmpty) { confirming = true }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

private struct BrowserCard: View {
    let report: BrowserReport
    @ObservedObject var model: PrivacyModel

    private var running: Bool { model.isRunning(report.source) }

    var body: some View {
        GlassCard(padding: 0, hoverLift: true) {
            VStack(spacing: 0) {
                header.padding(14)
                if report.needsFullDiskAccess {
                    Divider().overlay(Theme.line)
                    FullDiskAccessCard().padding(14)
                } else {
                    ForEach(report.categories) { cat in
                        Divider().overlay(Theme.line)
                        CategoryLine(source: report.source, report: cat, model: model, disabled: running)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            icon.frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.source.displayName).font(.system(size: 14, weight: .semibold))
                if running {
                    Text(L("privacy.quitFirst", report.source.displayName)).font(.mcLabel(9.5)).foregroundStyle(Theme.gold)
                }
            }
            Spacer()
            if running, report.source.bundleID != nil {
                SecondaryButton(title: L("privacy.quit"), icon: "xmark.circle") { model.quit(report.source) }
            }
            if !report.needsFullDiskAccess {
                SizeText(bytes: report.totalSize, font: .system(size: 14, weight: .semibold, design: .monospaced))
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let url = report.appURL {
            CachedIcon(path: url.path, size: 30)
        } else {
            Image(systemName: report.source == .recents ? "clock" : "globe")
                .font(.system(size: 19)).foregroundStyle(Theme.purple)
        }
    }
}

private struct CategoryLine: View {
    let source: PrivacySource
    let report: PrivacyCategoryReport
    @ObservedObject var model: PrivacyModel
    let disabled: Bool

    private var note: String? {
        switch report.availability {
        case .supported(let key): return key.map { L($0) }
        case .unsupported(let key): return L(key)
        case .notApplicable: return nil
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if report.isSupported {
                CheckBox(state: model.isSelected(source, report.category) ? .all : .none) { model.toggle(source, report.category) }
                    .disabled(disabled)
            } else {
                Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Theme.muted).frame(width: 18, height: 18)
            }
            Image(systemName: report.category.icon).font(.system(size: 14)).foregroundStyle(Theme.purple).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(L(report.category.titleKey)).font(.system(size: 13, weight: .medium))
                Text(L(report.category.subtitleKey)).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            if report.isSupported { SizeText(bytes: report.size, font: .system(size: 12.5, design: .monospaced)) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .opacity(disabled ? 0.45 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if report.isSupported { model.toggle(source, report.category) } }
    }
}
