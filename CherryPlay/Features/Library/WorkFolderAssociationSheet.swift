import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct WorkFolderAssociationSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    var onSaved: () -> Void = {}
    var compactHeight: Binding<CGFloat>? = nil
    var providedSource: URL? = nil
    var rematching: LibraryInventoryScan.MissingFile? = nil
    var requiresScannedCandidate = false
    var allowsExistingTracks = false
    var preservesArchivedArtwork = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @State private var picking = false
    @State private var preview: WorkFolderAssociation.Preview?
    @State private var checked: WorkFolderAssociation.Checked?
    @State private var choices: [UUID: String] = [:]
    @State private var fileSearch = ""
    @State private var confirmed = false
    @State private var busy = false
    @State private var saved = false
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @ScaledMetric(relativeTo: .callout) private var bodyScale: CGFloat = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                if rematching == nil {
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        Text("请选择这部故事所在的文件夹。确认后会关联其中的音频和视频，原文件保留在原处。")
                            .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { picking = true } label: {
                            Text(preview == nil ? "选择文件夹" : "重新选择文件夹")
                                .frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight)
                                .background(PlayerSheetBackground.rowFill(for: theme),
                                            in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || saved)
                    }
                }
                if busy { ProgressView(rematching == nil ? "正在读取媒体文件…" : "正在核对对应关系…") }
                if let error { Text(error).font(.footnote).foregroundStyle(theme.palette.secondaryText) }
                if let rematching, let preview, let row = preview.rows.first {
                    rematchContent(row: row, paths: preview.audio, selected: choices[rematching.id])
                } else if let preview {
                    if preview.audio.isEmpty {
                        Text("所选文件夹里没有找到支持的音频或视频。")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    } else {
                        Text("\(preview.source.lastPathComponent) · 已识别 \(preview.audio.count) 个媒体文件")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(adaptive.visual(20))
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if let compactHeight { compactHeight.wrappedValue = ceil(height) + 64 }
            }
            .playbackContentPadding()
        }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle(rematching == nil ? "重新关联文件夹" : "匹配文件").navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { operation?.cancel(); dismiss() } label: {
                        PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                    }.accessibilityLabel("返回")
                }
                if rematching != nil || canSave {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            operation = Task {
                                await check()
                                await save()
                            }
                        } label: {
                            PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                        }.disabled(busy || saved || !canSave).accessibilityLabel(rematching == nil ? "确认关联文件夹" : "保存对应")
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): operation = Task { await read(url) }
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
                }
            }
            .task { if let providedSource { await read(providedSource) } }
            .onChange(of: confirmed) { _, _ in checked = nil }
            .onDisappear { operation?.cancel() }
    }

    private func rematchContent(row: WorkFolderAssociation.Row, paths: [String], selected: String?) -> some View {
        let visible = fileSearch.isEmpty ? paths : paths.filter { $0.localizedCaseInsensitiveContains(fileSearch) }
        return VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            rematchCard(allowsExistingTracks ? "保留记录的原曲目" : "缺失音轨") {
                Text(row.title).font(.system(size: adaptive.text(16, minimum: 15, dynamicScale: bodyScale)))
                if let path = row.currentPath {
                    Text(path).font(.body).foregroundStyle(theme.palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            rematchCard("选择音频或视频") {
                if paths.count > 8 {
                    TextField("查找文件", text: $fileSearch).textFieldStyle(.roundedBorder)
                }
                if visible.isEmpty {
                    Text(paths.isEmpty ? "没有可匹配的音频或视频" : "没有找到文件")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible, id: \.self) { path in
                        Button { set(path, for: row.id) } label: {
                            HStack(spacing: adaptive.visual(8)) {
                                Text(path).font(.body).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                if selected == path { Image(systemName: "checkmark").foregroundStyle(theme.palette.accent) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected == path ? .isSelected : [])
                        if path != visible.last { Divider() }
                    }
                }
            }.disabled(busy || saved)
            if selected?.isEmpty == false {
                Toggle("确认将所选文件接到原曲目，并合并已有收听记录", isOn: $confirmed).font(.subheadline)
                    .padding(adaptive.visual(20)).background { HomeSettingsCardSurface(radius: adaptive.visual(12)) }
                    .disabled(busy || saved)
            }
        }
    }

    private func rematchCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20))
            .background { HomeSettingsCardSurface(radius: adaptive.visual(12)) }
    }

    private var canSave: Bool {
        guard let rematching else { return preview?.audio.isEmpty == false }
        return confirmed && !choices[rematching.id, default: ""].isEmpty
    }
    private func set(_ path: String, for id: UUID) { choices[id] = path; checked = nil; confirmed = false }
    private func read(_ url: URL) async {
        guard !busy else { return }; busy = true; error = nil; checked = nil; confirmed = false
        defer { busy = false }
        do {
            let input = try WorkFolderAssociation.input(work, context: context)
            let target = rematching
            let constrained = requiresScannedCandidate
            let allowsExisting = allowsExistingTracks
            let task = Task.detached(priority: .utility) {
                try WorkFolderAssociation.read(source: url, input: input, rematching: target, requiresScannedCandidate: constrained, allowsExistingTracks: allowsExisting)
            }
            let value = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation()
            try WorkFolderAssociation.checkOwnership(value, context: context)
            preview = value
            if let rematching { choices = [rematching.id: value.rows.first?.suggested ?? ""] }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription; preview = nil }
    }
    private func check() async {
        guard !busy, let preview else { return }; busy = true; error = nil
        defer { busy = false }
        let chosen = choices, accepted = confirmed
        checked = nil
        let task = Task.detached(priority: .utility) {
            if !preview.rematchingTrack { return try await WorkFolderAssociation.checkFolder(preview) }
            return try await WorkFolderAssociation.check(preview, choices: chosen, confirmed: accepted)
        }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation(); checked = result
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
    private func save() async {
        guard !busy, let checked else { return }; busy = true; error = nil
        defer { busy = false }
        do {
            let candidate = checked.files.first.flatMap { checked.preview.scannedCandidates[$0.sourcePath] }
            error = try await WorkFolderAssociation.apply(checked, work: work, context: context,
                                                          preservesArchivedArtwork: preservesArchivedArtwork) {
                if rematching == nil || player.currentTrack?.id == rematching?.id || player.currentTrack?.id == candidate {
                    try player.releaseMedia(for: work.id, message: "文件关联已更新，请重新播放")
                }
            }
            if let candidate { player.removeDeletedTrackFromQueue(candidate) }
            saved = true; self.checked = nil; onSaved()
            if error == nil { dismiss() }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription; self.checked = nil }
    }
}

struct WorkFolderSelectionSheet: View {
    let work: Work
    let onSaved: () -> Void
    @State private var height: CGFloat = 200

    var body: some View {
        LibraryNavigationStack {
            WorkFolderAssociationSheet(work: work, onSaved: onSaved, compactHeight: $height)
        }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }
}
