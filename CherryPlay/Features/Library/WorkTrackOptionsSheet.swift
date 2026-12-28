import SwiftUI
import SwiftData

/// 音轨操作固定在半弹窗中，完整名称可滚动阅读。
struct WorkTrackOptionsSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    let track: PresentedTrack
    let presentation: WorkPresentation?
    var onSaved: () -> Void = {}
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var choosingPlaylist = false
    @State private var editingMetadata = false
    @State private var error: String?
    @State private var contentHeight: CGFloat = 200

    private var record: Track? { work.tracks.first { $0.id == track.id && !$0.isDeleted } }
    private var canAdd: Bool { record.map { WorkVisibility.allows($0) } ?? false }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                    Text(track.title).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, adaptive.visual(12))
                        .background(PlayerSheetBackground.rowFill(for: theme),
                                    in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                    VStack(spacing: 0) {
                        Button { editingMetadata = true } label: {
                            option("编辑曲目信息", symbol: "pencil")
                        }.disabled(record == nil || presentation == nil)
                        optionDivider
                        Button(action: addLater) {
                            option(record?.laterPosition == nil ? "添加到稍后再听" : "已在稍后再听中",
                                   symbol: record?.laterPosition == nil ? "bookmark" : "checkmark")
                        }.disabled(!canAdd || record?.laterPosition != nil || presentation == nil)
                        optionDivider
                        Button { choosingPlaylist = true } label: {
                            option("添加到音轨收藏夹", symbol: "music.note.list")
                        }.disabled(!canAdd)
                    }
                        .background(PlayerSheetBackground.rowFill(for: theme),
                                    in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                }
                .padding(.horizontal, adaptive.pageInset)
                .padding(.vertical, 12)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        contentHeight = ceil(height)
                    }
            }
                .modifier(PlayerSheetBackground())
                .foregroundStyle(theme.palette.primaryText)
                .styledNavigationTitle("音轨选项")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            PageActionSymbol(symbol: "xmark")
                        }.accessibilityLabel("关闭音轨选项")
                    }
                }
                .sheet(isPresented: $editingMetadata) {
                    if let record, let presentation {
                        let key = (try? WorkFiles.url(for: work.mediaDirectory))?
                            .appendingPathComponent(record.relativePath).path.precomposedStringWithCanonicalMapping
                        TrackMetadataEditor(record: record, presented: track,
                            originalTags: key.flatMap { presentation.overview.trackTags[$0] } ?? []) {
                                onSaved(); dismiss()
                            }
                    }
                }
                .sheet(isPresented: $choosingPlaylist) {
                    if let record {
                        WorkTracksDestinationPicker(tracks: [record]) { dismiss() }
                    }
                }
                .alert("未能完成操作", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }.tint(theme.palette.accent).buttonStyle(.plain)
            .presentationDetents([.height(max(220, contentHeight + 56))])
    }

    private var optionDivider: some View {
        Rectangle().fill(theme.palette.border).frame(height: 1)
            .padding(.horizontal, adaptive.visual(12))
    }

    private func option(_ title: String, symbol: String) -> some View {
        HStack(spacing: adaptive.visual(12)) {
            Image(systemName: symbol).frame(width: 24).accessibilityHidden(true)
            Text(title).font(.subheadline)
            Spacer(minLength: 0)
        }
        .frame(minHeight: AppLayout.interactionHeight)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func addLater() {
        guard canAdd, let presentation,
              let item = PlaybackQueueItem.items(for: work, presentation: presentation).first(where: { $0.id == track.id }) else {
            error = "音轨暂不可用，请返回作品重新选择。"
            return
        }
        if player.enqueueLater(item) { dismiss() }
        else { error = player.error ?? "这条音轨暂时不能加入稍后再听。" }
    }
}
