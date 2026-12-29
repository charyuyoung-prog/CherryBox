import SwiftUI
import SwiftData
import QuickLook
import UIKit

struct WorkDetailView: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(WorkNamePrivacy.key) private var hidesWorkNames = false
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    let work: Work
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryNavigation.self) private var navigation
    @State private var createdRole: PickEntry?
    @State private var relatedPeople = PreparedPeople()
    @State private var seriesRevision = 0
    @State private var castCredits = ObservedPreparation([WorkSupportingCast.Credit]())
    @Environment(PlaybackStore.self) private var player
    @Environment(\.showPlayer) private var showPlayer
    @Environment(\.appTheme) private var theme
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @State private var content: WorkPresentation?
    @State private var loadError: String?
    // 同一详情页只由一个 sheet 呈现管理页面，菜单不再充当呈现控制器。
    @State private var destination: DetailDestination?
    private enum DetailDestination: Identifiable {
        case openList, rescan, manualListening, associateFolder, panel(WorkDetailPanel), files, order, addToList, documents, playlist, track(PresentedTrack)
        var id: String {
            switch self {
            case .openList: "openList"
            case .rescan: "rescan"
            case .manualListening: "manualListening"
            case .associateFolder: "associateFolder"
            case .panel(let panel): "panel:" + panel.id
            case .files: "files"
            case .order: "order"
            case .addToList: "addToList"
            case .documents: "documents"
            case .playlist: "playlist"
            case .track(let track): "track:" + track.id.uuidString
            }
        }
    }
    @State private var section = DetailSection.audio
    private enum DetailSection: String, CaseIterable { case audio = "音频", documents = "文档", related = "相关" }
    @State private var actionError: String?
    @State private var showingDetailMenu = false
    @State private var pendingDetailMenuAction: DetailMenuAction?
    private enum DetailMenuAction {
        case open(DetailDestination), toggleVisibility, confirmTrash
    }
    @AppStorage("work.documents.sortByName") private var sortsDocumentsByName = false
    @State private var documentFilter = "全部"
    @State private var showingDocumentFilter = false
    @State private var showingAudioOptions = false
    @State private var confirmsTrash = false
    @State private var trashAfterMerge = false
    @ScaledMetric(relativeTo: .subheadline) private var itemTitleSize: CGFloat = 13
    @State private var refresh = 0
    @State private var syncingFiles = false
    @AppStorage("detail.groupTracks") private var groupTracks = true
    @AppStorage("detail.showContentElements") private var showContentElements = true

    private struct PresentationRequest: Equatable {
        let revision: UInt64
        let online: Bool
        let source: Data?
        let directory: String
        let archive: Data?
        let fileCount: Int
        let refresh: Int
        let excluded: Data?
        let onlineExcluded: Data?
    }
    private var presentationRequest: PresentationRequest {
        PresentationRequest(revision: MediaContentChanges.shared.version(for: work.id).presentation,
                            online: work.usesOpenList, source: work.openListSource, directory: work.mediaDirectory,
                            archive: work.overviewArchive, fileCount: work.fileCount, refresh: refresh,
                            excluded: work.excludedAudioPaths, onlineExcluded: work.openListExcludedPaths)
    }

    var body: some View {
        ZStack {
            AppAtmosphere()
            if let content {
                let documents = section == .documents ? visibleDocuments(in: content) : []
                ScrollView {
                    VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                        hero(content)
                        VStack(alignment: .leading, spacing: section == .related ? 16 : 6) {
                            audioControls(documentCount: documents.count)
                            detailContent(content, documents: documents)
                        }
                    }
                    .padding(.horizontal, adaptive.visual(20)).padding(.bottom, adaptive.visual(24)).playbackContentPadding()
                    .frame(maxWidth: 750).frame(maxWidth: .infinity)
                }
                .prepareObserved(castCredits, input: HomeGreetingCatalog.Snapshot(work)) { [work, overview = content.overview] in
                    WorkSupportingCast.storyCredits(for: work, overview: overview)
                }
            } else if let loadError {
                ContentUnavailableView("未能读取作品", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else { ProgressView("正在整理作品…") }
        }
        .foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("Story", serif: true)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                detailMenu
            }
        }
        .task(id: presentationRequest) {
            let trace = PerformanceTrace.begin(.workDetailLoad)
            defer { trace.end() }
            loadError = nil
            do {
                let loaded = try await TrackStore.loadPresentation(for: work, context: modelContext)
                guard !Task.isCancelled else { return }
                content = loaded
            } catch is CancellationError { }
            catch { loadError = error.localizedDescription }
        }
        .sheet(item: $destination, onDismiss: {
            if trashAfterMerge {
                trashAfterMerge = false
                trashStory()
            }
            if let createdRole { navigation.openPerson(createdRole); self.createdRole = nil }
        }) { destination in
            destinationView(destination)
        }
        .alert("移入故事回收站？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) { }
            Button("移入故事回收站", role: .destructive) { trashStory() }
        } message: {
            Text("作品会从日常列表和统计中暂时移除，文件与记录保留。30 天内可从「设定 → 回收站」恢复。")
        }
        .alert("未能完成操作", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
        .onChange(of: work.tracks.count) { refresh += 1 }
        .onChange(of: section) { showingAudioOptions = false }
        .onChange(of: work.trashedAt) { if work.trashedAt != nil { dismiss() } }
    }

    private func trashStory() {
        guard let content else { return }
        do {
            try player.releaseMedia(for: work.id, message: "作品已移入回收站")
            try WorkTrashStore.move(work, overview: content.overview, in: modelContext)
            player.applyVisibility()
        } catch { actionError = error.localizedDescription }
    }

    @ViewBuilder private func destinationView(_ destination: DetailDestination) -> some View {
            switch destination {
            case .openList:
                LibraryNavigationStack {
                    if let connection = try? OpenListConnectionStore.load() {
                        OpenListBrowserView(connection: connection, path: Array((OpenListSource.read(work.openListSource)?.folder ?? []).dropLast()), targetWork: work,
                            onAssociated: { _ in self.destination = nil; refresh += 1 }, selectedFolder: OpenListSource.read(work.openListSource)?.folder,
                            opensAtSavedParent: true)
                    } else { OpenListConnectionView(targetWork: work) { _ in self.destination = nil; refresh += 1 } }
                }
            case .rescan:
                LibraryNavigationStack {
                    LibraryInventoryView(targetWork: work, presentedAsSheet: true)
                }
            case .manualListening:
                WorkManualListeningSheet(work: work)
                    .presentationDetents([.medium, .large])
            case .associateFolder:
                WorkFolderSelectionSheet(work: work) { refresh += 1 }
            case .panel(let panel):
                if let content {
                    WorkDetailSheet(work: work, panel: panel, overview: content.overview,
                                    onRoleCreated: { createdRole = $0 }, onTrashAfterMerge: { trashAfterMerge = true },
                                    onSeriesSaved: { seriesRevision += 1 })
                        .presentationDetents(panel == .information ? [.medium, .large] : [.large])
                }
            case .files:
                WorkResourcesSheet(work: work) { refresh += 1 }
            case .order:
                if let content {
                    WorkTrackOrderEditor(work: work, content: content, grouped: groupTracks) { ids in
                        self.content = content.applyingOrder(ids)
                        refresh += 1
                    }
                }
            case .addToList: WorkAddToListSheet(work: work)
            case .documents:
                if let content { WorkDocumentEditor(work: work, presentation: content) { refresh += 1 } }
            case .playlist:
                WorkAudioPicker(work: work) { refresh += 1 }
            case .track(let track):
                WorkTrackOptionsSheet(work: work, track: track, presentation: content) { refresh += 1 }
                    .presentationDragIndicator(.visible)
            }
    }

    private var detailMenu: some View {
        Button {
            showingDetailMenu = true
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }
        .buttonStyle(.plain).accessibilityLabel("作品详情菜单").disabled(content == nil)
        .popover(isPresented: $showingDetailMenu, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
            CompactOptionPopover(rowCount: 6, dividerCount: 1, width: 180) {
                CompactOptionRow(title: "作品资料", symbol: "info.circle") { chooseDetailMenuAction(.open(.panel(.information))) }
                CompactOptionRow(title: "添加到收藏夹", symbol: "folder.badge.plus") { chooseDetailMenuAction(.open(.addToList)) }
                CompactOptionDivider()
                CompactOptionRow(title: "资料编辑", symbol: "pencil") { chooseDetailMenuAction(.open(.panel(.management))) }
                CompactOptionRow(title: "资源管理", symbol: "folder") { chooseDetailMenuAction(.open(.files)) }
                CompactOptionRow(title: work.isHidden ? "取消隐藏" : "隐藏作品", symbol: work.isHidden ? "eye" : "eye.slash") {
                    chooseDetailMenuAction(.toggleVisibility)
                }
                CompactOptionRow(title: "移入回收站", symbol: "trash") {
                    chooseDetailMenuAction(.confirmTrash)
                }.foregroundStyle(.red)
            }
            .onDisappear(perform: runDetailMenuAction)
        }
    }

    private func chooseDetailMenuAction(_ action: DetailMenuAction) {
        pendingDetailMenuAction = action
        showingDetailMenu = false
    }

    private func runDetailMenuAction() {
        guard !showingDetailMenu, let action = pendingDetailMenuAction else { return }
        pendingDetailMenuAction = nil
        switch action {
        case .open(let target):
            destination = target
        case .toggleVisibility:
            do {
                try LibraryStore.setHidden(!work.isHidden, for: work, in: modelContext)
                player.applyVisibility()
            } catch { actionError = error.localizedDescription }
        case .confirmTrash:
            confirmsTrash = true
        }
    }

    @ViewBuilder private func detailContent(_ content: WorkPresentation, documents: [URL]) -> some View {
        switch section {
        case .audio: audio(WorkVisibility.presentation(content, for: work, availableOnly: true))
        case .documents: WorkDocumentRows(documents: documents, filter: documentFilter, titleSize: itemTitleSize, sortsByName: sortsDocumentsByName)
        case .related:
            WorkDetailPeople(work: work, overview: content.overview, preparedPeople: relatedPeople,
                             seriesRevision: seriesRevision, onSeriesSaved: { seriesRevision += 1 })
        }
    }

    private var detailCategories: some View {
        DetailCategoryBar(options: DetailSection.allCases, selection: $section) { $0.rawValue }
    }

    private func hero(_ content: WorkPresentation) -> some View {
        let credits = castCredits.value
        let circles = LibraryWorkInfo.circleNames(in: content.overview)
        let cvColor = (theme == .day ? PickTagColor.rose : .lavender).ink(for: theme)
        let circleColor = PickTagColor.blue.ink(for: theme)
        return WorkDetailExpandableHeader(isExpanded: Binding(
            get: { navigation.storyHeaderIsExpanded(work.id) },
            set: { navigation.setStoryHeaderExpanded($0, for: work.id) }
        )) {
            Button { destination = .panel(.information) } label: {
                LocalArtwork(url: content.overview.cover)
                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开作品资料")
            // 自定义题头布局按封面、标题、CV、社团定位，隐藏标题时保留该位置。
            VStack(spacing: 0) {
                if !hidesWorkNames {
                    WorkDetailTitle(text: work.presentedTitle(showCode: showWorkCodes), fontSize: 16,
                                    fitsHeaderHeight: true).clipped()
                }
            }
            WorkDetailMetadataTags(title: "CV", values: credits.map(\.name), color: cvColor,
                                   supportingValues: Set(credits.filter(\.supporting).map(\.name)),
                                   fitsHeaderHeight: true).clipped()
            WorkDetailMetadataTags(title: "社团", values: circles, color: circleColor, fitsHeaderHeight: true).clipped()
            if content.missingTrackCount > 0 {
                Text("\(content.missingTrackCount) 轨媒体缺失")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .appGlass()
    }

    @ViewBuilder private func audio(_ content: WorkPresentation) -> some View {
        if content.groups.isEmpty {
            WorkDetailCard(title: "音频", contentSpacing: 6, inset: 12) {
                Text(work.audioCount == 0 ? "暂无音频" : "暂无显示的音频").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
            }
        } else if groupTracks {
            VStack(spacing: adaptive.visual(12)) {
                ForEach(content.groups) { group in
                    WorkDetailCard(title: group.path.isEmpty ? "音频" : group.title, contentSpacing: 6, inset: 12) { tracks(group.tracks) }
                }
            }
        } else { WorkDetailCard(title: "音频", contentSpacing: 6, inset: 12) { tracks(orderedTracks(content)) } }
    }

    private func tracks(_ tracks: [PresentedTrack]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(tracks) { track in
                HStack(alignment: .top, spacing: adaptive.visual(4)) {
                    Button { play(track) } label: {
                        Image(systemName: player.preparingTrackID == track.id ? "hourglass" : player.currentTrack?.id == track.id && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: adaptive.symbol(14))).frame(width: 44, height: 44)
                    }.buttonStyle(.plain).disabled(work.isHidden)
                        .padding(.horizontal, adaptive.visual(-6))
                        .accessibilityLabel("播放或暂停：\(track.title)")
                    trackRow(track)
                    Button { destination = .track(track) } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 44, height: 44)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 4)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .padding(.horizontal, -4)
                        .accessibilityLabel("音轨选项：\(track.title)")
                }
                if track.id != tracks.last?.id { Divider().overlay(theme.palette.border.opacity(0.4)) }
            }
        }
    }

    private func play(_ track: PresentedTrack) {
        if player.currentTrack?.id == track.id { player.togglePlayback(); return }
        guard let record = work.tracks.first(where: { $0.id == track.id }), let content else { return }
        _ = player.play(track: record, cover: content.overview.cover, subtitle: track.subtitle,
                        queue: PlaybackQueueItem.items(for: work, presentation: content))
    }

    private func trackRow(_ track: PresentedTrack) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            Text(track.title).font(.system(size: itemTitleSize, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: adaptive.visual(6)) {
                if !track.isAvailable { Text("媒体缺失") }
                Text((track.relativePath as NSString).pathExtension.uppercased())
                Image(systemName: !track.hasSubtitle ? "captions.bubble" : "captions.bubble.fill")
                    .foregroundStyle(!track.hasSubtitle ? Color.red.opacity(theme == .day ? 0.7 : 0.9) : theme.subtitleGreen)
                    .accessibilityLabel(!track.hasSubtitle ? "无字幕" : "有字幕")
                Text(track.duration.map(WorkPresentation.timeLabel) ?? "—").monospacedDigit()
                ListeningProgressView(tracks: work.tracks.filter { $0.id == track.id })
            }.font(.caption2).foregroundStyle(theme.palette.secondaryText)
            if showContentElements && !track.tags.isEmpty {
                TrackContentElementsLabel(text: track.tags.joined(separator: "／"))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, adaptive.visual(10))
    }

    /// 只在可见、已加入清单且媒体存在的音轨中选择；失效记录回退到首轨。
    private var audioStart: (track: PresentedTrack, resumes: Bool)? {
        guard let content else { return nil }
        return WorkQuickListening.start(in: content, for: work, resume: resumePlayback)
    }

    private var sourceMenu: some View {
                Menu {
                    Button { changeSource(false) } label: { Label("本地", systemImage: work.usesOpenList ? "internaldrive" : "checkmark") }
                    if work.openListSource != nil {
                        Button { changeSource(true) } label: { Label("OpenList", systemImage: work.usesOpenList ? "checkmark" : "network") }
                    }
                    if work.openListSource == nil {
                        Button("关联在线目录", systemImage: "link") { destination = .openList }
                    }
                } label: {
                    if let content { audioSummary(content) }
                }.accessibilityIdentifier("work.audio.source")

    }

    private func audioControls(documentCount: Int) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            detailCategories
            if section == .audio, content != nil {
                RosterControlsRow {
                    sourceMenu
                } tools: {
                    audioTools
                }
                if showingAudioOptions { audioOptions }
            } else if section == .documents {
                RosterControlsRow {
                    Button { sortsDocumentsByName.toggle() } label: {
                        Text("\(documentCount) 个文档 · \(sortsDocumentsByName ? "按文件名" : "按文件类型")")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText).modifier(RosterSummaryFrame())
                    }
                    .accessibilityHint("切换文档排序")
                } tools: {
                    HStack(spacing: 0) {
                        Button { showingDocumentFilter = true } label: {
                            RosterToolIcon(symbol: "line.3.horizontal.decrease", subdued: true)
                        }.accessibilityLabel("筛选文档类型")
                            .popover(isPresented: $showingDocumentFilter) {
                                CompactOptionPopover(rowCount: 4, width: 148) {
                                    ForEach(["全部", "图片", "PDF", "TXT"], id: \.self) { kind in
                                        CompactOptionRow(title: kind, selected: documentFilter == kind) {
                                            documentFilter = kind; showingDocumentFilter = false
                                        }
                                    }
                                }
                            }
                        syncFilesButton
                        Button { destination = .documents } label: { RosterToolIcon(symbol: "pencil", subdued: true) }.accessibilityLabel("编辑文档清单")
                    }
                }.buttonStyle(.plain)
            }
        }.tint(theme.palette.accent)
    }

    private func audioSummary(_ content: WorkPresentation) -> some View {
        let visible = WorkVisibility.presentation(content, for: work, availableOnly: true)
        let durations = visible.groups.flatMap(\.tracks).compactMap(\.duration).filter { $0.isFinite && $0 >= 0 }
        let totalSeconds = durations.reduce(0, +)
        let incomplete = durations.count < visible.trackCount
        let canShowTotal = !durations.isEmpty && totalSeconds < Double(Int.max)
        let total = canShowTotal ? " · " + WorkPresentation.timeLabel(totalSeconds) + (incomplete ? "+" : "") : ""
        return HStack(spacing: adaptive.visual(6)) {
            Text("\(work.usesOpenList ? "OpenList" : "本地") · \(visible.trackCount) 轨\(total)")
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }.font(.caption).foregroundStyle(theme.palette.secondaryText)
            .modifier(RosterSummaryFrame())
    }

    private var audioTools: some View {
        HStack(spacing: 0) {
            let start = audioStart
            Button {
                guard let start else { return }
                play(start.track)
            } label: { RosterToolIcon(symbol: "play.fill", subdued: true) }
                .disabled(start == nil)
                .accessibilityLabel(start?.resumes == true ? "继续收听" : "从第一首开始播放")
            TrackContentElementsButton(isOn: $showContentElements)
            syncFilesButton
            Button { showingAudioOptions.toggle() } label: {
                RosterToolIcon(symbol: showingAudioOptions ? "minus" : "plus", active: showingAudioOptions, subdued: true)
            }
                .accessibilityLabel("音轨与显示选项")
                .accessibilityValue(showingAudioOptions ? "已展开" : "已收起")
        }.buttonStyle(.plain)
    }

    private var syncFilesButton: some View {
        Button { Task { await syncCurrentFiles() } } label: {
            if syncingFiles {
                ProgressView().controlSize(.small).frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
            } else {
                RosterToolIcon(symbol: "arrow.clockwise", subdued: true)
            }
        }.accessibilityLabel("同步最新文件").disabled(syncingFiles)
    }

    private var audioOptions: some View {
        VStack(spacing: 0) {
            CompactOptionRow(title: "编辑清单与顺序", symbol: "pencil") { openAudioOption(.order) }
            CompactOptionRow(title: "添加到音轨收藏夹", symbol: "music.note.list") { openAudioOption(.playlist) }
                .disabled(content?.trackCount == 0 || work.isHidden)
            CompactOptionDivider()
            CompactOptionRow(title: "匹配历史记录", symbol: "arrow.triangle.2.circlepath") { openAudioOption(.rescan) }
            CompactOptionRow(title: "补录收听时长", symbol: "clock") { openAudioOption(.manualListening) }
            CompactOptionRow(title: "重新关联文件夹", symbol: "folder.badge.plus") {
                openAudioOption(work.usesOpenList ? .openList : .associateFolder)
            }
        }
        .padding(adaptive.visual(6))
        .font(.subheadline)
        .buttonStyle(.plain)
        .appGlass()
    }

    @MainActor private func syncCurrentFiles() async {
        guard !syncingFiles else { return }
        syncingFiles = true
        defer { syncingFiles = false }
        do {
            let result = if work.usesOpenList {
                try await OpenListAssociation.scanInventory(work, mode: .all, context: modelContext)
            } else {
                try await LibraryInventoryScan.update(work, mode: .all, context: modelContext,
                                                      requiringLocalSelection: true, separatesRecords: true,
                                                      refreshesSourceMetadata: true)
            }
            refresh += 1
            if let message = result.message { actionError = message }
        } catch is CancellationError { }
        catch { actionError = error.localizedDescription }
    }

    private func openAudioOption(_ option: DetailDestination) {
        showingAudioOptions = false
        destination = option
    }

    private func changeSource(_ remote: Bool) {
        do { try OpenListAssociation.select(openList: remote, for: work, context: modelContext); refresh += 1 }
        catch { actionError = error.localizedDescription }
    }

    private func orderedTracks(_ content: WorkPresentation) -> [PresentedTrack] {
        WorkQuickListening.orderedTracks(content, for: work)
    }

    private func visibleDocuments(in content: WorkPresentation) -> [URL] {
        WorkDocumentOrganization.read(work.documentOrganization)
            .visible(content.documents, root: work.mediaDirectory, archived: content.archivedDocumentPaths)
            .filter { documentFilter == "全部" || WorkDocumentOrganization.kind($0) == documentFilter }
    }
}

