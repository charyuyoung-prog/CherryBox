import SwiftUI
import SwiftData
import UIKit

struct LibraryView: View {
    @Binding var importedWork: Work?
    var categoryFilter: LibraryCategoryFilter? = nil
    var openRosterRequest: Int = 0
    var openRosterCategory: LibraryTab = .characters
    @State private var preparedPeople = PreparedPeople()
    @State private var preparedListening = PreparedListening()
    @State private var navigation = LibraryNavigation()
    @Environment(LibraryNavigation.self) private var parentNavigation: LibraryNavigation?
    @State private var category: LibraryTab = .works
    @State private var categoryCoverSeed: UInt64 = .random(in: .min ... .max)
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @State private var quickPlayback = RosterQuickPlayback()
    @State private var workActionsID: UUID?
    @State private var requestedWorkPlayback: UUID?
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @AppStorage("roster.displayMode") private var detailCharacterMode: LibraryDisplayMode = .grid
    @AppStorage("roster.favoritesOnly") private var rosterFavoritesOnly = false
    @AppStorage(LibraryAudioFilter.selectionKey) private var audioFilter: LibraryAudioFilter = .all
    @AppStorage(LibraryAudioFilter.defaultHideWithoutAudioKey) private var defaultHideWithoutAudio = false
    @State private var appliedAudioDefault = false
    @State private var rosterTags: [PickTagCategory: Set<String>] = [:]
    @AppStorage("roster.sort") private var rosterSort: PickRosterSort = .random
    @AppStorage("roster.descending") private var rosterDescending = true
    @AppStorage("roster.randomSeed") private var rosterRandomSeedText = "42"
    private var librarySection: LibraryCategory { category == .circles ? .circles : .actors }
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticPeople: [PickEntry] = []
    @AppStorage("library.randomSeed") private var libraryRandomSeedText = "42"
    @AppStorage("library.index.sort") private var indexSort: LibrarySort = .title
    @AppStorage("library.index.descending") private var indexDescending = false
    @AppStorage("library.displayMode") private var detailWorkMode: LibraryDisplayMode = .compact
    @AppStorage("roster.works.displayMode") private var worksMode: LibraryDisplayMode = .grid
    @AppStorage("roster.characters.displayMode") private var charactersMode: LibraryDisplayMode = .grid
    @AppStorage("roster.cv.displayMode") private var cvMode: LibraryDisplayMode = .grid
    @AppStorage("roster.circles.displayMode") private var circlesMode: LibraryDisplayMode = .grid
    @AppStorage("library.sort") private var sort: LibrarySort = .imported
    @AppStorage("library.descending") private var descending = true
    @SceneStorage private var currentPage: Int
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var informationLoaded = false
    @State private var informationRevision: UInt64 = 0
    @State private var peopleLoaded = false
    @State private var loadedMetadataSnapshots: [HomeGreetingCatalog.Snapshot]? = nil
    @AppStorage("library.cv.showsCharacters") private var cvShowsCharacters = false
    @AppStorage("library.circle.showsCharacters") private var circleShowsCharacters = false
    private var categoryShowsCharacters: Bool {
        get {
            guard let categoryFilter else { return false }
            return categoryFilter.category == .actors ? cvShowsCharacters : circleShowsCharacters
        }
        nonmutating set {
            guard let categoryFilter else { return }
            if categoryFilter.category == .actors { cvShowsCharacters = newValue }
            else if categoryFilter.category == .circles { circleShowsCharacters = newValue }
        }
    }
    private var isCVDetail: Bool {
        categoryFilter?.category == .actors && categoryFilter?.isUnassigned == false
    }
    @State private var showsSupporting = false
    @State private var guestWorkIDs = ObservedPreparation(Set<UUID>())
    @State private var supportingSort: LibrarySort = .imported
    @State private var supportingDescending = true
    private var viewingSupporting: Bool { isCVDetail && !categoryShowsCharacters && showsSupporting }
    private var workSort: LibrarySort { viewingSupporting ? supportingSort : sort }
    @State private var showingAuthorStatistics = false
    @State private var showingAuthorSpending = false
    @State private var unreadableSources = 0
    @State private var showingFileImporter = false
    @State private var expandedSearches = Set<LibraryTab>()
    @State private var searchQueries: [LibraryTab: String] = [:]
    @State private var trackSearchIndex = ObservedPreparation([UUID: String]())
    @State private var fieldMatches: WorkFieldMatches?
    @State private var localAudioMatches: (request: LocalAudioRequest, ids: Set<UUID>)?
    private var searchScope: LibraryTab { category == .characters ? .works : category }
    private var showingSearch: Bool { categoryFilter == nil && expandedSearches.contains(searchScope) }
    private var query: String {
        get { searchQueries[searchScope, default: ""] }
        nonmutating set { searchQueries[searchScope] = newValue }
    }

    private nonisolated struct WorkFieldRequest: Equatable, Sendable {
        let needle: String
        let revision: UInt64
    }

    private struct WorkFieldMatches {
        let request: WorkFieldRequest
        let ids: Set<UUID>
    }

    private struct LocalAudioRequest: Equatable {
        let filter: LibraryAudioFilter
        let revision: UInt64
        let active: Bool
    }

    private var localAudioRequest: LocalAudioRequest? {
        guard audioFilter.checksLocalAudio else { return nil }
        return LocalAudioRequest(filter: audioFilter, revision: informationRevision, active: scenePhase == .active)
    }

    private var workFieldRequest: WorkFieldRequest {
        WorkFieldRequest(needle: showingWorks && !categoryShowsCharacters
            ? LibraryWorkInfo.searchText(query.trimmingCharacters(in: .whitespacesAndNewlines)) : "",
            revision: informationRevision)
    }

    private func toggleSearch() {
        if showingSearch {
            expandedSearches.remove(searchScope)
            query = ""
            searchFocused = false
        } else {
            expandedSearches.insert(searchScope)
            searchFocused = true
        }
    }
    @State private var showingSort = false
    @State private var showingDateFilter = false
    @State private var dateRange = RosterDateRange()
    @State private var showingFilters = false
    @State private var showingTagLibrary = false
    @State private var showingCategoryCover = false
    @State private var showingPick = false
    @State private var showingCategoryOptions = false
    @State private var afterCategoryOptions: (() -> Void)?
    @State private var showingBatchContributors = false
    @State private var showingPageJump = false
    @State private var pageInput = ""
    @State private var jumpError: String?
    @FocusState private var searchFocused: Bool
    private var pageSize: Int { BrowsePageSettings.normalized(itemsPerPage) }

