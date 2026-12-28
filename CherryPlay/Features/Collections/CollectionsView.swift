import SwiftUI
import SwiftData

/// 收藏夹、跨作品音轨列表与最近收听入口，共用花名册页面布局。
nonisolated enum CollectionSection: String, CaseIterable, Identifiable {
    case works, tracks, recent
    var id: Self { self }
    var title: String { switch self { case .works: "收藏夹"; case .recent: "最近播放"; case .tracks: "音轨收藏夹" } }
    var symbol: String { switch self { case .works: "folder"; case .recent: "clock"; case .tracks: "music.note.list" } }
}

struct CollectionsView: View {
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var workLists: [WorkList]
    @Query private var trackCollections: [TrackCollection]
    @AppStorage("collections.kind") private var kind: CollectionSection = .works
    @AppStorage("collections.displayMode") private var mode: LibraryDisplayMode = .compact
    @AppStorage("collections.sort") private var sort: CollectionSort = .updated
    @AppStorage("collections.listeningPeriod") private var listeningPeriod: CollectionListeningPeriod = .all
    @AppStorage("collections.descending") private var descending = true
    @AppStorage("collections.randomSeed") private var randomSeedText = "42"
    @FocusState private var searchFocused: Bool
    @State private var showingSearch = false
    @State private var query = ""
    @State private var searchIndex = ObservedPreparation([UUID: String]())
    @State private var showingCreate = false
    @State private var showingManagement = false
    @State private var showingSort = false
    @State private var newName = ""
    @State private var saveError: String?
    @State private var currentPage = 1
    @State private var folderCovers: [UUID: URL] = [:]
    @State private var folderCoverStacks: [UUID: [URL]] = [:]
    @State private var preparedCoverRequests = ObservedPreparation([CoverRequest]())
    @State private var coverSeed: UInt64 = .random(in: .min ... .max)
    private struct SearchInput: Equatable { let kind: CollectionSection; let enabled: Bool; let works: [UUID]; let tracks: [UUID] }
    private struct CoverInput: Equatable { let workLists: [PersistentIdentifier]; let trackLists: [PersistentIdentifier]; let seed: UInt64 }

    /// 两种数据库容器共用展示数据，不创建复制的作品或音轨。
    struct Folder: Identifiable {
        let id: UUID
        let name: String
        let detail: String
        let created: Date
        let updated: Date
        let listened: Date?
        var seconds: Double = 0
        let position: Int
    }