private struct WorkDocumentRows: View {
    let documents: [URL]
    let filter: String
    let titleSize: CGFloat
    let sortsByName: Bool
    @Environment(\.appTheme) private var theme
    @State private var previewDocument: URL?
    @State private var previewDocuments: [URL] = []
    private struct TextReaderRequest: Identifiable {
        let id: URL
        let documents: [URL]
    }
    @State private var textReader: TextReaderRequest?

    var body: some View {
        VStack(spacing: 20) {
            if documents.isEmpty {
                WorkDetailCard(title: nil, contentSpacing: 6, inset: 12) {
                    Text("暂无\(filter == "全部" ? "文档" : filter)")
                        .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                }
            } else if sortsByName {
                let sorted = documents.sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                group(sorted, title: nil)
            } else {
                let groups = Dictionary(grouping: documents, by: WorkDocumentOrganization.kind)
                ForEach(["图片", "PDF", "TXT"], id: \.self) { kind in
                    if let files = groups[kind] { group(files, title: kind) }
                }
            }
        }
        .quickLookPreview($previewDocument, in: previewDocuments)
        .sheet(item: $textReader) { request in
            WorkTextDocumentReader(documents: request.documents, initial: request.id)
        }
    }

    private func group(_ files: [URL], title: String?) -> some View {
        WorkDetailCard(title: title, contentSpacing: 6, inset: 12) {
            LazyVStack(spacing: 0) {
                ForEach(files, id: \.self) { url in
                    let kind = WorkDocumentOrganization.kind(url)
                    Button {
                        if kind == "TXT" {
                            textReader = TextReaderRequest(id: url, documents: files.filter {
                                WorkDocumentOrganization.kind($0) == "TXT"
                            })
                        } else {
                            previewDocuments = files.filter { WorkDocumentOrganization.kind($0) != "TXT" }
                            previewDocument = url
                        }
                    } label: {
                        WorkDetailFileRow(title: url.lastPathComponent, subtitle: kind,
                                          icon: kind == "PDF" ? "doc.richtext" : "doc.text",
                                          thumbnail: kind == "图片" ? url : nil,
                                          trailingIcon: "chevron.right", titleSize: titleSize)
                    }.buttonStyle(.plain).accessibilityLabel(url.lastPathComponent)
                    if url != files.last { Divider().overlay(theme.palette.border.opacity(0.4)) }
                }
            }
        }
    }
}