    init(importedWork: Binding<Work?>, categoryFilter: LibraryCategoryFilter? = nil, openRosterRequest: Int = 0, openRosterCategory: LibraryTab = .characters, navigation: LibraryNavigation? = nil) {
        _importedWork = importedWork
        self.categoryFilter = categoryFilter
        self.openRosterRequest = openRosterRequest
        self.openRosterCategory = openRosterCategory
        if let navigation { _navigation = State(initialValue: navigation) }
        let pageKey = categoryFilter.map { "library.page.\($0.category.rawValue).\($0.coverName)" } ?? "library.page"
        _currentPage = SceneStorage(wrappedValue: 1, pageKey)
    }

    var body: some View {
        Group {
            if categoryFilter == nil {
                LibraryNavigationStack(navigation: navigation) {
                    browserContent
                }
                .id(openRosterRequest)
                .allowsHitTesting(!showingPick)
                .accessibilityHidden(showingPick)
                .overlay {
                    if showingPick {
                        LibraryNavigationStack {
                            RosterPickPage { setPickPresented(false) }
                        }
                        .toolbar(.hidden, for: .tabBar)
                        .compositingGroup()
                        .transition(.opacity)
                        .zIndex(1)
                    }
                }
            } else {
                browserContent
            }
        }
    }

    private func setPickPresented(_ presented: Bool) {
        withAnimation(.easeInOut(duration: 0.28)) {
            showingPick = presented
        }
    }