    var body: some View {
        let folders = self.folders
        let ordered = orderedFolders(from: folders)
        let page = BrowsePage(ordered, page: currentPage, size: itemsPerPage)
        return LibraryNavigationStack {
            ScrollViewReader { proxy in
                collectionContent(proxy: proxy, folders: folders, ordered: ordered, page: page)
            }
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText)
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .prepareObserved(preparedCoverRequests, input: CoverInput(workLists: workLists.map(\.persistentModelID), trackLists: trackCollections.map(\.persistentModelID), seed: coverSeed)) { [workLists, trackCollections, seed = coverSeed] in
                Self.makeCoverRequests(workLists: workLists, trackCollections: trackCollections, seed: seed)
            }
            .task(id: preparedCoverRequests.value) {
                let requests = preparedCoverRequests.value
                var seen = Set<UUID>()
                let snapshots = requests.compactMap { seen.insert($0.work.id).inserted ? $0.work : nil }
                let loaded = await loadCollectionCovers(snapshots)
                guard !Task.isCancelled else { return }
                var main: [UUID: URL] = [:], stacks: [UUID: [URL]] = [:]
                for (id, members) in Dictionary(grouping: requests, by: \.folderID) {
                    let primary = members.first(where: \.isPrimary).flatMap { loaded[$0.work.id] }
                    main[id] = primary
                    stacks[id] = FolderCoverSelection.urls(primary: primary, candidates: members.compactMap { loaded[$0.work.id] }, seed: FolderCoverSelection.rank(id.uuidString, seed: coverSeed))
                }
                folderCovers = main; folderCoverStacks = stacks
            }
            .prepareObserved(searchIndex, input: SearchInput(
                kind: kind, enabled: showingSearch, works: workLists.map(\.id), tracks: trackCollections.map(\.id)
            )) { [kind, showingSearch, workLists, trackCollections] in
                guard showingSearch else { return [:] }
                switch kind {
                case .works:
                    let members = workLists.map { ($0.id, $0.visibleItems.compactMap(\.work)) }
                    let index = CollectionSearch.index(works: members.flatMap { $0.1 })
                    return Dictionary(uniqueKeysWithValues: members.map { id, works in
                        (id, works.compactMap { index[$0.id] }.joined(separator: "\n"))
                    })
                case .tracks:
                    let members = trackCollections.map { ($0.id, $0.visibleItems.compactMap(\.track)) }
                    var unique: [UUID: Track] = [:]
                    for track in members.flatMap({ $0.1 }) { unique[track.id] = track }
                    let index = CollectionSearch.index(works: [], tracks: Array(unique.values))
                    return Dictionary(uniqueKeysWithValues: members.map { id, tracks in
                        (id, tracks.compactMap { index[$0.id] }.joined(separator: "\n"))
                    })
                case .recent: return [:]
                }
            }
            .onAppear {
                if UserDefaults.standard.string(forKey: "collections.kind") == "pick" { kind = .works }
                if sort == .frequent { sort = .updated }
            }
            .onChange(of: itemsPerPage) { currentPage = 1 }
            .onChange(of: query) { currentPage = 1 }
            .onChange(of: descending) { currentPage = 1 }
            .onChange(of: randomSeedText) { currentPage = 1 }
            .onChange(of: ordered.map(\.id)) { currentPage = min(currentPage, page.count) }
            .onChange(of: sort) { currentPage = 1; if sort == .frequent { sort = .updated } }
            .sheet(isPresented: $showingCreate) { createSheet }
            .sheet(isPresented: $showingManagement) {
                FolderOrderSheet(kind: folderKind, folders: folders.sorted(by: customOrder), allowsRemoval: true) { sort = .custom }
            }
        }
    }

    private func collectionContent(proxy: ScrollViewProxy, folders: [Folder], ordered: [Folder], page: BrowsePage<Folder>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                categories.padding(.top, layout.visual(AppLayout.browserRowSpacing))
                if showingSearch { searchField.padding(.top, 8) }
                Color.clear.frame(height: 0).id("collectionsTop")
                ZStack(alignment: .topLeading) {
                    sectionContent(proxy: proxy, folders: folders, ordered: ordered, page: page)
                        .browsePageTransition(page: currentPage) {}
                        .id(kind)
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: kind)
                .padding(.horizontal, layout.pageInset)
                .padding(.top, layout.visual(16)).padding(.bottom, layout.visual(24))
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .onChange(of: currentPage) {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                proxy.scrollTo("collectionsTop", anchor: .top)
            }
        }
    }

    private func sectionContent(proxy: ScrollViewProxy, folders: [Folder], ordered: [Folder], page: BrowsePage<Folder>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if kind == .recent {
                RecentPlaybackView(query: query, onPageChange: { proxy.scrollTo("collectionsTop", anchor: .top) }).padding(.top, layout.browserSecondarySpacing)
            } else {
                controls(count: ordered.count, hasFolders: !folders.isEmpty).padding(.vertical, layout.browserControlsSpacing)
                if folders.isEmpty {
                    ContentUnavailableView("还没有\(kind.title)", systemImage: kind.symbol,
                        description: Text("点击右上角 ＋，新建我的\(kind.title)。"))
                } else if ordered.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if mode == .list {
                    LazyVStack(spacing: layout.visual(AppLayout.workListSpacing)) {
                        ForEach(page.items) { folder in
                            folderLink(folder)
                        }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout.visual(12), alignment: .top),
                                             count: mode == .compact ? 3 : 2), alignment: .leading, spacing: layout.visual(16)) {
                        ForEach(page.items) { folderLink($0) }
                    }
                }
                BrowsePager(page: $currentPage, count: page.count)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct CoverRequest: Equatable {
        let folderID: UUID
        let work: HomeGreetingCatalog.Snapshot
        let isPrimary: Bool
    }
    private static func makeCoverRequests(workLists: [WorkList], trackCollections: [TrackCollection], seed: UInt64) -> [CoverRequest] {
        var result: [CoverRequest] = []
        func append(id: UUID, main: Work?, works: [Work]) {
            var byID: [UUID: Work] = [:]
            for work in works { byID[work.id] = work }
            if let main { byID[main.id] = main }
            let selected = FolderCoverSelection.workIDs(primary: main?.id, candidates: works.map(\.id), seed: FolderCoverSelection.rank(id.uuidString, seed: seed))
            for workID in selected {
                if let work = byID[workID] { result.append(CoverRequest(folderID: id, work: .init(work), isPrimary: workID == main?.id)) }
            }
        }
        for list in workLists where !list.isDeleted { append(id: list.id, main: list.coverWork, works: list.visibleItems.compactMap(\.work)) }
        for list in trackCollections where !list.isDeleted { append(id: list.id, main: list.coverWork, works: list.visibleItems.compactMap { $0.track?.work }) }
        return result
    }

    private var heading: some View {
        RosterPageHeading(toolSpacing: 2) {
            RosterPageTitle(title: "收藏夹")
        } tools: {
            if kind != .recent {
                Button { newName = ""; saveError = nil; showingCreate = true } label: {
                    RosterToolIcon(symbol: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建\(kind.title)")
            }
            NavigationLink(value: LibraryRoute.repoTemplates) {
                RosterToolIcon(symbol: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repo 模板")
            Button {
                showingSearch.toggle()
                if showingSearch { searchFocused = true } else { query = "" }
            } label: {
                RosterToolIcon(symbol: showingSearch ? "xmark" : "magnifyingglass", active: showingSearch)
            }.buttonStyle(.plain).foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel(showingSearch ? "关闭搜索" : "搜索\(kind.title)")
            if kind != .recent {
            Button { mode = mode.next } label: { RosterToolIcon(symbol: mode.symbol) }
                .buttonStyle(.plain).foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("展示方式：\(mode.title)")
                .accessibilityHint("切换为\(mode.next.title)")
            }
        }

    }

    private var categories: some View {
        primaryCategories.padding(4).homeGlass(radius: layout.visual(28), showsFlowers: false)
    }

    private var primaryCategories: some View {
        HStack(spacing: layout.visual(4)) {
            ForEach(CollectionSection.allCases) { option in
                let label = option == .works ? "作品" : (option == .tracks ? "音轨" : option.title)
                Button {
                    guard kind != option else { return }
                    query = ""
                    currentPage = 1
                    kind = option
                } label: {
                    Text(label)
                        .font(.system(.headline, design: .serif).weight(kind == option ? .semibold : .medium))
                        .foregroundStyle(kind == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background {
                            if kind == option {
                                Capsule()
                                    .fill(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(0.18), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind == option ? "\(label)，当前分类" : label)
                .accessibilityAddTraits(kind == option ? .isSelected : [])
            }
        }
    }

    private var searchField: some View {
        CollectionSearchField(prompt: searchPrompt, query: $query, focus: $searchFocused)
    }

    private var searchPrompt: String {
        switch kind {
        case .works: "搜索收藏夹、作品或音轨名等"
        case .tracks: "搜索音轨收藏夹、作品或音轨名等"
        case .recent: "搜索作品名、人物、CV、社团或音轨名"
        }
    }

    private func controls(count: Int, hasFolders: Bool) -> some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            Button { showingSort.toggle() } label: { folderSummary(count: count) }
                .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) { sortingPanel }
                .accessibilityLabel("选择排序方式")
        } tools: {
            folderTools(hasFolders: hasFolders)
        }.buttonStyle(.plain)
    }

    private func folderSummary(count: Int) -> some View {
        HStack(spacing: layout.visual(4)) {
            Text("\(count) 个")
            Text("·").accessibilityHidden(true)
            Text(sort == .frequent ? listeningPeriod.sortTitle : sort.title)
            Image(systemName: "chevron.down").font(.caption2)
        }.font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .modifier(RosterSummaryFrame(enlarged: true))
    }

    private func folderTools(hasFolders: Bool) -> some View {
        HStack(spacing: layout.visual(4)) {
            if sort == .random {
                Button { randomSeedText = String(UInt64.random(in: 0...UInt64.max)) } label: {
                    RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }
                .accessibilityLabel("随机换一批")
            }
            Button { showingManagement = true } label: { RosterToolIcon(symbol: "checklist", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth) }
                .disabled(!hasFolders).accessibilityLabel("管理\(kind.title)")
            Button { descending.toggle() } label: {
                RosterToolIcon(symbol: descending ? "arrow.down" : "arrow.up", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
            }.disabled(sort == .custom || sort == .random)
                .opacity(sort == .random ? 0.4 : 1)
                .accessibilityLabel(descending ? "当前降序，切换升序" : "当前升序，切换降序")
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var sortingPanel: some View {
        CompactOptionPopover(rowCount: CollectionSort.allCases.filter { $0 != .frequent }.count) {
            ForEach([CollectionSort.random, .name] + CollectionSort.allCases.filter { $0 != .frequent && $0 != .random && $0 != .name }) { option in
                CompactOptionRow(title: option.title, selected: sort == option) {
                    sort = option
                    if option == .name { descending = false }
                    showingSort = false
                }
            }
        }
    }

    private func folderLink(_ folder: Folder) -> some View {
        NavigationLink(value: kind == .works ? LibraryRoute.workList(folder.id) : LibraryRoute.trackCollection(folder.id)) {
            Group {
                if mode == .list {
                    LibraryListCard(cover: folderCovers[folder.id]) {
                        VStack(alignment: .leading, spacing: layout.visual(4)) {
                            Text(folder.name).font(.system(.subheadline, design: .serif).weight(.semibold))
                                .foregroundStyle(theme.palette.primaryText).lineLimit(2).truncationMode(.tail)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(folderMemberLabel(folder)).font(.caption2).foregroundStyle(theme.palette.accent)
                            let detail = folder.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !detail.isEmpty {
                                Text(detail).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                    .multilineTextAlignment(.leading).lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(folderStatistics(folder), id: \.self) { value in
                                Text(value).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                } else if mode == .grid {
                    LibraryFolderCard(cover: folderCovers[folder.id], title: folder.name,
                                      countText: folderMemberLabel(folder), covers: folderCoverStacks[folder.id] ?? [], statistics: folderStatistics(folder))
                } else {
                    LibrarySeparatedCard(cover: folderCovers[folder.id], title: folder.name,
                                         subtitle: folderMemberLabel(folder), compact: mode == .compact,
                                         statistics: folderStatistics(folder))
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func folderStatistics(_ folder: Folder) -> [String] {
        guard sort == .frequent else { return [] }
        return [listeningPeriod.sortTitle + " " + ListeningStatistics.time(folder.seconds)]
    }

    private func folderMemberLabel(_ folder: Folder) -> String {
        if kind == .works {
            return "\(workLists.first(where: { $0.id == folder.id })?.visibleItems.count ?? 0) 部作品"
        }
        return "\(trackCollections.first(where: { $0.id == folder.id })?.visibleItems.count ?? 0) 轨"
    }

    private var createSheet: some View {
        LibraryNavigationStack {
            Form {
                TextField("\(kind.title)名称", text: $newName).submitLabel(.done)
                if let saveError { Text(saveError).foregroundStyle(.red) }
            }
            .font(.subheadline).scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("新建我的\(kind.title)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingCreate = false; saveError = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try CollectionStore.create(name: newName, kind: folderKind, context: context)
                            saveError = nil; showingCreate = false
                        } catch { saveError = error.localizedDescription }
                    }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.presentationDetents([.medium, .large])
    }

    private var folderKind: CollectionKind { kind == .works ? .works : .tracks }

    private var folders: [Folder] {
        switch kind {
        case .works: workLists.map { list in
            let summary = folderListening(list.visibleItems.compactMap(\.work).flatMap(\.tracks))
            return Folder(id: list.id, name: list.name, detail: list.detail, created: list.createdAt, updated: list.updatedAt,
                          listened: summary.lastListened, seconds: summary.seconds, position: list.position)
        }
        case .recent: []
        case .tracks: trackCollections.map { list in
            let summary = folderListening(list.visibleItems.compactMap(\.track))
            return Folder(id: list.id, name: list.name, detail: list.detail, created: list.createdAt, updated: list.updatedAt,
                          listened: summary.lastListened, seconds: summary.seconds, position: list.position)
        }
        }
    }
    private func folderListening(_ tracks: @autoclosure () -> [Track]) -> (lastListened: Date?, seconds: Double) {
        if sort == .frequent {
            let summary = CollectionListeningSummary(tracks: tracks(), period: listeningPeriod)
            return (summary.lastListened, summary.seconds)
        }
        if sort == .listened {
            return (WorkVisibility.visibleTracks(tracks()).compactMap(\.lastListenedAt).max(), 0)
        }
        return (nil, 0)
    }
    private func customOrder(_ lhs: Folder, _ rhs: Folder) -> Bool {
        lhs.position == rhs.position ? lhs.id.uuidString < rhs.id.uuidString : lhs.position < rhs.position
    }
    private func orderedFolders(from folders: [Folder]) -> [Folder] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = folders.filter { needle.isEmpty || $0.name.localizedStandardContains(needle) || searchIndex.value[$0.id]?.localizedStandardContains(needle) == true }
        if sort == .random {
            return CollectionMemberSort.randomized(matching, seed: UInt64(randomSeedText) ?? 42)
        }
        return matching.sorted { lhs, rhs in
            if sort == .custom { return customOrder(lhs, rhs) }
            if sort == .name {
                let comparison = lhs.name.localizedStandardCompare(rhs.name)
                if comparison == .orderedSame { return customOrder(lhs, rhs) }
                return descending ? comparison == .orderedDescending : comparison == .orderedAscending
            }
            let left = sort == .updated ? lhs.updated : (sort == .created ? lhs.created : lhs.listened)
            let right = sort == .updated ? rhs.updated : (sort == .created ? rhs.created : rhs.listened)
            if left == nil && right != nil { return false }
            if left != nil && right == nil { return true }
            if left == right { return customOrder(lhs, rhs) }
            return descending ? left! > right! : left! < right!
        }
    }
}

private struct FolderOrderSheet: View {
    let kind: CollectionKind
    @State var folders: [CollectionsView.Folder]
    var allowsRemoval = false
    let onSaved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var selected = Set<UUID>()
    @State private var removed = Set<UUID>()
    @State private var confirmsRemove = false
    @State private var error: String?

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    ForEach(folders.filter { !removed.contains($0.id) }) { folder in
                        Button {
                            guard allowsRemoval else { return }
                            if selected.contains(folder.id) { selected.remove(folder.id) } else { selected.insert(folder.id) }
                        } label: {
                            HStack {
                                Text(folder.name).foregroundStyle(theme.palette.primaryText).frame(maxWidth: .infinity, alignment: .leading)
                                if allowsRemoval { Image(systemName: selected.contains(folder.id) ? "checkmark.circle.fill" : "circle") }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }.onMove { offsets, destination in
                        var visible = folders.filter { !removed.contains($0.id) }
                        visible.move(fromOffsets: offsets, toOffset: destination)
                        var next = 0
                        for index in folders.indices where !removed.contains(folders[index].id) { folders[index] = visible[next]; next += 1 }
                    }
                } footer: { Text("拖动右侧手柄调整顺序，保存后生效；取消保留原顺序。") }
                    .listRowBackground(theme.editorSurface)
                if allowsRemoval {
                    Button("删除所选（\(selected.count)）", role: .destructive) { confirmsRemove = true }.disabled(selected.isEmpty)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.environment(\.editMode, .constant(.active))
                .font(.subheadline).textCase(nil).listSectionSpacing(16)
                .scrollContentBackground(.hidden).background { AppAtmosphere() }.tint(theme.palette.accent)
                .confirmationDialog("删除所选\(kind.title)？", isPresented: $confirmsRemove, titleVisibility: .visible) {
                    Button("标记删除", role: .destructive) { removed.formUnion(selected); selected = [] }
                    Button("取消", role: .cancel) { }
                } message: { Text("保存后仅删除文件夹及成员引用，作品、音轨和媒体保留。取消本页不会删除。") }
                .styledNavigationTitle(allowsRemoval ? "管理\(kind.title)" : "调整\(kind.title)顺序")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            do {
                                try CollectionStore.manageFolders(ids: folders.map(\.id), removing: removed, kind: kind, context: context)
                                onSaved(); dismiss()
                            } catch { self.error = "未能保存顺序，请重试。\n\(error.localizedDescription)" }
                        }
                    }
                }
        }
    }
}
