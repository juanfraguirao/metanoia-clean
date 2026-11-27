import SwiftUI
import AppKit
import QuickLook

struct LargeFilesView: View {
    @EnvironmentObject private var model: LargeFilesModel
    @State private var confirming = false
    @State private var previewURL: URL?
    @State private var previewURLs: [URL] = []

    var body: some View {
        ZStack {
            if model.phase == .idle { PurpleGlow().offset(y: -40) }
            switch model.phase {
            case .idle: idle
            case .scanning, .results: browser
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
            ConfirmSheet(title: L("large.confirm.title"),
                         message: LP("large.confirm.message", model.selection.count),
                         bytes: model.selectedSize, confirmTitle: L("large.moveToTrash"), destructive: true) {
                confirming = false
                Task { await model.cleanSelected() }
            } onCancel: { confirming = false }
        }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(alignment: .leading, spacing: 22) {
            SectionHeader(label: L("large.label"), title: L("large.title"), highlight: L("large.title.highlight"))
            Text(L("large.intro")).font(.system(size: 14)).foregroundStyle(Theme.muted).frame(maxWidth: 460, alignment: .leading)
                .multilineTextAlignment(.leading)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("large.threshold")).mcLabel(size: 9.5)
                thresholdPicker
            }
            .frame(maxWidth: 380)
            PrimaryButton(title: L("common.scan"), icon: "magnifyingglass", style: .gradient, size: .large) { model.startScan() }
        }
        .padding(.horizontal, 32).padding(.top, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mcEnter()
    }

    private var thresholdPicker: some View {
        Picker("", selection: $model.threshold) {
            ForEach(LargeFilesModel.thresholds, id: \.self) { t in
                Text(LargeFilesModel.thresholdLabel(t)).tag(t)
            }
        }
        .pickerStyle(.segmented).labelsHidden()
    }

    // MARK: Browser (streams while scanning)

