import SwiftUI
import AppKit
import QuickLook
import UniformTypeIdentifiers

struct DuplicatesView: View {
    @EnvironmentObject private var model: DuplicatesModel
    @State private var confirming = false
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var previewURL: URL?
    @State private var previewURLs: [URL] = []

    var body: some View {
        ZStack {
            if model.phase == .idle || model.phase == .scanning { PurpleGlow().offset(y: -40) }
            switch model.phase {
            case .idle: idle
            case .scanning: scanning
            case .results: results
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
        .sheet(isPresented: $confirming) {
            ConfirmSheet(title: L("dup.confirm.title"),
                         message: LP("dup.confirm.message", model.selectedCount),
                         bytes: model.selectedSize, confirmTitle: L("dup.moveToTrash"), destructive: true) {
                confirming = false
                Task { await model.cleanSelected() }
            } onCancel: { confirming = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.addFolders(urls) }
        }
        .quickLookPreview($previewURL, in: previewURLs)
        .focusedSceneValue(\.scanAction, canScan ? { model.startScan() } : nil)
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .focusedSceneValue(\.trashSelectionAction, model.phase == .results && model.hasSelection ? { confirming = true } : nil)
        .onExitCommand { if model.phase == .scanning { model.cancelScan() } }
    }

    private var canScan: Bool {
        switch model.phase {
        case .idle: return !model.activeFolders.isEmpty
        case .results: return true
        default: return false
        }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionHeader(label: L("dup.label"), title: L("dup.title"), highlight: L("dup.title.highlight"))
            Text(L("dup.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted).frame(maxWidth: 460, alignment: .leading)
                .multilineTextAlignment(.leading)
            VStack(alignment: .leading, spacing: 12) {
                Text(L("dup.folders")).mcLabel(size: 9.5)
                SpaceFlowLayout(spacing: 8) {
                    ForEach(model.folders) { f in folderChip(f) }
                    Button { importing = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                            Text(L("dup.addFolder")).font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(Theme.text).padding(.horizontal, 10).padding(.vertical, 5)
                        .overlay(Capsule().strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .frame(maxWidth: 520, alignment: .leading)
                Text(L("dup.dropHint")).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                Toggle(L("dup.includeSmall"), isOn: $model.includeSmall)
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(dropTargeted ? Theme.purple : Color.clear, lineWidth: 1.5))
            .dropDestination(for: URL.self) { urls, _ in
                model.addFolders(urls)
                return !urls.isEmpty
            } isTargeted: { dropTargeted = $0 }
            PrimaryButton(title: L("common.scan"), icon: "magnifyingglass", style: .gradient, size: .large,
                          isDisabled: model.activeFolders.isEmpty) { model.startScan() }
        }
        .padding(.horizontal, 32).padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mcEnter()
    }

    private func folderChip(_ f: DuplicatesModel.Folder) -> some View {
        Button { model.toggleFolder(f) } label: {
            HStack(spacing: 5) {
                Image(systemName: f.isOn ? "checkmark" : "folder").font(.system(size: 10.5, weight: .semibold))
                Text(f.url.lastPathComponent).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(f.isOn ? Color.white : Theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(f.isOn ? Theme.purple : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(f.isOn ? Theme.purple : Theme.line2, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .help(SpaceFS.abbreviated(f.url.path))
    }

    // MARK: Scanning

    private var scanning: some View {
        VStack(spacing: 22) {
            ProgressRing(progress: model.progressFraction)
            Text(phaseText).mcLabel()
            SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
        }
    }

    private var phaseText: String {
        let p = model.progress
        switch p.phase {
        case .collecting: return L("dup.phase.collecting")
        case .quickCheck: return L("dup.phase.quick", p.done, p.total)
        case .fullCheck: return L("dup.phase.full", p.done, p.total)
        }
    }

    // MARK: Results

    private var results: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 12) {
                    SectionHeader(label: L("dup.label"), title: L("dup.results.title"),
                                  highlightBytes: model.totalWasted, countUp: !model.entranceDone, countKey: "dup.total")
                        .padding(.bottom, 4)
                        .mcReveal(index: 0, animate: !model.entranceDone)
                    if !model.hasFullDiskAccess { FullDiskAccessCard() }
                    if model.groups.isEmpty {
                        EmptyState(icon: "checkmark.seal", title: L("dup.empty.title"), message: L("dup.empty.message"))
                            .frame(height: 280)
                    } else {
                        Text(LP("dup.summary", model.groups.count)).mcLabel()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(model.groups.enumerated()), id: \.element.id) { i, group in
                            DuplicateGroupCard(
                                index: i + 1, animate: !model.entranceDone,
                                group: group,
                                isOpen: model.expanded.contains(group.id),
                                selected: model.selectedByGroup[group.id] ?? [],
                                onToggleOpen: { model.toggleExpanded(group.id) },
                                onToggleFile: { model.toggle($0, in: group) },
                                onKeepOnly: { model.keepOnly($0, in: group) },
                                onPreview: { file in
                                    previewURLs = group.files.map(\.url)
                                    previewURL = file.url
                                })
                            .equatable()
                        }
                    }
                }
                .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 20)
            }
            .task { try? await Task.sleep(for: .milliseconds(900)); model.entranceDone = true }
            actionBar.mcReveal(index: 8, animate: !model.entranceDone)
        }
    }

    private var selectedLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("common.selected")).mcLabel(size: 9.5)
            SizeText(bytes: model.selectedSize, font: .mcHeadline(24), gold: true, animated: true)
        }
    }

    private var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                selectedLabel
                Spacer(minLength: 8)
                if model.hasSelection { SecondaryButton(title: L("large.clearSelection")) { model.clearSelection() } }
                SecondaryButton(title: L("dup.smartSelect"), icon: "wand.and.stars", isDisabled: model.groups.isEmpty) { model.smartSelect() }
                SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise") { model.startScan() }
                PrimaryButton(title: L("dup.moveToTrash"), icon: "trash", style: .gradient,
                              isDisabled: !model.hasSelection) { confirming = true }
            }
            HStack(spacing: 10) {
                selectedLabel
                Spacer(minLength: 8)
                if model.hasSelection {
                    SpaceIconButton(symbol: "xmark.circle", help: L("large.clearSelection")) { model.clearSelection() }
                }
                SpaceIconButton(symbol: "wand.and.stars", help: L("dup.smartSelect"), isDisabled: model.groups.isEmpty) { model.smartSelect() }
                SpaceIconButton(symbol: "arrow.clockwise", help: L("common.rescan")) { model.startScan() }
                SpaceIconButton(symbol: "trash", help: L("dup.moveToTrash"), prominent: true,
                                isDisabled: !model.hasSelection) { confirming = true }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: - Group card (plain values + closures: it only redraws when its own group changes)

private struct DuplicateGroupCard: View, Equatable {
    let index: Int
    let animate: Bool
    let group: DuplicateGroup
    let isOpen: Bool
    let selected: Set<URL>
    let onToggleOpen: () -> Void
    let onToggleFile: (DuplicateFile) -> Void
    let onKeepOnly: (DuplicateFile) -> Void
    let onPreview: (DuplicateFile) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.index == b.index && a.animate == b.animate && a.group == b.group && a.isOpen == b.isOpen && a.selected == b.selected
    }

    var body: some View {
        let first = group.files[0]
        GlassCard(padding: 0, hoverLift: true) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    DuplicateThumb(url: first.url)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(first.url.lastPathComponent).font(.system(size: 14, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Text("\(LP("dup.copies", group.files.count)) · \(L("dup.each", SizeFormat.string(group.size)))")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        SizeText(bytes: group.wasted, font: .system(size: 14, weight: .semibold, design: .monospaced), gold: true)
                        Text(L("dup.wasted")).mcLabel(size: 9.5)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(isOpen ? 90 : 0)).animation(.mcSpringQuick, value: isOpen)
                        .frame(width: 24, height: 24)
                }
                .padding(14)
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggleOpen)

                if isOpen {
                    Divider().overlay(Theme.line)
                    VStack(spacing: 0) {
                        ForEach(Array(group.files.enumerated()), id: \.element.id) { i, file in
                            copyRow(file).mcDisclosureItem(index: i)
                        }
                    }
                }
            }
        }
        .mcEnter(index: index, animate: animate)
    }

    private func copyRow(_ file: DuplicateFile) -> some View {
        let on = selected.contains(file.url)
        let can = on || selected.count < group.files.count - 1   // O(1): never select every copy
        return HStack(spacing: 12) {
            CheckBox(state: on ? .all : .none) { onToggleFile(file) }
                .opacity(can ? 1 : 0.35).disabled(!can)
                .help(can ? "" : L("dup.keepOne"))
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                Text(SpaceFS.abbreviated(file.url.deletingLastPathComponent().path))
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            Text(SpaceFS.dateText(file.created ?? file.modified)).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            Button { SpaceActions.reveal([file.url]) } label: {
                Image(systemName: "magnifyingglass.circle").font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(PressableButtonStyle()).help(L("common.revealInFinder"))
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu {
            Button(L("common.revealInFinder")) { SpaceActions.reveal([file.url]) }
            Button(L("large.quickLook")) { onPreview(file) }
            Button(L("large.copyPath")) { SpaceActions.copyPath([file.url]) }
            Divider()
            Button(L("dup.keepThis")) { onKeepOnly(file) }
        }
    }
}

/// Image thumbnail when the file is an image, otherwise the Finder icon. Decoded thumbnails are cached.
private struct DuplicateThumb: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? DuplicateThumbnails.cached(url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(contentMode: .fit).padding(4)
            }
        }
        .frame(width: 44, height: 44)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
        .task(id: url) {
            if DuplicateThumbnails.cached(url) != nil { return }
            image = await DuplicateThumbnails.load(url)
        }
    }
}
