import SwiftUI
import AppKit

struct UninstallerView: View {
    @EnvironmentObject private var model: UninstallerModel
    @State private var confirming = false
    /// Set by the row context menu "Uninstall…": confirm as soon as the related files are found.
    @State private var pendingConfirm = false
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var highlighted: URL?
    @Namespace private var tabNS
    @Namespace private var filterNS

    init() {}

    var body: some View {
        ZStack {
            switch model.phase {
            case .browsing: browsing
            case .cleaning:
                VStack(spacing: 18) {
                    ProgressView().controlSize(.large)
                    Text(L("uninst.working")).mcLabel()
                }
            case .done:
                if model.appRemoved == false {
                    AppNotRemovedView(app: model.removedApp, issue: model.removalIssue) { model.finish() }
                } else {
                    ResultScreen(result: model.result ?? CleanResult()) { model.finish() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.loadIfNeeded() }
        .focusedSceneValue(\.scanAction, model.phase == .browsing && !model.isLoading ? { model.reload() } : nil)
        .sheet(isPresented: $confirming) { confirmSheet }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.phase == .browsing else { return false }
            return urls.contains { model.selectApp(at: $0) }
        }
        .onChange(of: model.isFindingLeftovers) { _, finding in
            guard !finding, pendingConfirm else { return }
            pendingConfirm = false
            if model.selectedApp != nil, !model.appIsRunning { confirming = true }
        }
        .onChange(of: model.selectedApp == nil) { _, none in if none { pendingConfirm = false } }
    }

    @ViewBuilder private var confirmSheet: some View {
        if model.tab == .apps, let app = model.selectedApp {
            ConfirmSheet(title: L("uninst.confirm.title", app.name),
                         message: L("uninst.confirm.message", model.selectedLeftovers.count),
                         bytes: model.uninstallSize, confirmTitle: L("uninst.uninstall"), destructive: true) {
                confirming = false
                Task { await model.uninstall() }
            } onCancel: { confirming = false }
        } else {
            ConfirmSheet(title: L("uninst.orphans.confirm.title"),
                         message: L("uninst.orphans.confirm.message", model.selectedOrphans.count),
                         bytes: model.orphansSize, confirmTitle: L("common.clean"), destructive: true) {
                confirming = false
                Task { await model.cleanOrphans() }
            } onCancel: { confirming = false }
        }
    }

    @ViewBuilder private var browsing: some View {
        if let app = model.selectedApp, model.tab == .apps {
            AppDetailView(model: model, app: app, onUninstall: { confirming = true })
        } else {
            VStack(spacing: 0) {
                VStack(spacing: 14) {
                    SectionHeader(label: L("uninst.label"), title: L("uninst.title"), highlight: L("uninst.title.highlight"))
                    HStack(spacing: 8) {
                        TabChip(title: L("uninst.tab.apps"), isOn: model.tab == .apps, ns: tabNS) { model.tab = .apps }
                        TabChip(title: L("uninst.tab.leftovers"), isOn: model.tab == .leftovers, ns: tabNS) {
                            model.tab = .leftovers
                            model.scanOrphansIfNeeded()
                        }
                        Spacer()
                    }
                    if model.tab == .apps { controls }
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 12)
                if model.tab == .apps { appsList } else { OrphansView(model: model) { confirming = true } }
            }
        }
    }

    // MARK: Apps tab

    private var searchField: some View {
        TextField(L("uninst.search"), text: $model.search)
            .textFieldStyle(.roundedBorder)
            .focused($searchFocused)
            .frame(minWidth: 200)
            .accessibilityLabel(L("uninst.search"))
            .onKeyPress(.escape) {
                if !model.search.isEmpty { model.search = ""; return .handled }
                searchFocused = false
                return .ignored
            }
            .onKeyPress(.downArrow) {
                highlighted = highlighted ?? model.visibleApps.first?.id
                listFocused = true
                return .handled
            }
            .background {
                // Command-F focuses the search field while this screen is visible.
                Button("") { searchFocused = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
    }

    private func sortMenu(iconOnly: Bool) -> some View {
        Menu {
            Picker(L("uninst.sort"), selection: $model.sort) {
                Text(L("uninst.sort.name")).tag(UninstallerModel.Sort.name)
                Text(L("uninst.sort.size")).tag(UninstallerModel.Sort.size)
                Text(L("uninst.sort.lastUsed")).tag(UninstallerModel.Sort.lastUsed)
            }
        } label: {
            if iconOnly {
                Label(L("uninst.sort"), systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
            } else {
                Label(L("uninst.sort"), systemImage: "arrow.up.arrow.down")
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel(L("uninst.sort"))
    }

    @ViewBuilder private var filterChips: some View {
        TabChip(title: L("uninst.filter.all"), isOn: model.filter == .all, ns: filterNS) { model.filter = .all }
        TabChip(title: L("uninst.filter.unused"), isOn: model.filter == .unused, ns: filterNS) { model.filter = .unused }
        TabChip(title: L("uninst.filter.large"), isOn: model.filter == .large, ns: filterNS) { model.filter = .large }
        TabChip(title: L("uninst.filter.appStore"), isOn: model.filter == .appStore, ns: filterNS) { model.filter = .appStore }
    }

    private var countLabel: some View {
        Text(L("uninst.count", model.visibleApps.count)).mcLabel(size: 9.5).lineLimit(1)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    searchField
                    sortMenu(iconOnly: false)
                    SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise", isDisabled: model.isLoading) { model.reload() }
                }
                HStack(spacing: 10) {
                    searchField
                    sortMenu(iconOnly: true)
                    Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(PressableButtonStyle())
                        .foregroundStyle(Theme.muted)
                        .disabled(model.isLoading)
                        .accessibilityLabel(L("common.rescan"))
                        .help(L("common.rescan"))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { filterChips; Spacer(); countLabel }
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { filterChips } }
                    countLabel
                }
            }
        }
    }

    @ViewBuilder private var appsList: some View {
        if model.isLoading && model.apps.isEmpty {
            VStack(spacing: 14) { ProgressView().controlSize(.large); Text(L("uninst.loading")).mcLabel() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.visibleApps.isEmpty {
            EmptyState(icon: "app.dashed", title: L("uninst.empty.title"), message: L("uninst.empty.message"))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(model.visibleApps.enumerated()), id: \.element.id) { i, app in
                            AppRow(app: app, isHighlighted: highlighted == app.id, model: model,
                                   onSelect: { highlighted = app.id; model.select(app) },
                                   onUninstall: { pendingConfirm = true; model.select(app) })
                                .id(app.id)
                                .mcEnter(index: i, animate: !model.entranceDone)
                        }
                    }
                    .padding(.horizontal, 32).padding(.bottom, 24)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.downArrow) { move(1, proxy); return .handled }
                .onKeyPress(.upArrow) { move(-1, proxy); return .handled }
                .onKeyPress(.return) {
                    guard let id = highlighted, let app = model.visibleApps.first(where: { $0.id == id }) else { return .ignored }
                    model.select(app)
                    return .handled
                }
                .onKeyPress(.escape) { highlighted = nil; return .handled }
            }
            .task { try? await Task.sleep(for: .milliseconds(700)); model.entranceDone = true }
        }
    }

    private func move(_ delta: Int, _ proxy: ScrollViewProxy) {
        let list = model.visibleApps
        guard !list.isEmpty else { return }
        let current = highlighted.flatMap { id in list.firstIndex { $0.id == id } }
        let next = current.map { min(list.count - 1, max(0, $0 + delta)) } ?? (delta > 0 ? 0 : list.count - 1)
        highlighted = list[next].id
        proxy.scrollTo(list[next].id)
    }
}

// MARK: - Small pieces

private struct TabChip: View {
    let title: String
    let isOn: Bool
    let ns: Namespace.ID
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? Theme.text : Theme.muted)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background {
                    // The highlight slides from the old chip to the new one (spring), scoped to the chips only.
                    if isOn {
                        Capsule().fill(Theme.purple.opacity(0.35)).matchedGeometryEffect(id: "highlight", in: ns)
                    }
                }
                .overlay {
                    Capsule().strokeBorder(Theme.line2, lineWidth: 1)
                    if isOn { Capsule().strokeBorder(Theme.purple, lineWidth: 1).matchedGeometryEffect(id: "ring", in: ns) }
                }
                .contentShape(Capsule())
                .animation(.mcSpringQuick, value: isOn)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

private struct AppIcon: View {
    let path: String
    var size: CGFloat = 38
    var body: some View { CachedIcon(path: path, size: size) }
}

private struct Badge: View {
    let text: String
    var warning = false
    var body: some View {
        Text(text).font(.mcLabel(9)).textCase(.uppercase).tracking(0.8)
            .foregroundStyle(warning ? Theme.gold : Theme.muted)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(warning ? Theme.gold.opacity(0.6) : Theme.line2, lineWidth: 1))
    }
}