    private func browserNavigation(eligible: [Work], page: BrowsePage<Work>, countText: String) -> some View {
        ZStack {
            HomeAtmosphere()
            libraryScrollView(eligible: eligible, page: page, countText: countText)
                .allowsHitTesting(quickPlayback.choices.isEmpty && !showingDateFilter && workActionsID == nil)
                .accessibilityHidden(!quickPlayback.choices.isEmpty || showingDateFilter || workActionsID != nil)
        }
        .overlay {
            if showingDateFilter {
                RosterDatePicker(selection: dateRange, title: "选择年月", dismiss: { showingDateFilter = false }) {
                    dateRange = $0; showingDateFilter = false
                }
            }
        }
        .overlay {
            if !quickPlayback.choices.isEmpty {
                RosterQuickPlaybackPicker(choices: quickPlayback.choices, information: information,
                                          queuedIDs: Set(player.pendingItems.filter { $0.kind == .work }.map(\.id)),
                                          dismiss: quickPlayback.dismissQuickPlaybackPicker, select: startQuickPlayback,
                                          enqueue: { quickPlayback.enqueueQuickPlaybackChoices($0, player: player, context: context) })
            }
        }
        .overlay {
            if let id = workActionsID {
                RosterWorkPlaybackActions(dismiss: { workActionsID = nil }, play: {
                    workActionsID = nil
                    requestedWorkPlayback = id
                }, enqueue: {
                    workActionsID = nil
                    if let work = works.first(where: { $0.id == id }) {
                        quickPlayback.error = player.enqueueWork(work)
                    }
                })
            }
        }
        .onChange(of: requestedWorkPlayback) {
            guard let id = requestedWorkPlayback else { return }
            requestedWorkPlayback = nil
            startQuickPlayback(id)
        }
        .alert("播放队列", isPresented: Binding(
            get: { quickPlayback.error != nil }, set: { if !$0 { quickPlayback.error = nil } }
        )) { Button("好", role: .cancel) { quickPlayback.error = nil } }
        message: { Text(quickPlayback.error ?? "") }
        .onDisappear { quickPlayback.cancelQuickPlayback() }
        .styledNavigationTitle(categoryFilter?.name ?? "")
        .toolbar(categoryFilter == nil ? .hidden : .visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(theme.palette.primaryText)
        .toolbar {
            if categoryFilter != nil {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) { categoryToolbarButtons }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { categoryToolbarButtons }
                }
            }
        }
        .sheet(isPresented: $showingCategoryCover) {
            if let filter = categoryFilter { CategoryCoverPicker(filter: filter, works: authorWorks, information: information) }
        }
    }

    private var categoryToolbarButtons: some View {
        HStack(spacing: layout.visual(8)) {
            Button {
                showingCategoryOptions = true
            } label: {
                RosterToolIcon(symbol: "ellipsis")
            }
            .accessibilityLabel("更多操作")
            .compactOptionPopoverAnchor(isPresented: $showingCategoryOptions) {
                CompactOptionPopover(rowCount: 3, dividerCount: 1, width: 180) {
                    CompactOptionRow(title: categoryShowsCharacters ? "按作品显示" : "按角色显示",
                                     symbol: categoryShowsCharacters ? "square.grid.2x2" : "person.crop.rectangle") {
                        closeCategoryOptions {
                            categoryShowsCharacters.toggle()
                            showsSupporting = false
                            dateRange = RosterDateRange()
                            currentPage = 1
                        }
                    }
                    CompactOptionDivider()
                    CompactOptionRow(title: "批量填写" + (categoryFilter?.category == .circles ? "社团" : "CV"), symbol: "plus") {
                        closeCategoryOptions { showingBatchContributors = true }
                    }.disabled(!informationLoaded)
                    CompactOptionRow(title: "更换封面", symbol: "photo") {
                        closeCategoryOptions { showingCategoryCover = true }
                    }.disabled(!informationLoaded)
                }
                .onDisappear {
                    let action = afterCategoryOptions
                    afterCategoryOptions = nil
                    action?()
                }
            }
            Button {
                withTransaction(playerPopupTransaction) {
                    if categoryShowsCharacters { detailCharacterMode = detailCharacterMode.next }
                    else { detailWorkMode = detailWorkMode.next }
                }
            } label: {
                RosterToolIcon(symbol: categoryShowsCharacters ? rosterMode.symbol : mode.symbol)
            }
            .accessibilityLabel("展示方式：\(categoryShowsCharacters ? rosterMode.title : mode.title)")
            .accessibilityHint("切换为\(categoryShowsCharacters ? rosterMode.next.title : mode.next.title)")
        }.buttonStyle(.plain).fixedSize()
    }

    private func closeCategoryOptions(then action: @escaping () -> Void) {
        afterCategoryOptions = action
        showingCategoryOptions = false
    }

    private struct MetadataRequest: Equatable {
        let snapshots: [HomeGreetingCatalog.Snapshot]
        let needsPeople: Bool
    }

    private func browserUpdates(eligible: [Work], page: BrowsePage<Work>, countText: String, favoriteIDs: Set<UUID>) -> some View {
        let request = MetadataRequest(snapshots: works.map(HomeGreetingCatalog.Snapshot.init),
                                      needsPeople: categoryShowsCharacters || filtersWithoutCharacters || (categoryFilter == nil
                                        && (category == .characters || showingTagLibrary || (category == .works && showingSearch))))
        return browserNavigation(eligible: eligible, page: page, countText: countText)
        .onAppear {
            if indexSort == .released || indexSort == .purchased { indexSort = .title }
            if !supportsRoleSearch && audioFilter == .withoutCharacters { audioFilter = .all }
            // 每次 App 会话首次打开主花名册时应用默认值；之后仍允许临时切换来源筛选。
            if categoryFilter == nil, !appliedAudioDefault {
                appliedAudioDefault = true
                if defaultHideWithoutAudio { audioFilter = .nonArchive }
            }
        }
        .resolveStoryFavorites(works)
        .task(id: request) {
            let sameSources = loadedMetadataSnapshots == request.snapshots
            // 分类／底栏切回不清空已完成的结果；只有资料变化或缺少所需结果才加载。
            guard !sameSources || !informationLoaded || (request.needsPeople && !peopleLoaded) else { return }
            let trace = PerformanceTrace.begin(.rosterLoad, count: request.snapshots.count)
            defer { trace.end() }
            if !sameSources { informationLoaded = false }
            let loaded = await HomeGreetingCatalog.shared.load(request.snapshots,
                includingPeople: request.needsPeople, includingInformation: true)
            guard !Task.isCancelled else { return }
            if request.needsPeople {
                sources = loaded.sources
                automaticPeople = loaded.automatic
            } else if !sameSources {
                sources = []
                automaticPeople = []
            }
            unreadableSources = loaded.unreadableSources
            information = loaded.information
            informationRevision &+= 1
            peopleLoaded = request.needsPeople || (sameSources && peopleLoaded)
            loadedMetadataSnapshots = request.snapshots
            informationLoaded = true
            clampPage()
        }
        .task(id: workFieldRequest) {
            let request = workFieldRequest
            guard !request.needle.isEmpty else { fieldMatches = nil; return }
            do { try await Task.sleep(for: .milliseconds(90)) }
            catch { return }
            let summaries = information
            let search = Task.detached(priority: .userInitiated) {
                var ids = Set<UUID>()
                for (id, summary) in summaries {
                    guard !Task.isCancelled else { break }
                    if summary.searchableFields.range(of: request.needle, options: .literal) != nil { ids.insert(id) }
                }
                return ids
            }
            let ids = await withTaskCancellationHandler(operation: { await search.value }, onCancel: { search.cancel() })
            guard !Task.isCancelled, request == workFieldRequest else { return }
            fieldMatches = WorkFieldMatches(request: request, ids: ids)
            clampPage()
        }
        .task(id: localAudioRequest) {
            guard let request = localAudioRequest, request.active else { return }
            do {
                let ids = try await TrackStore.localAudioMatches(in: works, missingOnly: request.filter == .missingAudio)
                guard !Task.isCancelled, request == localAudioRequest else { return }
                localAudioMatches = (request, ids)
                clampPage()
            } catch is CancellationError { }
            catch { }
        }
        .prepareListening(preparedListening, works: activeSort.wrappedValue == .totalListening || activeSort.wrappedValue == .listened ? works : [],
                          range: activeSort.wrappedValue == .totalListening ? dateRange : RosterDateRange())
        .preparePeople(preparedPeople, automatic: automaticPeople, sources: sources, profiles: profiles)
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: sort) { currentPage = 1; dateRange = RosterDateRange() }
        .onChange(of: indexSort) { dateRange = RosterDateRange() }
        .onChange(of: dateRange) { currentPage = 1 }
        .onChange(of: rosterFavoritesOnly) { currentPage = 1 }
        .onChange(of: audioFilter) { currentPage = 1 }
        // 取消最爱时，当前页可能已经没有故事。
        .onChange(of: favoriteIDs) { clampPage() }
        .onChange(of: preparedPeople.associatedWorkIDs) {
            if filtersWithoutCharacters { clampPage() }
        }
        .onChange(of: libraryRandomSeedText) { currentPage = 1 }
        .onChange(of: descending) { currentPage = 1 }
        .onChange(of: works.count) { clampPage() }
        .onChange(of: importedWork?.id, initial: true) {
            if let id = importedWork?.id {
                currentPage = 1; navigation.path.append(LibraryRoute.work(id)); importedWork = nil
            }
        }
        .onChange(of: categoryShowsCharacters) { quickPlayback.cancelQuickPlayback() }
        .onChange(of: rosterSort) { rosterDescending = rosterSort.defaultDescending; dateRange = RosterDateRange() }
        .onChange(of: openRosterRequest, initial: true) {
            guard categoryFilter == nil, openRosterRequest > 0 else { return }
            if showingPick { setPickPresented(false) }
            navigation.popToRoot()
            selectCategory(openRosterCategory)
            searchQueries.removeAll(); expandedSearches.removeAll()
            rosterTags.removeAll(); currentPage = 1
        }
        .sheet(isPresented: $showingBatchContributors) {
            let kind: ContributorRenameStore.Kind = (categoryFilter?.category ?? librarySection) == .circles ? .circle : .cv
            let name = categoryFilter?.batchContributorName ?? ""
            LibraryNavigationStack {
                WorkStatisticsBatchEditor(contributorKind: kind,
                                          membershipName: name.isEmpty ? nil : name,
                                          memberIDs: Set(authorWorks.map(\.id)),
                                          excludedWorkIDs: supportingMembershipIDs)
            }
        }
        .sheet(isPresented: $showingTagLibrary) {
            PickTagLibraryView(entries: preparedPeople.entries)
        }
        .onAppear {
            clampPage()
            if let stored = UserDefaults.standard.string(forKey: "roster.sort"), PickRosterSort(rawValue: stored) == nil {
                rosterSort = .random
            }
            if UserDefaults.standard.object(forKey: "roster.descending") == nil {
                rosterDescending = rosterSort.defaultDescending
            }
        }
    }

    private var searchWorkIDs: [UUID] {
        showingSearch && showingWorks && !categoryShowsCharacters ? works.map(\.id) : []
    }

    private func prepareTrackSearch() -> [UUID: String] {
        guard showingSearch, showingWorks, !categoryShowsCharacters else { return [:] }
        return CollectionSearch.index(works: works)
    }

    private struct CreditRequest: Equatable {
        let actor: String
        let workIDs: [UUID]
    }

    private var guestRequest: CreditRequest {
        CreditRequest(actor: isCVDetail ? categoryFilter?.name ?? "" : "", workIDs: isCVDetail ? works.map(\.id) : [])
    }

    private func guestMembership() -> Set<UUID> {
        guard let filter = categoryFilter, isCVDetail else { return [] }
        let actor = PickCatalog.normalized(filter.name)
        var matches = Set<UUID>()
        for work in works where work.guestCVNames != nil || work.seriesGuestCVNames != nil {
            let names = WorkSupportingCast.guestNames(manual: work.guestCVNames, automatic: work.seriesGuestCVNames,
                                                      excluding: [])
            if names.contains(where: { PickCatalog.normalized($0) == actor }) { matches.insert(work.id) }
        }
        return matches
    }

    private var browserContent: some View {
        let needsWorks = categoryFilter != nil || category != .characters
        let favoriteIDs = activeFavoriteWorkIDs
        // 列表、数量和分页共用筛选结果；不为计数再筛选／排序一次。
        let eligible = needsWorks ? eligibleWorks(favoriteIDs: favoriteIDs) : works
        let ordered = showingWorks && !categoryShowsCharacters ? orderedWorks(from: eligible) : []
        let page = BrowsePage(ordered, page: currentPage, size: pageSize)
        let countText = needsWorks ? resultCountText(eligible: eligible, orderedCount: ordered.count) : ""
        return browserUpdates(eligible: eligible, page: page, countText: countText, favoriteIDs: favoriteIDs)
        .prepareObserved(trackSearchIndex, input: searchWorkIDs, producer: prepareTrackSearch)
        .prepareObserved(guestWorkIDs, input: guestRequest, producer: guestMembership)
        .workImportFlow(isPresented: $showingFileImporter) { work in
            selectCategory(.works)
            searchQueries[.works] = ""
            currentPage = 1
            importedWork = work
        }
        .alert("跳转到指定页", isPresented: $showingPageJump) {
            TextField("页数", text: $pageInput).keyboardType(.numberPad)
            Button("取消", role: .cancel) { }
            Button("前往") {
                guard let targetPage = Int(pageInput.trimmingCharacters(in: .whitespaces)),
                      (1...page.count).contains(targetPage) else {
                    jumpError = "请输入 1 到 \(page.count) 之间的整数。"
                    return
                }
                currentPage = targetPage
            }
        } message: { Text("共 \(page.count) 页") }
        .alert("页数不正确", isPresented: Binding(
            get: { jumpError != nil }, set: { if !$0 { jumpError = nil } }
        )) { Button("好", role: .cancel) { jumpError = nil } }
        message: { Text(jumpError ?? "") }
    }

    private func libraryScrollView(eligible: [Work], page: BrowsePage<Work>, countText: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if categoryFilter == nil {
                        heading
                        categories.padding(.top, layout.visual(AppLayout.browserRowSpacing))
                    }

                    if isCVDetail && !categoryShowsCharacters {
                        Picker("出演身份", selection: $showsSupporting) {
                            Text("主演作品").tag(false)
                            Text("助演作品").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.bottom, layout.visual(12))
                        .onChange(of: showsSupporting) {
                            currentPage = 1
                            dateRange = RosterDateRange()
                            quickPlayback.cancelQuickPlayback()
                        }
                    }
                    if categoryFilter != nil && informationLoaded && !viewingSupporting {
                        authorStatistics.padding(.bottom, 16)
                    }
                    if showingSearch { searchField.padding(.top, 8) }
                    Color.clear.frame(height: 0).id("libraryTop")
                    ZStack(alignment: .topLeading) {
                        categoryContent(eligible: eligible, page: page, countText: countText, proxy: proxy)
                            .browsePageTransition(page: categoryFilter == nil ? currentPage : 1) {}
                            .id(category)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: category)
                .padding(.horizontal, layout.pageInset)
                .padding(.top, layout.visual(categoryFilter == nil ? 16 : 8)).padding(.bottom, layout.visual(24))
                .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
            }
            .onChange(of: currentPage) {
                guard categoryFilter == nil else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    proxy.scrollTo("libraryTop", anchor: .top)
                }
            }
            .browsePageTransition(page: categoryFilter == nil ? 1 : currentPage) { proxy.scrollTo("libraryTop", anchor: .top) }
        }
    }

    private func categoryContent(eligible: [Work], page: BrowsePage<Work>, countText: String, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if categoryFilter == nil && category != .characters {
                controls(countText: countText).padding(.vertical, layout.browserControlsSpacing)
            } else if !categoryShowsCharacters && (categoryFilter != nil || category != .characters) {
                controls(countText: countText).padding(.bottom, layout.visual(10))
            }
            if showsCharacterCards {
                PickCatalogView(preparedCatalog: PreparedPickCatalog(entries: automaticPeople, sources: sources,
                                                                     loading: !informationLoaded || !peopleLoaded, unreadable: unreadableSources),
                                sharedPeople: preparedPeople, onQuickPlay: beginQuickPlayback, query: query,
                                rosterMode: rosterMode, dateRange: dateRange, onDateFilter: { showingDateFilter = true }, workInformation: information,
                                workScopeIDs: categoryShowsCharacters ? Set(authorWorks.map(\.id)) : nil,
                                roleCVFilter: categoryShowsCharacters && categoryFilter?.category == .actors && categoryFilter?.isUnassigned == false ? categoryFilter?.name : nil,
                                favoritesOnly: rosterFavoritesOnly,
                                favoriteFilter: $rosterFavoritesOnly,
                                rosterTags: $rosterTags, rosterSort: $rosterSort, rosterDescending: $rosterDescending,
                                randomSeed: rosterRandomSeed, audioFilter: audioFilter,
                                audioMatchingWorkIDs: audioFilter == .all ? nil : Set(works.filter { matchesAudio($0) }.map(\.id)),
                                onPageChange: { proxy.scrollTo("libraryTop", anchor: .top) })
                    .padding(.top, layout.browserControlsSpacing)
            } else if works.isEmpty {
                ContentUnavailableView {
                    Label("还没有作品", systemImage: "square.grid.2x2")
                        .foregroundStyle(theme.palette.primaryText)
                } description: {
                    Text(categoryFilter == nil && category == .works
                         ? "点击右上角加号添加作品。"
                         : "前往「作品」页或「设定 → 数据存储与备份 → 添加作品」。")
                        .foregroundStyle(theme.palette.secondaryText)
                }
            } else if !informationLoaded || (supportsRoleSearch && !peopleLoaded && !query.isEmpty)
                || (audioFilter.checksLocalAudio && localAudioMatches?.request != localAudioRequest)
                || (filtersWithoutCharacters && (!peopleLoaded || !preparedPeople.ready)) {
                ProgressView("正在读取本地资料…").frame(maxWidth: .infinity).padding(.vertical, layout.visual(32))
            } else if eligible.isEmpty && (rosterFavoritesOnly || audioFilter != .all) {
                ContentUnavailableView("没有符合条件的作品", systemImage: "line.3.horizontal.decrease",
                    description: Text("试试调整作品或最爱人物筛选。"))
            } else if !showingWorks {
                LibraryCategoryBrowser(category: librarySection, works: eligible, information: information,
                                       query: query, mode: mode, sort: indexSort, descending: indexDescending,
                                       informationRevision: informationRevision, coverSeed: categoryCoverSeed,
                                       randomSeed: libraryRandomSeed, dateRange: dateRange,
                                       onPageChange: { proxy.scrollTo("libraryTop", anchor: .top) })
                    .padding(.top, 0)
            } else if page.items.isEmpty {
                if !workFieldRequest.needle.isEmpty, fieldMatches?.request != workFieldRequest {
                    ProgressView("正在搜索作品资料…").frame(maxWidth: .infinity).padding(.vertical, layout.visual(32))
                } else {
                    if isCVDetail && query.isEmpty {
                        ContentUnavailableView(viewingSupporting ? "暂无助演作品" : "暂无主演作品",
                                               systemImage: "square.grid.2x2")
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            } else {
                workPage(page.items)
                pager(page)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func beginQuickPlayback(_ ids: [UUID]) {
        quickPlayback.beginQuickPlayback(ids, resumesPlayback: resumesPlayback, player: player, context: context)
    }

    private func startQuickPlayback(_ id: UUID) {
        quickPlayback.startQuickPlayback(id, resumesPlayback: resumesPlayback, player: player, context: context)
    }

    private var showsCharacterCards: Bool { categoryShowsCharacters || (categoryFilter == nil && category == .characters) }
    private var showingWorks: Bool { categoryFilter != nil || category == .works }
    private var filtersWithoutCharacters: Bool { supportsRoleSearch && audioFilter == .withoutCharacters }
    private var supportsRoleSearch: Bool { categoryFilter == nil && category == .works }
    private var libraryRandomSeed: UInt64 { UInt64(libraryRandomSeedText) ?? 42 }
    private var favoriteWorkIDs: Set<UUID> {
        Set(works.filter(\.favorite).map(\.id))
    }
    private var activeFavoriteWorkIDs: Set<UUID> {
        rosterFavoritesOnly && (categoryFilter != nil || category != .characters) ? favoriteWorkIDs : []
    }
    private func matchesAudio(_ work: Work, hasCharacters: Bool = true) -> Bool {
        if audioFilter.checksLocalAudio {
            return localAudioMatches?.request == localAudioRequest && localAudioMatches?.ids.contains(work.id) == true
        }
        return audioFilter.matches(audioCount: work.audioCount, fileCount: work.fileCount,
                                   hasOpenListSource: work.openListSource != nil, hasCharacters: hasCharacters)
    }

    private func eligibleWorks(favoriteIDs: Set<UUID>) -> [Work] {
        if filtersWithoutCharacters && (!informationLoaded || !peopleLoaded || !preparedPeople.ready) { return [] }
        let associatedIDs = preparedPeople.associatedWorkIDs
        guard audioFilter != .all || rosterFavoritesOnly || dateRange.isActive else { return works }
        return works.filter {
            !$0.isDeleted && matchesDateRange($0) && matchesAudio($0, hasCharacters: associatedIDs.contains($0.id))
                && (!rosterFavoritesOnly || favoriteIDs.contains($0.id))
        }
    }
    private var activeSort: Binding<LibrarySort> {
        if viewingSupporting { return $supportingSort }
        return showingWorks ? $sort : $indexSort
    }
    private var activeDescending: Binding<Bool> {
        if viewingSupporting { return $supportingDescending }
        return showingWorks ? $descending : $indexDescending
    }

    private var heading: some View {
        RosterPageHeading(toolSpacing: 2) {
            RosterPageTitle(title: "花名册")
        } tools: {
            if categoryFilter == nil {
                Button { setPickPresented(true) } label: {
                    RosterToolIcon(symbol: "sparkles")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开 FLOW")
            }
            if category == .works {
                Button { showingFileImporter = true } label: {
                    RosterToolIcon(symbol: "plus")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加作品")
                .accessibilityHint("从文件添加，或先建一个档案")
            }
            if category == .actors || category == .circles {
                Button { showingBatchContributors = true } label: { RosterToolIcon(symbol: "plus") }
                    .buttonStyle(.plain).disabled(!informationLoaded)
                    .accessibilityLabel("批量填写" + (category == .actors ? "CV" : "社团"))
            }
            if categoryFilter == nil && category == .characters {
                Button { showingTagLibrary = true } label: {
                    RosterToolIcon(symbol: "tag")
                }.buttonStyle(.plain).disabled(!informationLoaded)
                    .accessibilityLabel("管理标签库")
            }
            Button(action: toggleSearch) {
                RosterToolIcon(symbol: showingSearch ? "xmark" : "magnifyingglass", active: showingSearch)
            }.buttonStyle(.plain).foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel(showingSearch ? "关闭搜索" : "搜索\(searchDescription)")
            Button { headingMode.wrappedValue = headingMode.wrappedValue.next } label: {
                RosterToolIcon(symbol: headingMode.wrappedValue.symbol)
            }.buttonStyle(.plain)
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("展示方式：\(headingMode.wrappedValue.title)")
                .accessibilityHint("切换为\(headingMode.wrappedValue.next.title)")
        }

    }

    private var rosterRandomSeed: Binding<UInt64> {
        Binding(get: { UInt64(rosterRandomSeedText) ?? 42 }, set: { rosterRandomSeedText = String($0) })
    }

    private var mode: LibraryDisplayMode { categoryFilter == nil ? headingMode.wrappedValue : detailWorkMode }
    private var rosterMode: LibraryDisplayMode { categoryFilter == nil ? charactersMode : detailCharacterMode }

    private var headingMode: Binding<LibraryDisplayMode> {
        switch category {
        case .works: $worksMode
        case .characters: $charactersMode
        case .actors: $cvMode
        case .circles: $circlesMode
        }
    }

    @ViewBuilder
    private var categories: some View {
        if theme == .night {
            primaryCategories.padding(4)
                .background {
                    NightReferenceGlass(radius: 28)
                        .overlay { Capsule().fill(theme.palette.backgroundBottom.opacity(0.22)) }
                }
        } else {
            primaryCategories.padding(4).homeGlass(radius: layout.visual(28), showsFlowers: false)
        }
    }

    private func selectCategory(_ option: LibraryTab) {
        guard category != option else { return }
        if option != .works && audioFilter == .withoutCharacters { audioFilter = .all }
        quickPlayback.cancelQuickPlayback()
        dateRange = RosterDateRange()
        showingDateFilter = false
        currentPage = 1
        category = option
    }

    private var primaryCategories: some View {
        HStack(spacing: layout.visual(4)) {
            ForEach(LibraryTab.allCases) { option in
                Button {
                    selectCategory(option)
                } label: {
                    Text(option.title)
                        .font(.system(.headline, design: .serif).weight(category == option ? (layout.prefersLighterInk ? .medium : .semibold) : (layout.prefersLighterInk ? .regular : .medium)))
                        .foregroundStyle(category == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, layout.visual(46)))
                        .background {
                            if category == option {
                                Capsule()
                                    .fill(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(0.18), radius: 5, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category == option ? "\(option.title)，当前分类" : option.title)
                .accessibilityAddTraits(category == option ? .isSelected : [])
            }
        }
    }

    private func resultCountText(eligible: [Work], orderedCount: Int) -> String {
        guard informationLoaded else { return "正在整理…" }
        if showingWorks { return "\(orderedCount) 部作品" }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = Set(eligible.flatMap { information[$0.id]?.categoryFilters(for: librarySection) ?? [] })
            .filter { needle.isEmpty || $0.name.localizedStandardContains(needle) }
        return "\(names.count) \(librarySection == .actors ? "位 CV" : "个社团")"
    }
    private var sortDescription: String {
        activeSort.wrappedValue == .title && !showingWorks ? "姓名" : activeSort.wrappedValue.title
    }

    private var searchDescription: String {
        if categoryFilter != nil || category != .characters {
            if supportsRoleSearch { return "作品资料、角色" }
            return showingWorks ? (categoryShowsCharacters ? "角色" : "作品资料") : librarySection.title
        }
        return "角色"
    }

    private var searchField: some View {
        RosterSearchField(prompt: "搜索\(searchDescription)",
                          query: Binding(get: { query }, set: { query = $0 }), focus: $searchFocused)
    }

    private func controls(countText: String) -> some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            Button { showingSort.toggle() } label: {
                librarySummary(countText: countText)
            }
            .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                sortingPanel
            }
            .accessibilityLabel("选择排序方式")
            .accessibilityValue("\(countText)，\(sortDescription)")
        } tools: {
            libraryTools
        }.buttonStyle(.plain)
    }

    private func librarySummary(countText: String) -> some View {
        HStack(spacing: layout.visual(4)) {
            Text(countText)
            Text("·").accessibilityHidden(true)
            Text(sortDescription)
            Image(systemName: "chevron.down").font(.caption2)
        }.font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .modifier(RosterSummaryFrame(enlarged: true))
    }

    private var libraryTools: some View {
        HStack(spacing: layout.visual(4)) {
            if activeSort.wrappedValue == .random {
                Button { libraryRandomSeedText = String(UInt64.random(in: 0...UInt64.max)) } label: {
                    RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }.accessibilityLabel("随机换一批")
            }
            if supportsDateFilter {
                Button { showingDateFilter = true } label: {
                    RosterToolIcon(symbol: "calendar", active: dateRange.isActive, subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }.accessibilityLabel("日期筛选").accessibilityValue(dateRange.title)
            }
            Button { rosterFavoritesOnly.toggle() } label: {
                RosterToolIcon(symbol: rosterFavoritesOnly ? "heart.fill" : "heart",
                               active: rosterFavoritesOnly, subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
            }
            .accessibilityLabel(showingWorks && !categoryShowsCharacters ? "最爱故事筛选" : "最爱人物筛选")
            .accessibilityValue(rosterFavoritesOnly ? "已开启" : "已关闭")
            .accessibilityAddTraits(rosterFavoritesOnly ? .isSelected : [])
            if categoryFilter == nil && category == .works {
                Button { showingFilters.toggle() } label: {
                    RosterToolIcon(symbol: "line.3.horizontal.decrease",
                                   active: audioFilter != .all,
                                   subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }
                .accessibilityLabel("作品筛选")
                .accessibilityValue(audioFilter.title)
                .popover(isPresented: $showingFilters, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                    CompactOptionPopover(rowCount: LibraryAudioFilter.workCases.count, width: 180) {
                        ForEach(LibraryAudioFilter.workCases) { option in
                            CompactOptionRow(title: option.title, selected: audioFilter == option) {
                                audioFilter = option; showingFilters = false
                            }
                        }

                    }
                }
            }
            Button { activeDescending.wrappedValue.toggle() } label: {
                RosterToolIcon(symbol: activeDescending.wrappedValue ? "arrow.down" : "arrow.up",
                               subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
            }
            .disabled(activeSort.wrappedValue == .random)
            .opacity(activeSort.wrappedValue == .random ? 0.4 : 1)
            .accessibilityLabel("切换排序方向")
            .accessibilityValue(activeSort.wrappedValue == .random ? "随机排序不适用" : (activeDescending.wrappedValue ? "降序" : "升序"))
        }.fixedSize(horizontal: true, vertical: false)
    }

    private var supportsDateFilter: Bool {
        [.released, .purchased, .totalListening, .totalSpending].contains(activeSort.wrappedValue)
    }

    private func matchesDateRange(_ work: Work) -> Bool {
        guard dateRange.isActive else { return true }
        switch activeSort.wrappedValue {
        case .released: return dateRange.matches(information[work.id]?.released)
        case .purchased, .totalSpending: return dateRange.matches(information[work.id]?.purchased)
        case .totalListening: return (preparedListening.values[work.id]?.seconds ?? 0) > 0
        default: return true
        }
    }

    private var sortingPanel: some View {
        let options = LibrarySort.allCases.filter {
            switch $0 {
            case .random, .title, .totalListening, .totalSpending: false
            case .released, .purchased: showingWorks
            case .listened: !viewingSupporting
            default: true
            }
        }
        return CompactOptionPopover(rowCount: options.count + (viewingSupporting ? 2 : 4), dividerCount: viewingSupporting ? 0 : 1) {
            sortingOption(.random)
            sortingOption(.title)
            ForEach(options) { option in
                sortingOption(option)
            }
            if !viewingSupporting {
                CompactOptionDivider()
                sortingOption(.totalListening)
                sortingOption(.totalSpending)
            }
        }
    }

    private func sortingOption(_ option: LibrarySort) -> some View {
        CompactOptionRow(title: option == .title && !showingWorks ? "姓名" : option.title,
                         selected: activeSort.wrappedValue == option) {
            activeSort.wrappedValue = option
            if option == .totalListening || option == .totalSpending { activeDescending.wrappedValue = true }
            showingSort = false
        }
    }

    private func workPage(_ items: [Work]) -> some View {
        Group {
            if mode == .list {
                LazyVStack(spacing: layout.visual(AppLayout.workListSpacing)) {
                    ForEach(items) { work in
                        workLink(work)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: layout.visual(12), alignment: .top),
                                         count: mode == .compact ? 3 : 2),
                          alignment: .leading, spacing: layout.visual(16)) {
                    ForEach(items) { workLink($0) }
                }
            }
        }
    }

    private func workLink(_ work: Work) -> some View {
        WorkLibraryCard(work: work, mode: mode, info: information[work.id], statistics: viewingSupporting ? [] : workStatistics(work),
                        spendingLine: workSort == .totalSpending ? purchaseUnit.amountLine(attributedPrice(work), prefix: "消费 ") : nil, reservesFavoriteSpace: true)
            .workPlaybackCardGesture(open: { openWorkFromCard(work.id) }, showActions: { workActionsID = work.id })
            .overlay(alignment: .topTrailing) {
                StoryFavoriteButton(work: work, cardMode: mode).padding(layout.visual(2))
            }
            .accessibilityAction(named: "快速播放") { requestedWorkPlayback = work.id }
            .accessibilityAction(named: "加入播放队列") { quickPlayback.error = player.enqueueWork(work) }
    }

    private func openWorkFromCard(_ id: UUID) {
        let stack = categoryFilter == nil ? navigation : (parentNavigation ?? navigation)
        stack.path.append(LibraryRoute.work(id))
    }

    private func workStatistics(_ work: Work) -> [String] {
        if workSort == .totalListening {
            return ["收听 \(ListeningStatistics.time((preparedListening.values[work.id]?.seconds ?? 0)))"]
        }
        if workSort == .released || workSort == .purchased {
            let label = workSort == .released ? "发售" : "购入"
            guard let date = sortDate(work) else { return ["\(label)日期未填写"] }
            return ["\(label) \(date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(Locale(identifier: "zh_CN"))))"]
        }
        return []
    }

    private func pager(_ page: BrowsePage<Work>) -> some View {
        BrowsePager(page: $currentPage, count: page.count, jump: {
            pageInput = String(page.number); showingPageJump = true
        })
    }

    private var authorWorks: [Work] {
        guard let categoryFilter else { return [] }
        return works.filter { !$0.isDeleted && categoryFilter.matches(information[$0.id]) }
    }

    private var supportingMembershipIDs: Set<UUID> {
        guard let categoryFilter, isCVDetail else { return [] }
        return Set(information.compactMap { id, info in
            categoryFilter.matches(info, supportingOnly: true) ? id : nil
        }).union(guestWorkIDs.value)
    }

    private var authorStatistics: some View {
        LibraryAuthorStatistics(works: authorWorks, information: information, category: categoryFilter?.category ?? .works,
                                showingAuthorStatistics: $showingAuthorStatistics,
                                showingAuthorSpending: $showingAuthorSpending)
    }

    private func attributedPrice(_ work: Work) -> Decimal? {
        information[work.id]?.attributedPrice(for: categoryFilter?.category ?? .works)
    }

    private func orderedWorks(from eligible: [Work]) -> [Work] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let codePrefix = needle.uppercased()
        let searchesCode = codePrefix.hasPrefix("RJ") || codePrefix.hasPrefix("BJ")
        let roleMatches = supportsRoleSearch && !needle.isEmpty
            ? matchingRoleWorkIDs(needle) : []
        let archiveMatches = fieldMatches?.request == workFieldRequest ? fieldMatches?.ids ?? [] : []
        let matching = eligible.filter { work in
            if let categoryFilter {
                let info = information[work.id]
                let leading = categoryFilter.matches(info)
                if viewingSupporting {
                    guard !leading, guestWorkIDs.value.contains(work.id) || categoryFilter.matches(info, supportingOnly: true)
                    else { return false }
                } else if !leading { return false }
            }
            return needle.isEmpty || work.displayTitle.localizedStandardContains(needle)
                || (information[work.id]?.names(for: .actors).contains { $0.localizedStandardContains(needle) } ?? false)
                || (information[work.id]?.circle.localizedStandardContains(needle) ?? false)
                || trackSearchIndex.value[work.id]?.localizedStandardContains(needle) == true
                || roleMatches.contains(work.id)
                || archiveMatches.contains(work.id)
                || (searchesCode && WorkSalesIdentityStore.identity(for: work)?.code.hasPrefix(codePrefix) == true)
        }
        let descending = activeDescending.wrappedValue
        let listening = workSort == .totalListening ? preparedListening.values.mapValues(\.seconds) : [:]
        return matching.sorted { left, right in
            let comparison: ComparisonResult
            if workSort == .random {
                let lhs = LibrarySort.randomRank(left.id.uuidString, seed: libraryRandomSeed)
                let rhs = LibrarySort.randomRank(right.id.uuidString, seed: libraryRandomSeed)
                return lhs == rhs ? left.id.uuidString < right.id.uuidString : lhs < rhs
            } else if workSort == .totalListening {
                let lhs = listening[left.id] ?? 0, rhs = listening[right.id] ?? 0
                comparison = lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
            } else if workSort == .totalSpending {
                let lhs = attributedPrice(left), rhs = attributedPrice(right)
                if (lhs != nil) != (rhs != nil) { return lhs != nil }
                comparison = lhs == rhs ? .orderedSame : (lhs! < rhs! ? .orderedAscending : .orderedDescending)
            } else if workSort == .title {
                comparison = left.displayTitle.localizedStandardCompare(right.displayTitle)
            } else {
                let lhs = sortDate(left), rhs = sortDate(right)
                if lhs == nil && rhs != nil { return false }
                if lhs != nil && rhs == nil { return true }
                comparison = lhs == rhs ? .orderedSame : (lhs! < rhs! ? .orderedAscending : .orderedDescending)
            }
            if comparison == .orderedSame { return left.id.uuidString < right.id.uuidString }
            return comparison == (descending ? .orderedDescending : .orderedAscending)
        }
    }

    private func matchingRoleWorkIDs(_ needle: String) -> Set<UUID> {
        var workIDs = Set<UUID>()
        for role in preparedPeople.entries {
            if role.name.localizedStandardContains(needle) {
                workIDs.formUnion(role.workIDs)
            } else {
                for source in role.sources where source.name.localizedStandardContains(needle) {
                    workIDs.insert(source.id)
                }
            }
        }
        return workIDs
    }
    private func sortDate(_ work: Work) -> Date? {
        switch workSort {
        case .listened: preparedListening.values[work.id]?.lastListened
        case .released: information[work.id]?.released
        case .purchased: information[work.id]?.purchased
        default: work.importedAt
        }
    }
    private func clampPage() {
        guard showingWorks else { return }
        currentPage = BrowsePage(orderedWorks(from: eligibleWorks(favoriteIDs: activeFavoriteWorkIDs)), page: currentPage, size: pageSize).number
    }
}

/// 作品、角色、CV 与社团各自保留独立入口。
enum LibraryTab: String, CaseIterable, Identifiable {
    case works, characters, actors, circles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .works: "作品"
        case .characters: "角色"
        case .actors: "CV"
        case .circles: "社团"
        }
    }
}

@MainActor @Observable final class RosterQuickPlayback {
    private(set) var choices: [PickQuickPlayback.WorkChoice] = []
    var error: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func dismissQuickPlaybackPicker() {
        choices = []
    }

    func cancelQuickPlayback() {
        dismissQuickPlaybackPicker()
        task?.cancel()
        task = nil
        error = nil
    }

    func beginQuickPlayback(_ workIDs: [UUID], resumesPlayback: Bool, player: PlaybackStore, context: ModelContext) {
        cancelQuickPlayback()
        do {
            let candidates = try PickQuickPlayback.candidates(for: workIDs, context: context)
            switch candidates.count {
            case 0: error = "这个角色没有可选的关联作品。"
            case 1: startQuickPlayback(candidates[0].id, resumesPlayback: resumesPlayback, player: player, context: context)
            default: choices = candidates
            }
        } catch {
            self.error = "未能读取关联作品，请重试。"
        }
    }

    func startQuickPlayback(_ workID: UUID, resumesPlayback: Bool, player: PlaybackStore, context: ModelContext) {
        dismissQuickPlaybackPicker()
        task?.cancel()
        error = nil
        task = Task { @MainActor [weak self] in
            let failure = await PickQuickPlayback.play(workID, resumes: resumesPlayback, player: player, context: context)
            guard !Task.isCancelled else { return }
            self?.error = failure
        }
    }

    func enqueueQuickPlaybackChoices(_ workIDs: [UUID], player: PlaybackStore, context: ModelContext) {
        do {
            let request = FetchDescriptor<Work>(predicate: #Predicate { workIDs.contains($0.id) })
            let byID = Dictionary(uniqueKeysWithValues: try context.fetch(request).map { ($0.id, $0) })
            let selected = workIDs.compactMap { byID[$0] }
            guard selected.count == workIDs.count else {
                error = "所选作品已变化，请重新选择。"
                return
            }
            if let failure = player.enqueueWorks(selected) {
                error = failure
            } else {
                dismissQuickPlaybackPicker()
            }
        } catch {
            self.error = "未能读取所选作品，请重试。"
        }
    }

}

struct RosterQuickPlaybackPicker: View {
    @Environment(\.appLayout) private var adaptive
    let choices: [PickQuickPlayback.WorkChoice]
    let information: [UUID: LibraryWorkInfo]
    let queuedIDs: Set<UUID>
    let dismiss: () -> Void
    let select: (UUID) -> Void
    let enqueue: ([UUID]) -> Void
    @AppStorage(WorkNamePrivacy.key) private var hidesWorkNames = false
    @Environment(\.appTheme) private var theme
    @State private var selectedIDs: [UUID] = []

    var body: some View {
        RosterPlaybackPanel(title: "选择播放作品", dismiss: dismiss) {
            VStack(spacing: adaptive.visual(12)) {
                ScrollView {
                    LazyVStack(spacing: adaptive.visual(4)) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                            let title = hidesWorkNames ? "作品 \(index + 1)" : choice.title
                            let isQueued = queuedIDs.contains(choice.id)
                            let order = selectedIDs.firstIndex(of: choice.id).map { $0 + 1 } ?? 0
                            HStack(spacing: adaptive.visual(6)) {
                                Button { select(choice.id) } label: {
                                    CollectionWorkLabel(title: choice.title, cover: information[choice.id]?.cover)
                                        .frame(minHeight: 64)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("播放 \(title)")

                                Button {
                                    if let position = selectedIDs.firstIndex(of: choice.id) {
                                        selectedIDs.remove(at: position)
                                    } else {
                                        selectedIDs.append(choice.id)
                                    }
                                } label: {
                                    RosterToolIcon(symbol: isQueued || order > 0 ? "checkmark" : "plus",
                                                   active: order > 0, badge: order, subdued: true)
                                }
                                .disabled(isQueued)
                                .opacity(isQueued ? 0.5 : 1)
                                .accessibilityLabel(isQueued ? "\(title) 已在队列" : (order > 0 ? "取消选择 \(title)" : "选择 \(title) 加入队列"))
                                .accessibilityValue(order > 0 ? "第 \(order) 部" : "")
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(choices.count) * 68, adaptive.popoverHeight(340, compactHeight: false)))
                Button { enqueue(selectedIDs) } label: {
                    Text("加入播放队列")
                        .font(.subheadline)
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .modifier(RosterSummaryFrame())
                }
                .disabled(selectedIDs.isEmpty)
                .opacity(selectedIDs.isEmpty ? 0.5 : 1)
            }
        }
    }
}

extension View {
    func workPlaybackCardGesture(open: @escaping () -> Void, showActions: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.4, maximumDistance: 10)
                    .exclusively(before: TapGesture())
                    .onEnded { outcome in
                        switch outcome {
                        case .first(true):
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showActions()
                        case .second:
                            open()
                        case .first(false):
                            break
                        }
                    }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
    }
}

struct RosterWorkPlaybackActions: View {
    @Environment(\.appLayout) private var adaptive
    let dismiss: () -> Void
    let play: () -> Void
    let enqueue: () -> Void

    var body: some View {
        RosterPlaybackPanel(title: "作品播放选项", maxWidth: 220, dismiss: dismiss) {
            VStack(spacing: adaptive.visual(4)) {
                CompactOptionRow(title: "快速播放", symbol: "play.fill", action: play)
                CompactOptionRow(title: "加入播放队列", symbol: "text.badge.plus", action: enqueue)
            }
        }
    }
}

struct RosterPlaybackPanel<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    var maxWidth: CGFloat = 340
    let dismiss: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            Color.black.opacity(theme == .day ? 0.20 : 0.42)
                .ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)

            content()
                .buttonStyle(.plain)
                .padding(adaptive.visual(12))
                .frame(maxWidth: maxWidth)
                .homeGlass(radius: adaptive.visual(24), showsFlowers: false)
                .background {
                    if theme == .day { HomeSettingsCardSurface(radius: adaptive.visual(24)) }
                    else { RoundedRectangle(cornerRadius: adaptive.visual(24)).fill(theme.palette.backgroundBottom) }
                }
                .padding(.horizontal, adaptive.visual(24))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape, dismiss)
        }
    }

}
