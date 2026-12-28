import SwiftUI
import SwiftData

private enum WorkListPanel: String, Identifiable {
    case edit, addWorks, members
    var id: Self { self }
}

private struct WorkPlaylistSelection: Identifiable {
    let id: UUID
    let tracks: [Track]

    init(work: Work) {
        id = work.id
        let online = work.usesOpenList
        let excluded = WorkAudioManagementStore.excludedPaths(for: work, online: online)
        tracks = WorkVisibility.visibleTracks(work.sourceTracks).filter { !excluded.contains($0.relativePath) }
            .sorted {
                ($0.defaultOrder, $0.relativePath, $0.id.uuidString) < ($1.defaultOrder, $1.relativePath, $1.id.uuidString)
            }
    }
}

struct WorkListDetailView: View {
    @Environment(\.appLayout) private var adaptive
    let list: WorkList
    @AppStorage("collections.showWorkReviews") private var showsReviews = true
    @AppStorage("collections.workMemberDisplayMode") private var mode: LibraryDisplayMode = .list
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryNavigation.self) private var navigation
    @State private var confirmsDelete = false
    @State private var deleteError: String?
    @Environment(\.appTheme) private var theme
    @AppStorage("collections.workMemberSort") private var memberSort: CollectionMemberSort = .listOrder
    @AppStorage("collections.workMemberDescending") private var memberDescending = true
    @State private var randomSeed: UInt64 = .random(in: 0...UInt64.max)
    @State private var showingOptions = false
    @State private var pendingOptionsPanel: WorkListPanel?
    @State private var panel: WorkListPanel?
    @State private var editingItem: WorkListItem?
    @State private var reviewing: WorkListItem?
    @State private var addingWorkToList: Work?
    @State private var addingWorkTracks: WorkPlaylistSelection?
    @State private var removesItem: WorkListItem?
    @State private var confirmsRemove = false
    @Environment(PlaybackStore.self) private var player
    @State private var working = false
    @State private var operation: Task<Void, Never>?
    @State private var playbackError: String?
    @Environment(\.purchaseUnit) private var purchaseUnit
    @State private var dateRange = RosterDateRange()
    @State private var showingDateFilter = false
    @State private var preparedListening = PreparedListening()
    @State private var workActionsID: UUID?
    @State private var information: [UUID: LibraryWorkInfo] = [:]

    private var entries: [WorkListItem] { list.visibleItems }


    @State private var currentPage = 1
    private var memberPage: BrowsePage<WorkListItem> { BrowsePage(orderedEntries, page: currentPage, size: itemsPerPage) }
    var body: some View {
        ScrollViewReader { proxy in
            memberContent
                .browsePageTransition(page: currentPage) { proxy.scrollTo("membersTop", anchor: .top) }
        }
        .allowsHitTesting(workActionsID == nil && editingItem == nil && !showingDateFilter)
        .accessibilityHidden(workActionsID != nil || editingItem != nil || showingDateFilter)
        .overlay {
            if let entry = editingItem, let work = entry.work {
                RosterPlaybackPanel(title: "编辑作品", maxWidth: 240, dismiss: { editingItem = nil }) {
                    VStack(spacing: adaptive.visual(4)) {
                        CompactOptionRow(title: "编辑短评", symbol: "pencil") {
                            editingItem = nil
                            reviewing = entry
                        }
                        CompactOptionRow(title: "添加到收藏夹", symbol: "folder.badge.plus") {
                            editingItem = nil
                            addingWorkToList = work
                        }
                        CompactOptionRow(title: "添加到音轨收藏夹", symbol: "music.note.list") {
                            editingItem = nil
                            addingWorkTracks = WorkPlaylistSelection(work: work)
                        }
                    }
                }
            } else if let id = workActionsID, let work = entries.first(where: { $0.id == id })?.work {
                RosterWorkPlaybackActions(dismiss: { workActionsID = nil }, play: {
                    workActionsID = nil
                    play(work)
                }, enqueue: {
                    workActionsID = nil
                    playbackError = player.enqueueWork(work)
                })
            }
        }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .overlay {
            if showingDateFilter {
                RosterDatePicker(selection: dateRange, title: "选择年月", dismiss: { showingDateFilter = false }) {
                    dateRange = $0
                    showingDateFilter = false
                }
            }
        }
        .onChange(of: memberSort) { currentPage = 1; dateRange = RosterDateRange() }
        .onChange(of: dateRange) { currentPage = 1 }
        .onChange(of: memberDescending) { currentPage = 1 }
        .onChange(of: randomSeed) { currentPage = 1 }
        .onChange(of: orderedEntries.map(\.id)) { currentPage = min(currentPage, memberPage.count) }
        .background { AppAtmosphere() }
        .foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("Collection", serif: true)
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
        .sheet(item: $panel) { panel in
            switch panel {
            case .edit: WorkListEditor(list: list, information: information)
            case .addWorks: WorkListWorkPicker(list: list)
            case .members: WorkListMembersEditor(list: list, information: information) { memberSort = .listOrder; memberDescending = true }
            }
        }
        .sheet(item: $reviewing) { item in
            WorkListReviewEditor(item: item)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $addingWorkTracks) { selection in
            TrackDestinationPicker(tracks: selection.tracks)
        }
        .sheet(item: $addingWorkToList) { work in
            WorkAddToListSheet(work: work, excludingListID: list.id)
        }
        .confirmationDialog("从当前收藏夹移出这部作品？", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("移出作品", role: .destructive) {
                guard let item = removesItem else { return }
                removesItem = nil
                do {
                    let remaining = list.orderedItems.filter { $0.id != item.id }.map(\.id)
                    try CollectionStore.editMembers(list, ids: remaining, customOrder: list.usesCustomOrder, context: context)
                } catch { deleteError = "未能移出作品，请重试。\n\(error.localizedDescription)" }
            }
        } message: { Text("此操作会移除这部作品及其在此收藏夹中的短评。资料库里的作品和文件会保留。") }
        .onDisappear { operation?.cancel(); workActionsID = nil }
        .prepareListening(preparedListening, works: [.listened, .totalListening].contains(memberSort) ? entries.compactMap(\.work) : [],
                          range: memberSort == .totalListening ? dateRange : RosterDateRange())
        .alert("未能播放", isPresented: Binding(get: { playbackError != nil }, set: { if !$0 { playbackError = nil } })) {
            Button("好", role: .cancel) { playbackError = nil }
        } message: { Text(playbackError ?? "") }

        .alert("未能完成操作", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("好", role: .cancel) { deleteError = nil }
        } message: { Text(deleteError ?? "") }
        .task(id: HomeGreetingCatalog.Snapshot.unique(entries.compactMap(\.work))) {
            let snapshots = HomeGreetingCatalog.Snapshot.unique(entries.compactMap(\.work))
            let loaded = await HomeGreetingCatalog.shared.load(snapshots,
                                                               includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            information = loaded.information
        }
    }
    @ViewBuilder private var memberContent: some View {
        let ordered = orderedEntries
        let page = BrowsePage(ordered, page: currentPage, size: itemsPerPage)
        if mode == .list {
            List {
                VStack(alignment: .leading, spacing: 0) {
                    memberHeader(ordered)
                    memberStatus(ordered)
                }
                .padding(.top, adaptive.visual(16)).padding(.bottom, AppLayout.controlsRowSpacing - adaptive.visual(AppLayout.listSpacing) / 2)
                .modifier(WorkListMemberRowStyle())
                Color.clear.frame(height: 0).id("membersTop")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                ForEach(page.items) { entry in
                    if let work = entry.work {
                        memberRow(entry, work: work)
                            .padding(.vertical, adaptive.visual(AppLayout.listSpacing) / 2)
                            .modifier(WorkListMemberRowStyle())
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button { removesItem = entry; confirmsRemove = true } label: {
                                    Image(systemName: "trash").imageScale(.small).accessibilityLabel("移出当前列表")
                                }.tint(.red).disabled(working)
                                Button { editingItem = entry } label: {
                                    Image(systemName: "pencil").imageScale(.small).accessibilityLabel("编辑")
                                }.tint(theme.palette.accent).disabled(working)
                            }
                    }
                }
                // 分页控件隐藏时，仍保留列表底部的播放器避让空间。
                VStack(spacing: 0) {
                    BrowsePager(page: $currentPage, count: page.count)
                }
                .padding(.bottom, adaptive.visual(24)).playbackContentPadding()
                .modifier(WorkListMemberRowStyle())
            }
            .listStyle(.plain).listRowSpacing(0).environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    memberHeader(ordered)
                    Color.clear.frame(height: 0).id("membersTop")
                    memberStatus(ordered)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(12), alignment: .top),
                                              count: mode == .compact ? 3 : 2), alignment: .leading, spacing: adaptive.visual(16)) {
                        ForEach(page.items) { entry in
                            if let work = entry.work {
                                let id = work.id
                                let open = { [navigation] in navigation.path.append(.work(id)) }
                                let options = { workActionsID = entry.id }
                                WorkLibraryCard(work: work, mode: mode, info: information[id],
                                                statistics: sortDetail(entry).map { [$0] } ?? [])
                                    .collectionWorkPress(open: open, options: options)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { open() }
                                    .accessibilityAction(named: "作品播放选项", options)
                                    .disabled(working)
                            }
                        }
                    }.padding(.top, AppLayout.controlsRowSpacing)
                    BrowsePager(page: $currentPage, count: page.count)
                }
                .padding(.horizontal, adaptive.pageInset).padding(.top, adaptive.visual(16)).padding(.bottom, adaptive.visual(24))
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
            }
        }
    }

    private func memberRow(_ entry: WorkListItem, work: Work) -> some View {
        let id = work.id
        return CollectionWorkRow(work: work, information: information[id], trackID: nil,
                                 review: showsReviews ? entry.review : "", showsPlayButton: false,
                                 sortDetail: sortDetail(entry),
                                 onOpen: { [navigation] in navigation.path.append(.work(id)) },
                                 onPlaybackOptions: { workActionsID = entry.id }, play: {})
            .disabled(working)
    }

    private func memberHeader(_ ordered: [WorkListItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionDetailHeader(title: list.name, detail: list.detail,
                                   cover: list.coverWork.flatMap { information[$0.id]?.cover })
            CollectionPlaybackActions(play: { startPlayback(shuffled: false) },
                                      shuffle: { startPlayback(shuffled: true) })
                .disabled(working || ordered.isEmpty).padding(.top, adaptive.visual(AppLayout.rowSpacing))
            CollectionMemberControls(count: "\(ordered.count) 部作品",
                                     options: [.random, .title, .added, .listOrder],
                                     sort: $memberSort, descending: $memberDescending,
                                     reshuffle: { randomSeed = .random(in: 0...UInt64.max) }, adjustOrder: { panel = .members },
                                     manageMembers: { panel = .members }, canManageMembers: !entries.isEmpty,
                                     usesRosterLabels: true,
                                     moreSortOptions: [.imported, .listened, .released, .purchased, .totalListening, .totalSpending],
                                     dateRange: dateRange,
                                     openDateFilter: supportsDateFilter ? { showingDateFilter = true } : nil, showReviews: mode == .list ? $showsReviews : nil)
                .padding(.top, AppLayout.controlsRowSpacing)
        }
    }

    @ViewBuilder private func memberStatus(_ ordered: [WorkListItem]) -> some View {
        if entries.isEmpty {
            ContentUnavailableView("收藏夹还没有作品", systemImage: "folder",
                description: Text("从右上角菜单添加作品。"))
        } else if dateRange.isActive && ordered.isEmpty {
            ContentUnavailableView("这个日期范围内没有作品", systemImage: "calendar")
        }
    }

    private var toolbarButtons: some View {
        HStack(spacing: adaptive.visual(8)) {
            Button { withTransaction(playerPopupTransaction) { mode = mode.next } } label: { RosterToolIcon(symbol: mode.symbol) }
                .accessibilityLabel("展示方式：\(mode.title)").accessibilityHint("切换为\(mode.next.title)")
                .accessibilityIdentifier("collection.work.displayMode")
            Button { showingOptions = true } label: { RosterToolIcon(symbol: "ellipsis") }
                .accessibilityLabel("收藏夹设置")
                .compactOptionPopoverAnchor(isPresented: $showingOptions) {
                    CompactOptionPopover(rowCount: 3, dividerCount: 1, width: 180) {
                        CompactOptionRow(title: "编辑收藏夹", symbol: "pencil") { openFromOptions(.edit) }
                        CompactOptionRow(title: "添加作品", symbol: "plus") { openFromOptions(.addWorks) }
                        CompactOptionDivider()
                        CompactOptionRow(title: "删除收藏夹", symbol: "trash") { confirmsDelete = true }.foregroundStyle(.red)
                    }
                    .onDisappear {
                        guard let pendingOptionsPanel else { return }
                        self.pendingOptionsPanel = nil
                        panel = pendingOptionsPanel
                    }
                    .confirmationDialog("删除这个收藏夹？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("删除收藏夹", role: .destructive) {
                            do { try CollectionStore.deleteWorkList(list, context: context); dismiss() }
                            catch { deleteError = "未能删除收藏夹，请重试。\n\(error.localizedDescription)" }
                        }
                    } message: { Text("只删除收藏夹及其成员引用，资料库中的作品、音轨和媒体文件会保留。") }
                }
        }.buttonStyle(.plain).fixedSize()
    }

    private func openFromOptions(_ selection: WorkListPanel) {
        pendingOptionsPanel = selection
        showingOptions = false
    }

    private var supportsDateFilter: Bool {
        [.added, .imported, .listened, .released, .purchased, .totalListening, .totalSpending].contains(memberSort)
    }

    private func sortDate(_ entry: WorkListItem) -> Date? {
        guard let work = entry.work else { return nil }
        switch memberSort {
        case .added: return entry.addedAt
        case .imported: return work.importedAt
        case .listened: return preparedListening.values[work.id]?.lastListened
        case .released: return information[work.id]?.released
        case .purchased, .totalSpending: return information[work.id]?.purchased
        default: return nil
        }
    }

    private func sortDetail(_ entry: WorkListItem) -> String? {
        guard let work = entry.work else { return nil }
        switch memberSort {
        case .totalListening: return "收听 \(ListeningStatistics.time(preparedListening.values[work.id]?.seconds ?? 0))"
        case .totalSpending: return purchaseUnit.amountLine(information[work.id]?.price, prefix: "消费 ", missing: "未填价").full
        case .added, .imported, .listened, .released, .purchased:
            let labels: [CollectionMemberSort: String] = [.added: "加入", .imported: "导入", .listened: "收听", .released: "发售", .purchased: "购入"]
            let label = labels[memberSort] ?? ""
            guard let date = sortDate(entry) else { return memberSort == .listened ? "暂无收听记录" : "\(label)日期未填写" }
            return "\(label) \(date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(Locale(identifier: "zh_CN"))))"
        default: return nil
        }
    }

    private var orderedEntries: [WorkListItem] {
        let entries = entries.filter { entry in
            guard dateRange.isActive, supportsDateFilter else { return true }
            if memberSort == .totalListening {
                return entry.work.flatMap { preparedListening.values[$0.id]?.seconds }.map { $0 > 0 } ?? false
            }
            return dateRange.matches(sortDate(entry))
        }
        let ranked: [WorkListItem]
        switch memberSort {
        case .random: return CollectionMemberSort.randomized(entries, seed: randomSeed)
        case .added, .imported, .listened, .released, .purchased:
            return CollectionMemberSort.orderedByLastListened(entries, descending: memberDescending, date: sortDate)
        case .totalListening:
            let values = preparedListening.values
            ranked = entries.sorted {
                let left = $0.work.flatMap { values[$0.id]?.seconds } ?? 0
                let right = $1.work.flatMap { values[$0.id]?.seconds } ?? 0
                return left == right ? $0.position < $1.position : left > right
            }
        case .totalSpending:
            return entries.sorted {
                let left = $0.work.flatMap { information[$0.id]?.price }
                let right = $1.work.flatMap { information[$0.id]?.price }
                switch (left, right) {
                case let (lhs?, rhs?) where lhs != rhs: return memberDescending ? lhs > rhs : lhs < rhs
                case (_?, nil): return true
                case (nil, _?): return false
                default: return $0.position < $1.position
                }
            }
        case .title:
            ranked = entries.sorted {
                let left = $0.work?.displayTitle ?? ""
                let right = $1.work?.displayTitle ?? ""
                return left == right ? $0.position < $1.position : left.localizedStandardCompare(right) == .orderedDescending
            }
        case .listOrder, .duration, .workTitle: ranked = entries
        }
        return memberSort == .listOrder || memberDescending ? ranked : Array(ranked.reversed())
    }

    private func resumeTrack(_ work: Work) -> Track? {
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let tracks = work.tracks.filter { WorkVisibility.allows($0) && !excluded.contains($0.relativePath) }
        if let current = tracks.first(where: { $0.id == player.currentTrack?.id }) { return current }
        return tracks.filter { $0.lastListenedAt != nil }.max { $0.lastListenedAt! < $1.lastListenedAt! }
            ?? tracks.min { $0.defaultOrder < $1.defaultOrder }
    }

    private func startPlayback(shuffled: Bool) {
        guard !working, !list.isDeleted else { return }
        let works = orderedEntries.compactMap(\.work)
        playbackError = player.playWorkList(shuffled ? works.shuffled() : works, name: list.name)
    }

    private func play(_ work: Work) {
        guard !working, let track = resumeTrack(work) else { playbackError = "这部作品没有可播放音轨。"; return }
        working = true
        operation = Task { @MainActor in
            defer { working = false }
            do {
                let presentation = try await TrackStore.loadPresentation(for: work, context: context)
                let items = PlaybackQueueItem.items(for: work, presentation: presentation)
                try Task.checkCancellation()
                guard let selected = items.first(where: { $0.id == track.id }) else {
                    playbackError = "这条音轨暂时不能播放。"; return
                }
                if !player.play(track: track, cover: selected.cover, subtitle: selected.subtitle, queue: items) {
                    playbackError = player.error
                }
            } catch is CancellationError { }
            catch { playbackError = error.localizedDescription }
        }
    }

}


private struct WorkListMemberRowStyle: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    func body(content: Content) -> some View {
        content.frame(maxWidth: 760).frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: adaptive.pageInset,
                                      bottom: 0, trailing: adaptive.pageInset))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}