private let relativeDateFormatter: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    f.dateTimeStyle = .named
    return f
}()

private func lastUsedText(_ date: Date?) -> String {
    guard let date else { return L("uninst.lastUsed.unknown") }
    return L("uninst.lastUsed", relativeDateFormatter.localizedString(for: date, relativeTo: Date()))
}

private func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    ToastCenter.pathCopied()
}

private struct AppRow: View {
    let app: InstalledApp
    var isHighlighted = false
    let model: UninstallerModel
    let onSelect: () -> Void
    let onUninstall: () -> Void
    var body: some View {
        Button(action: onSelect) {
            GlassCard(padding: 12) {
                HStack(spacing: 14) {
                    AppIcon(path: app.url.path)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            if app.isAppStore { Badge(text: L("uninst.badge.appStore")) }
                            if app.isUnused { Badge(text: L("uninst.badge.unused"), warning: true) }
                        }
                        Text([app.version.map { "v\($0)" }, lastUsedText(app.lastUsed)].compactMap { $0 }.joined(separator: "  ·  "))
                            .font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    if app.size > 0 { SizeText(bytes: app.size, font: .system(size: 13, weight: .semibold, design: .monospaced)) }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                }
            }
        }
        .buttonStyle(PressableButtonStyle())
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
            .strokeBorder(Theme.purple, lineWidth: isHighlighted ? 1.5 : 0))
        .contextMenu {
            Button(L("uninst.menu.showLeftovers"), action: onSelect)
            Button(L("common.revealInFinder")) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
            Button(L("uninst.menu.copyPath")) { copyToPasteboard(app.url.path) }
            Divider()
            Button(L("uninst.menu.uninstall"), action: onUninstall)
        }
    }
}

