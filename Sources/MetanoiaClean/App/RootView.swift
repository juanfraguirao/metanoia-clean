import SwiftUI

struct RootView: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var updates: UpdateManager

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 232, max: 260)
        } detail: {
            ZStack {
                Theme.canvas.ignoresSafeArea()
                detail
            }
            // Sidebar navigation is used constantly: never animate the switch itself
            // (entrance animations inside the sections still run).
            .transaction(value: router.selection) { $0.animation = nil }
            .mcToastHost()
        }
        .navigationSplitViewStyle(.balanced)
        .modifier(HiddenToolbarChrome())
        .background(Theme.canvas)
        .sheet(isPresented: $router.showAbout) { AboutView() }
        .sheet(isPresented: Binding(get: { updates.showSheet && !updates.isRequired }, set: { updates.showSheet = $0 })) { UpdateSheet() }
        .overlay { if updates.isRequired { RequiredUpdateOverlay() } }
        .task { updates.startAutoCheck() }
    }

    @ViewBuilder private var detail: some View {
        switch router.selection {
        case .smartScan: SmartScanView()
        case .systemJunk: SystemJunkView()
        case .trash: TrashView()
        case .largeFiles: LargeFilesView()
        case .spaceLens: SpaceLensView()
        case .duplicates: DuplicatesView()
        case .uninstaller: UninstallerView()
        case .loginItems: LoginItemsView()
        case .privacy: PrivacyView()
        case .maintenance: MaintenanceView()
        case .monitor: MonitorView()
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var router: Router

    // Native sidebar List: correct hit-testing and hover with the hidden title bar.
    // (A custom ScrollView here shifted clicks onto the row below.)
    private var selection: Binding<SidebarItem?> {
        Binding(get: { router.selection }, set: { if let v = $0 { router.selection = v } })
    }

    var body: some View {
        List(selection: selection) {
            ForEach(SidebarGroup.all) { group in
                if let key = group.titleKey {
                    Section {
                        rows(group)
                    } header: {
                        Text(L(key)).mcLabel(size: 10)
                    }
                } else {
                    rows(group)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.surface)
        .tint(Theme.purple)
        .safeAreaInset(edge: .bottom, spacing: 0) { SidebarFooter() }
    }

    @ViewBuilder private func rows(_ group: SidebarGroup) -> some View {
        ForEach(group.items) { item in
            Label {
                Text(L(item.titleKey)).font(.system(size: 13, weight: router.selection == item ? .semibold : .regular))
            } icon: {
                Image(systemName: item.icon)
                    .foregroundStyle(router.selection == item ? Theme.purple : Theme.muted)
            }
            .tag(item)
        }
    }
}

private struct SidebarFooter: View {
    @EnvironmentObject private var router: Router
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Theme.line)
            DonateButton(style: .card)
            if let logo = ResourceImage.logo, let url = URL(string: AppConfig.studioURL) {
                Link(destination: url) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("sidebar.madeBy")).mcLabel(size: 10)
                        Image(nsImage: logo).resizable().scaledToFit().frame(height: 22)
                            .opacity(hovering ? 1 : 0.7)
                            .animation(.mcOut(0.16), value: hovering)
                    }
                }
                .onHover { hovering = $0 }
                .help(L("about.studio"))
            }
            HStack(spacing: 6) {
                if let url = URL(string: AppConfig.repoURL) {
                    Link(destination: url) { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                }
                Spacer()
                Button { router.showAbout = true } label: {
                    Text(AppConfig.versionLabel).font(.system(size: 10, design: .monospaced))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
                .help(L("about.menu")).accessibilityLabel(L("about.version", AppConfig.versionLabel))
                Button { router.showAbout = true } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain).help(L("about.menu")).accessibilityLabel(L("about.menu"))
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted).labelStyle(.titleAndIcon)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .background(Theme.surface)
    }
}


/// Removes the grey window-toolbar strip (most visible in full screen) so the
/// dark canvas runs edge to edge. In full screen the toolbar only shows on hover.
private struct HiddenToolbarChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .windowToolbarFullScreenVisibility(.onHover)
        } else {
            content.toolbarBackground(.hidden, for: .windowToolbar)
        }
    }
}