private struct WorkTextDocumentReader: View {
    let documents: [URL]
    @State private var selection: URL
    @State private var showingFiles = false
    @AppStorage("work.documents.readerFontSize") private var fontSize = 18
    @Environment(\.dismiss) private var dismiss

    init(documents: [URL], initial: URL) {
        self.documents = documents
        _selection = State(initialValue: initial)
    }

    var body: some View {
        LibraryNavigationStack {
            TabView(selection: $selection) {
                ForEach(documents, id: \.self) { url in
                    WorkTextDocumentPage(url: url, fontSize: fontSize, isSelected: selection == url).tag(url)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background { AppAtmosphere() }
            .styledNavigationTitle(selection.lastPathComponent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { fontSize = max(16, fontSize - 2) } label: { Image(systemName: "textformat.size.smaller") }
                        .accessibilityLabel("缩小字号").disabled(fontSize <= 16)
                    Button { fontSize = min(24, fontSize + 2) } label: { Image(systemName: "textformat.size.larger") }
                        .accessibilityLabel("放大字号").disabled(fontSize >= 24)
                    Button { showingFiles = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel("文件列表")
                }
            }
            .sheet(isPresented: $showingFiles) {
                LibraryNavigationStack {
                    List(documents, id: \.self) { url in
                        Button {
                            selection = url
                            showingFiles = false
                        } label: {
                            HStack {
                                Text(url.lastPathComponent)
                                Spacer(minLength: 8)
                                if url == selection { Image(systemName: "checkmark") }
                            }
                        }
                        .accessibilityAddTraits(url == selection ? .isSelected : [])
                    }
                    .scrollContentBackground(.hidden)
                    .background { AppAtmosphere() }
                    .styledNavigationTitle("文件列表")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { showingFiles = false } }
                    }
                }
            }
        }
    }
}