// MARK: - Detail

private struct AppDetailView: View {
    @ObservedObject var model: UninstallerModel
    let app: InstalledApp
    let onUninstall: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    HStack {
                        SecondaryButton(title: L("uninst.back"), icon: "chevron.left") { model.backToList() }
                        Spacer()
                    }
                    .mcReveal(index: 0)
                    GlassCard {
                        HStack(spacing: 16) {
                            AppIcon(path: app.url.path, size: 56)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(app.name).mcHeadline(size: 26).lineLimit(1)
                                Text([app.bundleID, app.version.map { "v\($0)" }].compactMap { $0 }.joined(separator: "  ·  "))
                                    .font(.mcLabel(10.5)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            CountingSizeText(bytes: app.size, font: .mcHeadline(24), gold: true, delay: 0.1)
                        }
                    }
                    .mcEnter(index: 1)
                    if model.appIsRunning { runningBanner }
                    if app.isRootOwned || app.isAppStore {
                        GlassCard {
                            HStack(spacing: 12) {
                                Image(systemName: "lock").foregroundStyle(Theme.gold)
                                Text(L("uninst.rootOwned")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                                Spacer()
                            }
                        }
                    }
                    leftoversSection.mcReveal(index: 3)
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 20)
            }
            actionBar.mcReveal(index: 8)
        }
    }

    private var runningBanner: some View {
        GlassCard {
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.gold)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("uninst.running.title")).font(.system(size: 14, weight: .semibold))
                    Text(L("uninst.running.message")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                SecondaryButton(title: L("uninst.quit"), icon: "power") { model.quitSelectedApp() }
            }
        }
    }

    private var leftoversSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !model.leftovers.isEmpty { CheckBox(state: model.leftoversSelection) { model.toggleAllLeftovers() } }
                Text(L("uninst.leftovers.title")).mcLabel()
                Spacer()
            }
            .padding(.top, 8)
            if model.isFindingLeftovers {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("uninst.leftovers.searching")).mcLabel(size: 9.5) }
                    .padding(.vertical, 12)
            } else if model.leftovers.isEmpty {
                Text(L("uninst.leftovers.none")).font(.system(size: 12.5)).foregroundStyle(Theme.muted).padding(.vertical, 8)
            } else {
                GlassCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(model.leftovers) { item in
                            LeftoverRow(item: item) { model.toggle(item) }
                        }
                    }
                }
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("uninst.willFree")).mcLabel(size: 9.5)
                SizeText(bytes: model.uninstallSize, font: .mcHeadline(24), gold: true, animated: true)
            }
            Spacer()
            PrimaryButton(title: L("uninst.uninstall"), icon: "trash", style: .gradient,
                          isDisabled: model.appIsRunning || model.isFindingLeftovers, action: onUninstall)
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

