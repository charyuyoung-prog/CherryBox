import SwiftUI
import SwiftData

private enum TrackCollectionPanel: String, Identifiable {
    case edit, tracks, members
    var id: Self { self }
}

struct TrackCollectionDetailView: View {
    @Environment(\.appLayout) private var adaptive
    let list: TrackCollection
    @AppStorage("collections.showTrackContentElements") private var showContentElements = true
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.appTheme) private var theme
    private var visibleItems: [TrackCollectionItem] {
        return list.visibleItems
    }
    @AppStorage("collections.trackMemberSort") private var memberSort: CollectionMemberSort = .listOrder
    @AppStorage("collections.trackMemberDescending") private var memberDescending = true
    @State private var randomSeed: UInt64 = .random(in: 0...UInt64.max)
    @State private var showingOptions = false
    @State private var pendingOptionsPanel: TrackCollectionPanel?
    @State private var panel: TrackCollectionPanel?
    @State private var contentElements: [UUID: String] = [:]
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var trackTitles: [UUID: String] = [:]
    private var covers: [UUID: URL] { information.compactMapValues(\.cover) }
    @State private var destinationTrack: Track?
    @State private var editingTrack: Track?
    @State private var editingItem: TrackCollectionItem?
    @State private var removesItem: TrackCollectionItem?
    @State private var confirmsRemove = false
    @State private var confirmsDelete = false
    @State private var message: String?
    @State private var expandedTracks: Set<UUID> = []
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryNavigation.self) private var navigation


    @State private var currentPage = 1
    private struct ContentRequest: Equatable {
        let trackID: UUID
        let workID: UUID
        let path: String
        let archive: Data?
        let revision: UInt64
    }

    private nonisolated struct TrackTitleInput: Equatable, Sendable {
        let id: UUID
        let workID: UUID
        let path: String
        let onlineFile: Data?
    }

    private nonisolated struct DisplayRequest: Equatable, Sendable {
        let works: [HomeGreetingCatalog.Snapshot]
        let tracks: [TrackTitleInput]
    }

    private var memberPage: BrowsePage<TrackCollectionItem> { BrowsePage(orderedItems, page: currentPage, size: itemsPerPage) }
    private var pageContent: some View {
        ScrollViewReader { proxy in
            memberContent
                .browsePageTransition(page: currentPage) { proxy.scrollTo("membersTop", anchor: .top) }
        }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: memberSort) { currentPage = 1 }
        .onChange(of: memberDescending) { currentPage = 1 }
        .onChange(of: randomSeed) { currentPage = 1 }
        .onChange(of: orderedItems.map(\.id)) { currentPage = min(currentPage, memberPage.count) }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("Playlist", serif: true)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { toolbarButtons }
            }
        }

    }

    private var toolbarButtons: some View {
        HStack(spacing: adaptive.visual(8)) {
            Button { showingOptions = true } label: { RosterToolIcon(symbol: "ellipsis") }
                .accessibilityLabel("音轨收藏夹设置")
                .compactOptionPopoverAnchor(isPresented: $showingOptions) {
                    CompactOptionPopover(rowCount: 3, dividerCount: 1, width: 180) {
                        CompactOptionRow(title: "编辑音轨收藏夹", symbol: "pencil") { openFromOptions(.edit) }
                        CompactOptionRow(title: "添加音轨", symbol: "plus") { openFromOptions(.tracks) }
                        CompactOptionDivider()
                        CompactOptionRow(title: "删除音轨收藏夹", symbol: "trash") { confirmsDelete = true }.foregroundStyle(.red)
                    }
                    .onDisappear {
                        guard let pendingOptionsPanel else { return }
                        self.pendingOptionsPanel = nil
                        panel = pendingOptionsPanel
                    }
                    .confirmationDialog("删除这个音轨收藏夹？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("删除音轨收藏夹", role: .destructive) {
                            do { try CollectionStore.deleteTrackCollection(list, context: context); dismiss() }
                            catch { message = "未能删除。\n\(error.localizedDescription)" }
                        }
                    } message: { Text("资料库中的作品、音轨和媒体文件会保留。") }
                }
        }.buttonStyle(.plain).fixedSize()
    }

    private func openFromOptions(_ selection: TrackCollectionPanel) {
        pendingOptionsPanel = selection
        showingOptions = false
    }

    var body: some View {
        pageContent
        .allowsHitTesting(editingItem == nil)
        .accessibilityHidden(editingItem != nil)
        .overlay {
            if let item = editingItem, let track = item.track {
                RosterPlaybackPanel(title: "音轨选项", maxWidth: 240, dismiss: { editingItem = nil }) {
                    VStack(spacing: adaptive.visual(4)) {
                        if let workID = track.work?.id {
                            CompactOptionRow(title: "前往作品", symbol: "square.stack") {
                                editingItem = nil
                                navigation.path.append(.work(workID))
                            }
                        }
                        CompactOptionRow(title: "编辑曲目要素", symbol: "pencil") {
                            editingItem = nil
                            editingTrack = track
                        }
                        CompactOptionRow(title: "添加到音轨收藏夹", symbol: "music.note.list") {
                            editingItem = nil
                            destinationTrack = track
                        }
                        CompactOptionRow(title: "移出", symbol: "minus.circle") {
                            editingItem = nil
                            removesItem = item
                            confirmsRemove = true
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
        }
        .sheet(item: $panel) { panel in
            switch panel {
            case .edit: TrackCollectionEditor(list: list, covers: covers)
            case .tracks: TrackCollectionTrackPicker(list: list)
            case .members: TrackCollectionMembersEditor(list: list, covers: covers) { memberSort = .listOrder; memberDescending = true }
            }
        }
        .sheet(item: $destinationTrack) { track in
            TrackDestinationPicker(track: track, addToLater: { performTrackAction(track, playNow: false) })
        }
        .sheet(item: $editingTrack) { track in
            TrackCollectionMetadataSheet(track: track)
        }
        .confirmationDialog("从当前音轨收藏夹移出这条音轨？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移出", role: .destructive) {
                guard let item = removesItem else { return }
                do { try CollectionStore.editTrackMembers(list, ids: list.orderedItems.filter { $0.id != item.id }.map(\.id), context: context) }
                catch { message = "未能移出音轨。\n\(error.localizedDescription)" }
                removesItem = nil
            }
        } message: { Text("仅从此音轨收藏夹移除，资料库中的音轨会保留。") }
        .alert("音轨收藏夹", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .task(id: displayRequest) {
            let request = displayRequest
            let loaded = await HomeGreetingCatalog.shared.load(request.works, includingPeople: false, includingInformation: true)
            let worker = Task.detached(priority: .utility) {
                let archives = Dictionary(uniqueKeysWithValues: request.works.map { ($0.id, WorkMetadataArchive.read($0.archive)) })
                var titles: [UUID: String] = [:]
                for track in request.tracks {
                    guard !Task.isCancelled else { break }
                    titles[track.id] = TrackRecordDisplay(id: track.id, recordedPath: track.path,
                        sourcePath: OpenListFile.read(track.onlineFile)?.relativePath, archive: archives[track.workID] ?? nil).title
                }
                return titles
            }
            let titles = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, request == displayRequest else { return }
            information = loaded.information
            if trackTitles != titles { trackTitles = titles }
        }
        .onDisappear { operation?.cancel() }
        .onChange(of: showContentElements) { expandedTracks.removeAll() }
    }

    private var memberContent: some View {
        let page = memberPage
        let pageTracks = showContentElements ? page.items.compactMap(\.track) : []
        let requests = pageTracks.compactMap { track -> ContentRequest? in
            guard let work = track.work else { return nil }
            return ContentRequest(trackID: track.id, workID: work.id, path: track.relativePath,
                                  archive: work.overviewArchive,
                                  revision: MediaContentChanges.shared.version(for: work.id).presentation)
        }
        return List {
            VStack(alignment: .leading, spacing: 0) {
                CollectionDetailHeader(title: list.name, detail: list.detail,
                                       cover: list.coverWork.flatMap { covers[$0.id] })
                CollectionPlaybackActions(play: { startPlayback(shuffled: false) },
                                          shuffle: { startPlayback(shuffled: true) })
                    .disabled(page.items.isEmpty).allowsHitTesting(!working).padding(.top, adaptive.visual(AppLayout.rowSpacing))
                CollectionMemberControls(count: "\(visibleItems.count) 轨", options: [.random, .duration, .workTitle, .title, .listened, .listOrder],
                                         sort: $memberSort, descending: $memberDescending,
                                         reshuffle: { randomSeed = .random(in: 0...UInt64.max) },
                                         adjustOrder: { panel = .members },
                                         manageMembers: { panel = .members }, canManageMembers: !visibleItems.isEmpty,
                                         moreSortOptions: [.imported, .released, .purchased], showContentElements: $showContentElements)
                    .padding(.top, AppLayout.controlsRowSpacing)
                if visibleItems.isEmpty {
                    ContentUnavailableView("音轨收藏夹还没有音轨", systemImage: "music.note.list",
                        description: Text("从右上角菜单添加音轨。"))
                }
            }
            .padding(.top, adaptive.visual(16)).padding(.bottom, AppLayout.controlsRowSpacing)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: adaptive.pageInset, bottom: 0, trailing: adaptive.pageInset))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            Color.clear.frame(height: 0).id("membersTop")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            ForEach(page.items) { item in
                if let track = item.track, let work = track.work {
                    trackRow(item, track: track, information: information[work.id])
                }
            }
            // 单页时分页控件会隐藏，底部仍需为导航栏和迷你播放器留出空间。
            VStack(spacing: 0) {
                BrowsePager(page: $currentPage, count: page.count)
            }
            .padding(.bottom, adaptive.visual(24)).playbackContentPadding()
            .listRowInsets(EdgeInsets(top: 0, leading: adaptive.pageInset, bottom: 0, trailing: adaptive.pageInset))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        .listStyle(.plain).listRowSpacing(0).environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .task(id: requests) { await loadContentElements(for: pageTracks) }
    }

    private func trackRow(_ item: TrackCollectionItem, track: Track, information: LibraryWorkInfo?) -> some View {
        let elements = showContentElements ? contentElements[track.id] : nil
        let queued = track.laterPosition != nil
        let side = adaptive.visual(76)
        let name = title(for: track)
        return VStack(alignment: .leading, spacing: adaptive.visual(8)) {
            HStack(spacing: adaptive.visual(12)) {
                CollectionPlayButton(trackID: track.id, play: {
                    performTrackAction(track, playNow: true)
                }, expandsHitArea: true)
                .frame(width: side, height: side)
                .background {
                    LocalArtwork(url: information?.cover)
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                        .accessibilityHidden(true)
                }
                .accessibilityValue(name)

                CollectionTrackLabel(track: track, showsArtwork: false, actors: information?.actors,
                                     title: name, usesLargerTitle: true)

                VStack(spacing: 0) {
                    Button {
                        if !queued { performTrackAction(track, playNow: false) }
                    } label: {
                        trackActionIcon(queued ? "checkmark" : "text.badge.plus", active: queued)
                    }
                    .allowsHitTesting(!queued)
                    .accessibilityAddTraits(queued ? .isSelected : [])
                    .accessibilityLabel(queued ? "已加入播放队列" : "加入播放队列")
                    .accessibilityValue(name)

                    Button { editingItem = item } label: {
                        trackActionIcon("ellipsis")
                    }
                    .accessibilityLabel("音轨选项")
                    .accessibilityValue(name)
                }
                .buttonStyle(.plain)
            }
            if let elements {
                let expanded = expandedTracks.contains(track.id)
                Button {
                    if expanded { expandedTracks.remove(track.id) }
                    else { expandedTracks.insert(track.id) }
                } label: {
                    HStack(spacing: adaptive.visual(8)) {
                        Text(elements)
                            .font(.caption)
                            .lineLimit(expanded ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(theme.palette.secondaryText)
                    .padding(.horizontal, adaptive.visual(12))
                    .padding(.vertical, adaptive.visual(8))
                    .frame(minHeight: AppLayout.interactionHeight)
                    .background(theme.palette.accent.opacity(theme == .day ? 0.07 : 0.14),
                                in: RoundedRectangle(cornerRadius: adaptive.visual(8)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起内容要素" : "展开内容要素")
                .accessibilityValue(elements)
            }
        }
        .allowsHitTesting(!working)
        .padding(.horizontal, adaptive.visual(12))
        .padding(.vertical, adaptive.visual(8))
        .frame(maxWidth: 760)
        .homeGlass(radius: adaptive.visual(22), showsFlowers: false)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets(top: adaptive.visual(6), leading: adaptive.pageInset,
                                  bottom: adaptive.visual(6), trailing: adaptive.pageInset))
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    private func trackActionIcon(_ symbol: String, active: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? theme.palette.accent : theme.palette.primaryText)
            .frame(width: adaptive.visual(34), height: adaptive.visual(32))
            .background(theme.palette.accent.opacity(active ? 0.2 : 0.1),
                        in: RoundedRectangle(cornerRadius: adaptive.visual(10)))
            .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
            .contentShape(Rectangle())
    }

    private func loadContentElements(for tracks: [Track]) async {
        let byWork = Dictionary(grouping: tracks) { $0.work?.id }
        var elements: [UUID: String] = [:]
        for tracks in byWork.values {
            guard !Task.isCancelled else { return }
            guard let work = tracks.first?.work,
                  let presentation = try? await TrackStore.loadPresentation(for: work, context: context,
                                                                           includingRemoved: true, selectedTracks: tracks) else { continue }
            for track in presentation.groups.flatMap(\.tracks) where !track.tags.isEmpty {
                elements[track.id] = track.tags.joined(separator: "／")
            }
        }
        guard !Task.isCancelled, elements != contentElements else { return }
        contentElements = elements
    }

    private var displayRequest: DisplayRequest {
        let tracks = list.orderedItems.compactMap(\.track)
        return DisplayRequest(works: HomeGreetingCatalog.Snapshot.unique(tracks.compactMap(\.work)),
            tracks: tracks.compactMap { track in
                track.work.map { TrackTitleInput(id: track.id, workID: $0.id, path: track.relativePath, onlineFile: track.openListFile) }
            })
    }

    private func title(for track: Track) -> String {
        trackTitles[track.id] ?? ((track.relativePath as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private var orderedItems: [TrackCollectionItem] {
        let ranked: [TrackCollectionItem]
        switch memberSort {
        case .random: return CollectionMemberSort.randomized(visibleItems, seed: randomSeed)
        case .listened:
            return CollectionMemberSort.orderedByLastListened(visibleItems, descending: memberDescending) { $0.track?.lastListenedAt }
        case .imported, .released, .purchased:
            return itemsOrderedByWorkDate
        case .workTitle, .title:
            let byWork = memberSort == .workTitle
            return visibleItems.map { item in
                let name = byWork ? item.track?.work?.displayTitle : item.track.map(title(for:))
                return (item: item, name: name ?? "")
            }.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                if order == .orderedSame { return $0.item.position < $1.item.position }
                return order == (memberDescending ? .orderedDescending : .orderedAscending)
            }.map(\.item)
        case .duration:
            ranked = visibleItems.sorted {
                let left = $0.track?.duration ?? 0
                let right = $1.track?.duration ?? 0
                return left == right ? $0.position < $1.position : left > right
            }
        case .listOrder, .added, .totalListening, .totalSpending: ranked = visibleItems
        }
        return memberSort == .listOrder || memberDescending ? ranked : Array(ranked.reversed())
    }

    private var itemsOrderedByWorkDate: [TrackCollectionItem] {
        let groups = Dictionary(grouping: visibleItems) { $0.track?.work?.id }
        let inListOrder = groups.values.sorted {
            ($0.first?.position ?? 0) < ($1.first?.position ?? 0)
        }
        let ordered = CollectionMemberSort.orderedByLastListened(inListOrder, descending: memberDescending) { group in
            guard let work = group.first?.track?.work else { return nil }
            switch memberSort {
            case .imported: return work.importedAt
            case .released: return information[work.id]?.released
            case .purchased: return information[work.id]?.purchased
            default: return nil
            }
        }
        return ordered.flatMap { group in
            group.map { (item: $0, name: $0.track.map(title(for:)) ?? "") }.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.item.position < $1.item.position : order == .orderedAscending
            }.map(\.item)
        }
    }

    private func startPlayback(shuffled: Bool) {
        guard !working else { return }
        let tracks = orderedItems.compactMap(\.track)
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                var items = try await PlaybackQueueItem.items(for: tracks, context: context)
                if shuffled { items.shuffle() }
                guard !Task.isCancelled, !list.isDeleted else { return }
                if !player.playCollection(list, items: items) { message = player.error }
            } catch is CancellationError { }
            catch { message = "未能读取音轨收藏夹。\n\(error.localizedDescription)" }
        }
    }

    private func performTrackAction(_ track: Track, playNow: Bool) {
        guard !working else { return }
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                let items = try await PlaybackQueueItem.items(for: [track], context: context)
                try Task.checkCancellation()
                guard !list.isDeleted, !track.isDeleted, let item = items.first else {
                    message = "这条音轨暂时不可用。"
                    return
                }
                if playNow {
                    if !player.playSingleTrack(item) { message = player.error }
                } else if track.laterPosition == nil, !player.enqueueLater(item) {
                    message = player.error ?? "这条音轨暂时不能加入播放队列。"
                }
            } catch is CancellationError { }
            catch { message = "未能读取音轨。\n\(error.localizedDescription)" }
        }
    }
}

struct CollectionTrackLabel: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    let track: Track
    var cover: URL? = nil
    var showsArtwork = true
    var actors: String? = nil
    var title: String? = nil
    var usesLargerTitle = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(spacing: adaptive.visual(6)) {
            if showsArtwork {
                LocalArtwork(url: cover).frame(width: adaptive.visual(56), height: adaptive.visual(56))
                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12))).accessibilityLabel("音轨所属作品封面")
            }
            VStack(alignment: .leading, spacing: adaptive.visual(usesLargerTitle ? 8 : 6)) {
                Text(title ?? track.displayTitle)
                    .font(.system(usesLargerTitle ? .subheadline : .caption, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(usesLargerTitle ? 1 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(track.work?.presentedTitle(showCode: showWorkCodes) ?? "作品已不存在").workNamePrivacy()
                    .font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                if let actors, !actors.isEmpty {
                    Text(actors).font(.caption2).foregroundStyle(theme.palette.accent).lineLimit(1)
                }
                HStack(spacing: adaptive.visual(9)) {
                    Text(track.duration.map(WorkPresentation.timeLabel) ?? "—")
                        .font(.caption2).monospacedDigit().foregroundStyle(theme.palette.secondaryText)
                    ListeningProgressView(tracks: [track])
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct TrackCollectionMetadataSheet: View {
    let track: Track
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var presented: PresentedTrack?
    @State private var originalTags: [String] = []
    @State private var error: String?

    var body: some View {
        Group {
            if let presented {
                TrackMetadataEditor(record: track, presented: presented, originalTags: originalTags, onSaved: {})
            } else {
                LibraryNavigationStack {
                    Group {
                        if let error { Text(error).padding() }
                        else { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(PlayerSheetBackground())
                    .foregroundStyle(theme.palette.primaryText)
                    .styledNavigationTitle("编辑曲目信息")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                                .accessibilityLabel("取消")
                        }
                    }
                }
                .tint(theme.palette.accent)
            }
        }
        .task {
            do {
                guard let work = track.work, !track.isDeleted else { throw TrackMetadataStore.EditError.changed }
                let archive = work.overviewArchive
                let path = track.relativePath
                let value = try await TrackStore.loadPresentation(for: work, context: context,
                                                                   includingRemoved: true, selectedTracks: [track])
                try Task.checkCancellation()
                guard !track.isDeleted, !work.isDeleted, track.relativePath == path, work.overviewArchive == archive else {
                    throw TrackMetadataStore.EditError.changed
                }
                let key = (try? WorkFiles.url(for: work.mediaDirectory))?
                    .appendingPathComponent(track.relativePath).path.precomposedStringWithCanonicalMapping
                originalTags = key.flatMap { value.overview.trackTags[$0] } ?? []
                guard let matching = value.groups.lazy.flatMap(\.tracks).first(where: { $0.id == track.id }) else {
                    throw TrackMetadataStore.EditError.changed
                }
                presented = matching
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// 与其他入口共用作品来源；重复作品只处理一次，不建立人物目录或日期摘要。
func loadCollectionCovers(_ snapshots: [HomeGreetingCatalog.Snapshot]) async -> [UUID: URL] {
    let loaded = await HomeGreetingCatalog.shared.load(snapshots, includingPeople: false)
    guard !Task.isCancelled else { return [:] }
    return Dictionary(loaded.sources.compactMap { source in
        source.overview.cover.map { (source.id, $0) }
    }, uniquingKeysWith: { first, _ in first })
}
