import SwiftUI
import ServiceManagement

struct LoginItemsView: View {
    @StateObject private var model = LoginItemsModel()

    init() {}

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                SectionHeader(label: L("login.label"), title: L("login.title"), highlight: L("login.title.highlight"))
                    .padding(.bottom, 4)
                toolbar
                if let banner = model.banner { bannerView(banner) }
                settingsCard
                ownAppCard
                if model.isLoading && model.items.isEmpty {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("login.loading")).mcLabel(size: 9.5) }
                        .padding(.vertical, 24)
                } else {
                    section(.userAgent, titleKey: L("login.section.user"), subtitle: L("login.section.user.sub"), start: 0)
                    section(.globalAgent, titleKey: L("login.section.globalAgents"), subtitle: L("login.section.readonly"), start: 3)
                    section(.globalDaemon, titleKey: L("login.section.daemons"), subtitle: L("login.section.readonly"), start: 6)
                    if model.visible.isEmpty {
                        EmptyState(icon: "checkmark.seal", title: L("login.empty.title"), message: L("login.empty.message"))
                            .frame(height: 220)
                    }
                }
            }
            .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.loadIfNeeded() }
        .task { try? await Task.sleep(for: .milliseconds(900)); model.entranceDone = true }
        .sheet(item: $model.pendingDisable) { item in
            ConfirmSheet(title: L("login.confirm.title"), message: L("login.confirm.message", item.label),
                         confirmTitle: L("login.disable"), destructive: true) {
                Task { await model.disable(item) }
            } onCancel: { model.pendingDisable = nil }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { model.onlyAttention.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.onlyAttention ? "checkmark.circle.fill" : "circle")
                    Text(L("login.onlyAttention", model.attentionCount))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.onlyAttention ? Theme.gold : Theme.muted)
            }
            .buttonStyle(PressableButtonStyle())
            Spacer()
            SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise", isDisabled: model.isLoading) { model.refresh() }
        }
    }

    private func bannerView(_ b: LoginItemsModel.Banner) -> some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: b.isError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(b.isError ? Theme.gold : Theme.green)
                Text(b.text).font(.system(size: 12.5)).foregroundStyle(Theme.text).lineLimit(3)
                Spacer()
                Button { model.banner = nil } label: { Image(systemName: "xmark").foregroundStyle(Theme.muted) }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel(L("login.banner.dismiss"))
            }
        }
    }

    private var settingsCard: some View {
        GlassCard {
            HStack(spacing: 14) {
                Image(systemName: "gearshape.2").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.purple)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("login.settings.title")).font(.system(size: 14, weight: .semibold))
                    Text(L("login.settings.message")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                SecondaryButton(title: L("login.openSettings"), icon: "arrow.up.forward.app") { model.openSettings() }
            }
        }
        .mcEnter(index: 0, animate: !model.entranceDone)
    }

    private var ownAppCard: some View {
        GlassCard(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: "app.badge.checkmark").foregroundStyle(Theme.muted).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppConfig.appName).font(.system(size: 13, weight: .semibold))
                    Text(L("login.own.note")).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(ownStatusText).font(.mcLabel(9.5)).textCase(.uppercase).foregroundStyle(Theme.muted)
            }
        }
        .mcEnter(index: 1, animate: !model.entranceDone)
    }

    private var ownStatusText: String {
        switch model.ownStatus {
        case .enabled: return L("login.own.enabled")
        case .requiresApproval: return L("login.own.approval")
        case .notFound: return L("login.own.notFound")
        default: return L("login.own.off")
        }
    }

    @ViewBuilder private func section(_ scope: LaunchScope, titleKey: String, subtitle: String, start: Int) -> some View {
        let list = model.items(in: scope)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(titleKey).mcLabel()
                    Text("\(list.count)").mcLabel(size: 9.5)
                    Spacer()
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                .padding(.top, 10)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                    LaunchItemRow(item: item,
                                  onDisable: { model.pendingDisable = item },
                                  onReveal: { model.reveal(item) },
                                  onRevealProgram: { model.revealProgram(item) },
                                  onCopyLabel: { model.copyLabel(item) })
                        .mcEnter(index: start + i, animate: !model.entranceDone)
                }
            }
        }
    }
}


private struct LaunchItemRow: View {
    let item: LaunchItem
    let onDisable: () -> Void
    let onReveal: () -> Void
    let onRevealProgram: () -> Void
    let onCopyLabel: () -> Void

    var body: some View {
        GlassCard(padding: 12) {
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.ownerName ?? item.label).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        stateBadge
                        if item.isMissingProgram { badge(L("login.warn.missing")) }
                        if item.isUnsigned { badge(L("login.warn.unsigned")) }
                    }
                    Text(item.label).font(.mcLabel(10)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    Text(programText).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                    if item.ownerName == nil {
                        Text(L("login.owner.unknown")).font(.mcLabel(9.5)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Button(action: onReveal) {
                        Image(systemName: "magnifyingglass.circle").font(.system(size: 15)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .help(L("common.revealInFinder"))
                    .accessibilityLabel(L("common.revealInFinder"))
                    if item.scope.isUserOwned {
                        SecondaryButton(title: L("login.disable"), icon: "power", action: onDisable)
                    }
                }
            }
        }
        .contextMenu {
            Button(L("login.menu.revealPlist"), action: onReveal)
            Button(L("login.menu.revealProgram"), action: onRevealProgram)
                .disabled(item.program?.hasPrefix("/") != true)
            Button(L("login.menu.copyLabel"), action: onCopyLabel)
        }
    }

    private var programText: String {
        if let p = item.program { return p }
        return item.usesBundleProgram ? L("login.program.bundle") : L("login.program.none")
    }

    private var icon: some View {
        Group {
            if let path = item.ownerPath {
                CachedIcon(path: path, size: 34)
            } else {
                Image(systemName: "gearshape").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 34, height: 34)
    }

    private var stateBadge: some View {
        let (text, color): (String, Color) = {
            switch item.loadState {
            case .running: return (L("login.state.running"), Theme.green)
            case .loaded: return (L("login.state.loaded"), Theme.muted)
            case .notLoaded: return (L("login.state.notLoaded"), Theme.muted)
            case .unknown: return (L("login.state.unknown"), Theme.muted)
            }
        }()
        return Text(text).font(.mcLabel(9)).textCase(.uppercase).tracking(0.8).foregroundStyle(color)
    }

    private func badge(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8))
            Text(text).font(.mcLabel(9)).textCase(.uppercase).tracking(0.8)
        }
        .foregroundStyle(Theme.gold)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.6), lineWidth: 1))
    }
}