private func shortPath(_ url: URL) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
}

private struct LeftoverRow: View {
    let item: ScanItem
    let onToggle: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            CheckBox(state: item.isSelected ? .all : .none, action: onToggle)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                Text(shortPath(item.url)).font(.mcLabel(9.5)).foregroundStyle(Theme.muted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            SizeText(bytes: item.size, font: .system(size: 12, design: .monospaced))
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                Image(systemName: "magnifyingglass.circle").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(PressableButtonStyle())
            .help(L("common.revealInFinder"))
            .accessibilityLabel(L("common.revealInFinder"))
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .contextMenu {
            Button(L("common.revealInFinder")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button(L("uninst.menu.copyPath")) { copyToPasteboard(item.url.path) }
            Divider()
            Button(item.isSelected ? L("uninst.menu.deselect") : L("uninst.menu.select"), action: onToggle)
        }
    }
}

// MARK: - Orphaned leftovers tab

private struct OrphansView: View {
    @ObservedObject var model: UninstallerModel
    let onClean: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if model.isScanningOrphans {
                VStack(spacing: 14) { ProgressView().controlSize(.large); Text(L("uninst.loading")).mcLabel() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.orphans.isEmpty {
                EmptyState(icon: "checkmark.seal", title: L("uninst.orphans.empty.title"),
                           message: L("uninst.orphans.empty.message"))
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        GlassCard {
                            HStack(spacing: 12) {
                                Image(systemName: "info.circle").foregroundStyle(Theme.gold)
                                Text(L("uninst.orphans.note")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                                Spacer()
                            }
                        }
                        GlassCard(padding: 0) {
                            LazyVStack(spacing: 0) {
                                ForEach(model.orphans) { item in
                                    LeftoverRow(item: item) { model.toggleOrphan(item) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 32).padding(.bottom, 20)
                }
                actionBar
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("common.selected")).mcLabel(size: 9.5)
                SizeText(bytes: model.orphansSize, font: .mcHeadline(24), gold: true, animated: true)
            }
            Spacer()
            SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.scanOrphans() }
            PrimaryButton(title: L("common.clean"), icon: "sparkles", style: .gradient,
                          isDisabled: model.selectedOrphans.isEmpty, action: onClean)
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: - App not removed

private struct AppNotRemovedView: View {
    let app: InstalledApp?
    let issue: RemovalIssue?
    let onDone: () -> Void

    private var message: String {
        guard let issue else { return L("uninst.fail.generic", "") }
        return PrivilegedRemovalError(issue: issue).errorDescription ?? ""
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: issue == .cancelled ? "xmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 44, weight: .light)).foregroundStyle(Theme.gold)
            Text(L("uninst.fail.title")).mcHeadline(size: 26).multilineTextAlignment(.center)
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 460)
            if issue != .cancelled {
                Text(L("uninst.failed.hint")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: 460)
            }
            HStack(spacing: 10) {
                if issue == .notAllowed {
                    SecondaryButton(title: L("uninst.fail.openAutomation"), icon: "gearshape") { PrivilegedRemoval.openAutomationSettings() }
                }
                if let app, issue != .cancelled {
                    SecondaryButton(title: L("common.revealInFinder"), icon: "magnifyingglass") {
                        NSWorkspace.shared.activateFileViewerSelecting([app.url])
                    }
                }
                PrimaryButton(title: L("common.done"), icon: "checkmark", style: .gradient, action: onDone)
            }
            .padding(.top, 6)
        }
        .padding(32)
    }
}

// MARK: - Result

/// CleanResultView plus the reason for every item that could not be moved (e.g. apps owned by root).
private struct ResultScreen: View {
    let result: CleanResult
    let onDone: () -> Void
    var body: some View {
        ZStack(alignment: .bottom) {
            CleanResultView(result: result, onDone: onDone)
            if !result.failures.isEmpty || !result.skippedBySafety.isEmpty {
                GlassCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("uninst.failed.title")).mcLabel(size: 9.5)
                        ForEach(result.failures.prefix(4)) { f in
                            Text("\(f.url.lastPathComponent): \(f.reason)").font(.system(size: 11.5))
                                .foregroundStyle(Theme.gold).lineLimit(2)
                        }
                        if result.failures.contains(where: { $0.url.pathExtension == "app" }) {
                            Text(L("uninst.failed.hint")).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .frame(maxWidth: 520).padding(.bottom, 24)
            }
        }
    }
}