    private var browser: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                SectionHeader(label: L("large.label"), title: L("large.results.title"),
                              highlightBytes: model.totalSize, countUp: !model.entranceDone, countKey: "large.total")
                    .mcReveal(index: 0, animate: !model.entranceDone)
                if !model.hasFullDiskAccess { FullDiskAccessCard() }
                if model.phase == .scanning { scanStatus }
                filters.mcReveal(index: 1, animate: !model.entranceDone)
            }
            .padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 12)

            if model.visible.isEmpty && model.phase == .results {
                EmptyState(icon: "checkmark.seal", title: L("large.empty.title"), message: L("large.empty.message"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                fileTable
                    .padding(.horizontal, 32).padding(.bottom, 14)
                    .mcReveal(index: 3, animate: !model.entranceDone)
            }
            actionBar.mcReveal(index: 8, animate: !model.entranceDone)
        }
        .task { try? await Task.sleep(for: .milliseconds(900)); model.entranceDone = true }
        .focusedSceneValue(\.scanAction, model.phase == .scanning ? nil : { model.startScan() })
        .focusedSceneValue(\.stopAction, model.phase == .scanning ? { model.cancelScan() } : nil)
        .focusedSceneValue(\.trashSelectionAction, model.selection.isEmpty ? nil : { confirming = true })
        .onExitCommand { if model.phase == .scanning { model.cancelScan() } }
    }

    private var scanStatus: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(LP("large.scanning", model.foundCount)).mcLabel().lineLimit(1).minimumScaleFactor(0.85)
            Spacer()
            SecondaryButton(title: L("common.cancel")) { model.cancelScan() }
        }
    }

    // MARK: Table

    private var fileTable: some View {
        Table(of: LargeFile.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn(L("large.col.name"), value: \.name) { file in
                HStack(spacing: 8) {
                    Image(systemName: file.kind.icon).font(.system(size: 13)).foregroundStyle(Theme.purple).frame(width: 18)
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                }
            }
            .width(min: 140, ideal: 240)
            TableColumn(L("large.col.folder"), value: \.folder) { file in
                Text(file.folder).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
            }
            .width(min: 90, ideal: 200)
            TableColumn(L("large.col.kind"), value: \.kindTitle) { file in
                Text(file.kindTitle).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .width(min: 60, ideal: 90)
            TableColumn(L("large.col.lastUsed"), value: \.lastUsedSort) { file in
                if let d = file.lastUsed {
                    Text(d, format: .dateTime.day().month(.abbreviated).year())
                        .foregroundStyle(file.isOld ? Theme.gold : Theme.muted).lineLimit(1)
                } else {
                    Text("—").foregroundStyle(Theme.muted)
                }
            }
            .width(min: 80, ideal: 110)
            TableColumn(L("large.col.size"), value: \.size) { file in
                SizeText(bytes: file.size, font: .system(size: 12.5, weight: .semibold, design: .monospaced))
            }
            .width(min: 70, ideal: 90)
        } rows: {
            ForEach(model.visible) { file in
                TableRow(file).itemProvider { NSItemProvider(contentsOf: file.url) }
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .contextMenu(forSelectionType: LargeFile.ID.self) { ids in
            if !ids.isEmpty {
                Button(L("common.revealInFinder")) { SpaceActions.reveal(urls(ids)) }
                Button(L("large.quickLook")) { preview(ids) }
                Button(L("large.copyPath")) { SpaceActions.copyPath(urls(ids)) }
                Divider()
                Button(L("large.moveToTrashMenu")) { model.selection = ids; confirming = true }
            }
        } primaryAction: { ids in
            SpaceActions.reveal(urls(ids))
        }
        .quickLookPreview($previewURL, in: previewURLs)
        .onKeyPress(.space) {
            guard !model.selection.isEmpty else { return .ignored }
            preview(model.selection)
            return .handled
        }
        .onDeleteCommand { if !model.selection.isEmpty { confirming = true } }
    }

    /// URLs in on-screen order.
    private func urls(_ ids: Set<URL>) -> [URL] {
        model.visible.map(\.url).filter { ids.contains($0) }
    }

    private func preview(_ ids: Set<URL>) {
        let list = urls(ids)
        guard let first = list.first else { return }
        previewURLs = list
        previewURL = first
    }

    // MARK: Filters

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { searchField; thresholdPicker.fixedSize() }
                VStack(alignment: .leading, spacing: 8) { searchField; thresholdPicker }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { chips; Spacer(minLength: 8); olderToggle }
                VStack(alignment: .leading, spacing: 8) { chips; olderToggle }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).font(.system(size: 12))
            TextField(L("large.search"), text: $model.search).textFieldStyle(.plain).font(.system(size: 13))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minWidth: 160)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
    }

    private var chips: some View {
        SpaceFlowLayout(spacing: 8) {
            ForEach(LargeFileKind.allCases, id: \.self) { kind in chip(kind) }
        }
    }

    private var olderToggle: some View {
        Toggle(L("large.older"), isOn: $model.olderThanYear)
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
    }

    private func chip(_ kind: LargeFileKind) -> some View {
        let on = model.kindFilter.contains(kind)
        return Button {
            if on { model.kindFilter.remove(kind) } else { model.kindFilter.insert(kind) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: kind.icon).font(.system(size: 10.5))
                Text(kind.title).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(on ? Color.white : Theme.muted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(on ? Theme.purple : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Theme.purple : Theme.line2, lineWidth: 1))
            .contentShape(Capsule())
            .animation(.mcOut(0.16), value: on)
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: Action bar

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
                if !model.selection.isEmpty {
                    SecondaryButton(title: L("large.clearSelection")) { model.clearSelection() }
                }
                SecondaryButton(title: L("common.rescan"), icon: "arrow.clockwise",
                                isDisabled: model.phase == .scanning) { model.startScan() }
                PrimaryButton(title: L("large.moveToTrash"), icon: "trash", style: .gradient,
                              isDisabled: model.selection.isEmpty) { confirming = true }
            }
            HStack(spacing: 10) {
                selectedLabel
                Spacer(minLength: 8)
                if !model.selection.isEmpty {
                    SpaceIconButton(symbol: "xmark.circle", help: L("large.clearSelection")) { model.clearSelection() }
                }
                SpaceIconButton(symbol: "arrow.clockwise", help: L("common.rescan"),
                                isDisabled: model.phase == .scanning) { model.startScan() }
                SpaceIconButton(symbol: "trash", help: L("large.moveToTrash"), prominent: true,
                                isDisabled: model.selection.isEmpty) { confirming = true }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