struct WorkTextDocumentPage: View {
    let url: URL
    let fontSize: Int
    let isSelected: Bool
    @Environment(\.appTheme) private var theme
    @State private var text: String?
    @State private var failed = false

    var body: some View {
        Group {
            if let text {
                WorkSelectableText(text: text, fontSize: CGFloat(fontSize), color: UIColor(theme.palette.primaryText))
            } else if failed {
                ContentUnavailableView("未能读取文档", systemImage: "doc.text")
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isSelected) {
            guard isSelected, text == nil, !failed else { return }
            let worker = Task.detached(priority: .utility) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
                    return String(data: data, encoding: .utf16)
                }
                return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS)
            }
            let result = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            text = result
            failed = result == nil
        }
    }
}

private struct WorkSelectableText: UIViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let color: UIColor

    final class Coordinator {
        var text: String?
        var fontSize: CGFloat?
        var color: UIColor?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: false)
        view.layoutManager.allowsNonContiguousLayout = true
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        view.textContainer.lineFragmentPadding = 0
        view.alwaysBounceVertical = true
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        let textChanged = coordinator.text != text
        guard textChanged || coordinator.fontSize != fontSize || coordinator.color != color else { return }
        coordinator.text = text
        coordinator.fontSize = fontSize
        coordinator.color = color
        let font = UIFont.systemFont(ofSize: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let storage = view.textStorage
        storage.beginEditing()
        if textChanged { storage.mutableString.setString(text) }
        storage.setAttributes([.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
                              range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }
}

struct TrackContentElementsButton: View {
    @Binding var isOn: Bool
    var enlarged = false
    var hitWidth: CGFloat? = nil

    var body: some View {
        Button { isOn.toggle() } label: {
            RosterToolIcon(symbol: isOn ? "text.bubble.fill" : "text.bubble", active: isOn, subdued: true, enlarged: enlarged, hitWidth: hitWidth)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("内容要素")
        .accessibilityValue(isOn ? "显示" : "隐藏")
        .accessibilityHint("轻点切换内容要素显示")
    }
}

struct TrackContentElementsLabel: View {
    @Environment(\.appLayout) private var adaptive
    let text: String
    var dayFill: Color? = nil
    var nightInk: Color? = nil
    @Environment(\.appTheme) private var theme

    var body: some View {
        let defaultFill = theme.palette.accent.opacity(theme == .day ? 0.07 : 0.14)
        WorkDetailTitle(text: text, fontSize: 11, serif: false, secondary: true,
                        ink: theme == .night ? nightInk : nil)
            .padding(.horizontal, adaptive.visual(8)).padding(.vertical, adaptive.visual(4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((theme == .day ? dayFill : nil) ?? defaultFill,
                        in: RoundedRectangle(cornerRadius: adaptive.visual(6)))
    }
}
