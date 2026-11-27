import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SpaceLensView: View {
    @EnvironmentObject private var model: SpaceLensModel
    @State private var confirming = false
    @State private var importing = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.phase {
            case .browsing: browser
            case .cleaning:
                VStack(spacing: 18) {
                    ProgressView().controlSize(.large)
                    Text(L("common.cleaning")).mcLabel()
                }
            case .done:
                CleanResultView(result: model.result ?? CleanResult()) { model.reset() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.start() }
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("lens.confirm.title"),
                         message: LP("lens.confirm.message", model.selectedNodes.count),
                         bytes: model.selectedSize, confirmTitle: L("lens.moveToTrash"), destructive: true) {
                confirming = false
                Task { await model.cleanSelected() }
            } onCancel: { confirming = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.setRoot(url) }
        }
    }

    private var actions: SpaceNodeActions {
        SpaceNodeActions(
            toggle: { model.toggle($0) },
            enter: { model.enter($0) },
            reveal: { if let u = $0.url { SpaceActions.reveal([u]) } },
            copyPath: { if let u = $0.url { SpaceActions.copyPath([u]) } },
            trash: { model.selectOnly($0); if model.selection.contains($0.id) { confirming = true } })
    }

    // MARK: Browser

    private var browser: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                SectionHeader(label: L("lens.label"), title: L("lens.title"), highlight: L("lens.title.highlight"))
                rootBar
                breadcrumb
            }
            .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 12)

            HStack(alignment: .top, spacing: 14) {
                treemapArea
                sidePanel.frame(minWidth: 240, idealWidth: 330, maxWidth: 420)
            }
            .padding(.horizontal, 32).padding(.bottom, 14)

            if !model.selection.isEmpty { actionBar }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        // Escape goes up one level.
        .onExitCommand { if model.canGoUp && !confirming { model.goUp() } }
        .focusedSceneValue(\.scanAction, { model.reload() })
        .focusedSceneValue(\.trashSelectionAction, model.selection.isEmpty ? nil : { confirming = true })
    }

    private var rootButtons: some View {
        HStack(spacing: 10) {
            SecondaryButton(title: L("lens.root.home"), icon: "house") {
                model.setRoot(FileManager.default.homeDirectoryForCurrentUser)
            }
            SecondaryButton(title: L("lens.root.volume"), icon: "internaldrive") { model.setRoot(URL(fileURLWithPath: "/")) }
            SecondaryButton(title: L("lens.root.choose"), icon: "folder.badge.plus") { importing = true }
        }
    }

    private var rootIconButtons: some View {
        HStack(spacing: 8) {
            SpaceIconButton(symbol: "house", help: L("lens.root.home")) {
                model.setRoot(FileManager.default.homeDirectoryForCurrentUser)
            }
            SpaceIconButton(symbol: "internaldrive", help: L("lens.root.volume")) { model.setRoot(URL(fileURLWithPath: "/")) }
            SpaceIconButton(symbol: "folder.badge.plus", help: L("lens.root.choose")) { importing = true }
        }
    }

    private var rootBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                rootButtons
                Spacer(minLength: 8)
                if let cap = model.capacity { capacityView(cap) }
            }
            HStack(spacing: 10) {
                rootIconButtons
                Spacer(minLength: 8)
                if let cap = model.capacity { capacityView(cap) }
            }
            VStack(alignment: .leading, spacing: 8) {
                rootIconButtons
                if let cap = model.capacity { capacityView(cap, alignment: .leading) }
            }
        }
    }

    private func capacityView(_ cap: (total: Int64, available: Int64), alignment: HorizontalAlignment = .trailing) -> some View {
        let used = cap.total - cap.available
        let frac = cap.total > 0 ? min(max(Double(used) / Double(cap.total), 0), 1) : 0
        return VStack(alignment: alignment, spacing: 4) {
            Text(L("lens.capacity", SizeFormat.string(used), SizeFormat.string(cap.total), SizeFormat.string(cap.available)))
                .mcLabel(size: 9.5).lineLimit(1).minimumScaleFactor(0.85)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line2.opacity(0.5)).frame(width: 220, height: 5)
                Capsule().fill(Theme.gradient).frame(width: 220 * frac, height: 5)
            }
            .frame(width: 220, height: 5)
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            Button { model.goUp() } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.canGoUp ? Theme.text : Theme.line2).frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle()).disabled(!model.canGoUp).help(L("lens.back"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(model.trail.enumerated()), id: \.offset) { i, url in
                        if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.muted) }
                        let last = i == model.trail.count - 1
                        Button { model.goTo(i) } label: {
                            Text(crumbName(url, first: i == 0)).font(.system(size: 12.5, weight: last ? .semibold : .regular))
                                .foregroundStyle(last ? Theme.gold : Theme.muted)
                        }
                        .buttonStyle(.plain).disabled(last)
                    }
                }
            }
            Spacer(minLength: 8)
            if model.isLoading { ProgressView().controlSize(.small) }
            SizeText(bytes: model.totalSize, font: .system(size: 12.5, weight: .semibold, design: .monospaced))
        }
    }

    private func crumbName(_ url: URL, first: Bool) -> String {
        if url.path == "/" { return "Macintosh HD" }
        if first { return SpaceFS.abbreviated(url.path) }
        return url.lastPathComponent
    }

    // MARK: Treemap

    private var treemapArea: some View {
        ZStack {
            if model.loadFailed {
                VStack(spacing: 12) {
                    EmptyState(icon: "lock", title: L("lens.denied.title"), message: L("lens.denied.message"))
                    if !model.hasFullDiskAccess { FullDiskAccessCard().padding(.horizontal, 20) }
                }
            } else if model.nodes.isEmpty && !model.isLoading {
                EmptyState(icon: "folder", title: L("lens.empty.title"), message: L("lens.empty.message"))
            } else {
                TreemapView(tiles: model.tiles, revision: model.tilesRevision, depth: model.trail.count,
                            hover: model.hover, selection: model.selection, actions: actions)
                    .id(model.current)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.current)
        .frame(minWidth: 200, maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
    }

    // MARK: Side panel

    private var sidePanel: some View {
        VStack(spacing: 10) {
            if !model.hasFullDiskAccess && model.loadFailed == false && model.isVolumeRoot { FullDiskAccessCard() }
            GlassCard(padding: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.nodes) { node in
                            SpaceRow(node: node, selected: model.selection.contains(node.id), hover: model.hover, actions: actions)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var selectedLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("common.selected")).mcLabel(size: 9.5)
            SizeText(bytes: model.selectedSize, font: .mcHeadline(24), gold: true)
        }
    }

    private var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                selectedLabel
                Spacer(minLength: 8)
                SecondaryButton(title: L("large.clearSelection")) { model.selection = [] }
                PrimaryButton(title: L("lens.moveToTrash"), icon: "trash", style: .gradient) { confirming = true }
            }
            HStack(spacing: 10) {
                selectedLabel
                Spacer(minLength: 8)
                SpaceIconButton(symbol: "xmark.circle", help: L("large.clearSelection")) { model.selection = [] }
                SpaceIconButton(symbol: "trash", help: L("lens.moveToTrash"), prominent: true) { confirming = true }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: - Shared node actions + menu

struct SpaceNodeActions {
    let toggle: (SpaceNode) -> Void
    let enter: (SpaceNode) -> Void
    let reveal: (SpaceNode) -> Void
    let copyPath: (SpaceNode) -> Void
    let trash: (SpaceNode) -> Void
}

private struct SpaceNodeMenu: View {
    let node: SpaceNode
    let actions: SpaceNodeActions

    var body: some View {
        if node.url != nil {
            if node.canEnter { Button(L("lens.open")) { actions.enter(node) } }
            Button(L("common.revealInFinder")) { actions.reveal(node) }
            Button(L("large.copyPath")) { actions.copyPath(node) }
            if node.isSelectable {
                Divider()
                Button(L("lens.moveToTrashMenu")) { actions.trash(node) }
            }
        }
    }
}

// MARK: - Side panel row

private struct SpaceRow: View {
    let node: SpaceNode
    let selected: Bool
    @ObservedObject var hover: SpaceHover
    let actions: SpaceNodeActions

    private static let barWidth: CGFloat = 110

    var body: some View {
        let highlighted = hover.id == node.id
        HStack(spacing: 10) {
            if node.isSelectable {
                CheckBox(state: selected ? .all : .none) { actions.toggle(node) }
            } else {
                Image(systemName: node.kind == .item ? "lock" : "circle.dashed").font(.system(size: 11))
                    .foregroundStyle(Theme.muted).frame(width: 18, height: 18)
                    .help(node.kind == .item ? L("lens.protected") : "")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: node.isDirectory ? "folder.fill" : "doc").font(.system(size: 11))
                        .foregroundStyle(node.isDirectory ? Theme.purple : Theme.muted)
                    Text(node.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                }
                Capsule().fill(highlighted ? Theme.gold : Theme.purple.opacity(0.7))
                    .frame(width: max(2, Self.barWidth * CGFloat(node.fraction)), height: 3)
                    .frame(width: Self.barWidth, alignment: .leading)
            }
            Spacer(minLength: 4)
            if node.isPending { ProgressView().controlSize(.mini) }
            else { Text(node.sizeText).font(.system(size: 11.5, design: .monospaced)).monospacedDigit().lineLimit(1) }
            if let url = node.url {
                Button { SpaceActions.reveal([url]) } label: {
                    Image(systemName: "magnifyingglass.circle").font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(PressableButtonStyle()).help(L("common.revealInFinder"))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(highlighted ? Theme.purple.opacity(0.12) : .clear)
        .contentShape(Rectangle())
        // Single click selects, double click enters (Finder convention).
        .gesture(
            TapGesture(count: 2).onEnded { if node.canEnter { actions.enter(node) } }
                .exclusively(before: TapGesture().onEnded { actions.toggle(node) })
        )
        .onHover { inside in
            if inside { hover.id = node.id } else if hover.id == node.id { hover.id = nil }
        }
        .contextMenu { SpaceNodeMenu(node: node, actions: actions) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(node.name), \(node.sizeText)")
    }
}

// MARK: - Treemap

/// Draws the tiles. Its inputs are the tiles, the selection and the size: hover and mouse position are handled by
/// `TreemapInteractionLayer`, so moving the pointer never re-lays-out or redraws this canvas.
struct TreemapView: View {
    let tiles: [SpaceNode]
    let revision: Int
    let depth: Int
    let hover: SpaceHover
    let selection: Set<String>
    fileprivate let actions: SpaceNodeActions

    @State private var layoutCache = TreemapLayoutCache()

    private static let shades: [UInt32] = [0x4A1590, 0x5A19AE, 0x6B1FC9, 0x7A2BE0, 0x5412A0, 0x6420BA]
    private static let fileShades: [UInt32] = [0x2F2745, 0x362B52, 0x3C3160]

    private func color(_ node: SpaceNode, index: Int) -> Color {
        switch node.kind {
        case .free: return Color(hex: 0x181818)
        case .other, .merged: return Color(hex: 0x2A2A2A)
        case .item:
            if selection.contains(node.id) { return Theme.gold }
            if node.isDirectory { return Color(hex: Self.shades[(index + depth) % Self.shades.count]) }
            return Color(hex: Self.fileShades[index % Self.fileShades.count])
        }
    }

    var body: some View {
        GeometryReader { geo in
            let layout = layoutCache.rects(for: tiles, revision: revision, size: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for (i, node) in tiles.enumerated() where i < layout.count {
                        let r = layout[i].insetBy(dx: 0.75, dy: 0.75)
                        guard r.width >= 1.5, r.height >= 1.5 else { continue }
                        let path = Path(roundedRect: r, cornerRadius: 3)
                        let isGold = selection.contains(node.id)
                        ctx.fill(path, with: .color(color(node, index: i).opacity(node.kind == .free ? 1 : 0.92)))
                        if node.kind == .free {
                            ctx.stroke(path, with: .color(Theme.line2), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        // Labels are only resolved for tiles big enough to show them.
                        if r.width > 78, r.height > 36 {
                            var inner = ctx
                            inner.clip(to: Path(r.insetBy(dx: 2, dy: 2)))
                            let fg: Color = isGold ? Color.black : Theme.text
                            inner.draw(ctx.resolve(Text(node.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(fg)),
                                       at: CGPoint(x: r.minX + 8, y: r.minY + 6), anchor: .topLeading)
                            inner.draw(ctx.resolve(Text(node.sizeText).font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(fg.opacity(0.75))),
                                       at: CGPoint(x: r.minX + 8, y: r.minY + 22), anchor: .topLeading)
                        }
                    }
                }
                .accessibilityChildren {
                    ForEach(tiles) { node in Text("\(node.name), \(node.sizeText)") }
                }
                TreemapInteractionLayer(tiles: tiles, rects: layout, size: geo.size, hover: hover, actions: actions)
            }
        }
    }
}

/// Pointer handling, hover highlight and tooltip. Only this small view re-renders on mouse moves.
private struct TreemapInteractionLayer: View {
    let tiles: [SpaceNode]
    let rects: [CGRect]
    let size: CGSize
    @ObservedObject var hover: SpaceHover
    let actions: SpaceNodeActions

    @State private var mouse: CGPoint = .zero

    private func hitIndex(_ p: CGPoint) -> Int? {
        rects.indices.first { rects[$0].width > 0 && rects[$0].contains(p) }
    }

    private var hoveredIndex: Int? {
        guard let id = hover.id else { return nil }
        return tiles.firstIndex { $0.id == id }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
            if let i = hoveredIndex, i < rects.count, tiles[i].kind == .item {
                let r = rects[i].insetBy(dx: 0.75, dy: 0.75)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.gold.opacity(0.92))
                    .frame(width: max(r.width, 0), height: max(r.height, 0))
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
                if r.width > 78, r.height > 36 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tiles[i].name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(tiles[i].sizeText).font(.system(size: 10.5, design: .monospaced)).opacity(0.75)
                    }
                    .foregroundStyle(Color.black)
                    .padding(.leading, 8).padding(.top, 6)
                    .frame(width: max(r.width - 4, 0), height: max(r.height - 4, 0), alignment: .topLeading)
                    .clipped()
                    .offset(x: r.minX + 2, y: r.minY + 2)
                    .allowsHitTesting(false)
                }
            }
            if let i = hoveredIndex, i < rects.count, rects[i].contains(mouse) {
                tooltip(tiles[i])
                    .position(x: min(max(mouse.x + 14, 80), max(size.width - 90, 80)),
                              y: min(max(mouse.y + 26, 20), max(size.height - 24, 20)))
                    .allowsHitTesting(false)
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                mouse = p
                let id = hitIndex(p).map { tiles[$0].id }
                if id != hover.id { hover.id = id }
            case .ended:
                hover.id = nil
            }
        }
        // Single click selects, double click enters.
        .gesture(
            SpatialTapGesture(count: 2).onEnded { e in
                if let i = hitIndex(e.location) { actions.enter(tiles[i]) }
            }
            .exclusively(before: SpatialTapGesture().onEnded { e in
                if let i = hitIndex(e.location) { actions.toggle(tiles[i]) }
            })
        )
        .contextMenu {
            if let i = hoveredIndex { SpaceNodeMenu(node: tiles[i], actions: actions) }
        }
    }

    private func tooltip(_ node: SpaceNode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(node.sizeText).font(.mcLabel(10.5)).foregroundStyle(Theme.gold)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
        .frame(maxWidth: 220)
    }
}
