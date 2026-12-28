import SwiftUI
import SwiftData
import UIKit

/// 首页组合本地资料、共享播放器和统一的玻璃板块。
struct HomeView: View {
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @State private var quickPlayback = RosterQuickPlayback()
    @State private var workActionsID: UUID?
    @Environment(\.showPlayer) private var showPlayer
    @Environment(\.showPick) private var showPick
    @Environment(\.showWorks) private var showWorks
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var workLists: [WorkList]
    @Query private var profiles: [PickProfile]
    @AppStorage("home.ranking.spending") private var spendingRanking = false
    @AppStorage(HomeGreetingPreferences.key) private var greetingSettings = ""
    @State private var preparedPeople = PreparedPeople()
    @Environment(PlayerRecommendationIndex.self) private var recommendationIndex: PlayerRecommendationIndex?
    @State private var seriesLinks = ObservedPreparation(PlayerRecommendationIndex.Links<UUID>())
    @State private var greetingRandomID = ""
    @State private var isHomeVisible = false
    @State private var navigation = LibraryNavigation()
    @AppStorage(HomeGreetingPreferences.landscapeKey) private var landscapeGreetingSettings = ""
    @AppStorage(HomeHeaderPreferences.enabledKey) private var headerEnabled = true
    @AppStorage(HomeModulePreferences.key) private var moduleOrder = ""
    @AppStorage(HomeModulePreferences.hiddenKey) private var hiddenModules = ""
    @AppStorage(HomeFrequentWorksPreferences.key) private var frequentWorks = ""
    @State private var picks: [PickEntry] = []
    @State private var pickSources: [PickSource] = []
    @State private var peopleLoaded = false
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var purchases: PurchaseRankingView.PreparedRecords?
    @State private var tagCategory: PickTagCategory = .identity
    @ScaledMetric(relativeTo: .caption) private var invitationHeight: CGFloat = 220
    @Environment(\.playbackContentClearance) private var playbackClearance

    private var tagViewportHeight: CGFloat {
        let preferred = metrics.visual(invitationHeight)
        let visibleHeight = metrics.containerSize.height - playbackClearance
        guard visibleHeight > 0 else { return preferred }
        // 标签行保留动态字号，短屏只收紧内部滚动窗口。
        return max(AppLayout.interactionHeight, min(preferred, visibleHeight * 0.55))
    }

    @State private var dutyPickIDs: [String] = []
    @AppStorage(HomeDutySelection.key) private var savedDutySelection = ""
    @AppStorage(HomeDutySelection.reunionKey) private var savedReunionSelection = ""
    @State private var reunionWorkID: UUID?
    @State private var reunionLastListened: Date?
    @State private var dutyClockRevision = 0
    @AppStorage(HomeHeaderPreferences.titleKey) private var headerTitle = "Cherry"
    @AppStorage(HomeHeaderPreferences.greetingKey) private var headerGreeting = "欢迎回来。"
    @AppStorage(HomeHeaderPreferences.invitationKey) private var headerInvitation = "今天...想见谁呢？"
    private let recentLimit = 5
    private let dutyLimit = 5

    private var purchaseFailures: Int { purchases?.failedIDs.count ?? 0 }

    private var visiblePicks: [PickEntry] {
        let ids = Set(works.map(\.id))
        return preparedPeople.entries.filter { $0.workIDs.contains(where: ids.contains) }
    }
    private func dutyPicks(from visiblePicks: [PickEntry]) -> [PickEntry] {
        let entries = Dictionary(uniqueKeysWithValues: visiblePicks.map { ($0.id, $0) })
        return Array(dutyPickIDs.compactMap { entries[$0] }.prefix(dutyLimit))
    }
    private func refreshDutyPicks(entries: [PickEntry], force: Bool = false) {
        guard peopleLoaded, !HomeModulePreferences.hidden(hiddenModules).contains(.duty),
              Set(works.map(\.id)) == Set(pickSources.map(\.id)) else { return }
        let current = HomeDutySelection.read(savedDutySelection)
        let next = current.updated(availableIDs: entries.map(\.id), force: force)
        if dutyPickIDs != next.ids { dutyPickIDs = next.ids }
        // 按实际名单／时段比较，避免相同JSON的键顺序差异也触发偏好写入。
        if !entries.isEmpty, next != current { savedDutySelection = next.encoded }
    }
    private func refreshHomeSelections(entries: [PickEntry]) {
        refreshDutyPicks(entries: entries)
        guard peopleLoaded, !HomeModulePreferences.hidden(hiddenModules).contains(.reunion),
              Set(works.map(\.id)) == Set(pickSources.map(\.id)) else { return }

        let now = Date.now
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let linkedIDs = Set(entries.flatMap(\.leadingWorkIDs))
        var candidates: [String] = []
        var dates: [String: Date] = [:]
        for work in works where linkedIDs.contains(work.id) {
            let lastPlayback = WorkVisibility.visibleTracks(in: work).compactMap(\.lastListenedAt).max()
            let restored = WorkListeningRecord.read(work.restoredListening)?.history.lastListened
            guard let date = [lastPlayback, restored].compactMap({ $0 }).max(), date <= cutoff else { continue }
            let id = work.id.uuidString
            candidates.append(id)
            dates[id] = date
        }
        let current = HomeDutySelection.read(savedReunionSelection)
        let next = current.updated(availableIDs: candidates, at: now, limit: 1)
        let selectedID = next.ids.first
        let selectedDate = selectedID.flatMap { dates[$0] }
        reunionWorkID = selectedDate == nil ? nil : selectedID.flatMap { UUID(uuidString: $0) }
        reunionLastListened = selectedDate
        if next != current { savedReunionSelection = next.encoded }
    }
    private func displayName(_ work: Work, entries visiblePicks: [PickEntry]) -> String {
        visiblePicks.first(where: { $0.leadingWorkIDs.contains(work.id) })?.name ?? (hideWorkNames ? "" : work.displayTitle)
    }

    var body: some View {
        // 各模块共用本次合并结果，不在每个卡片与标题里重复整理全体人物。
        let visiblePicks = self.visiblePicks
        let hidden = HomeModulePreferences.hidden(hiddenModules, order: moduleOrder)
        let modules = HomeModulePreferences.read(moduleOrder).filter {
            !hidden.contains($0)
                && ($0 != .greeting || hasGreeting(entries: visiblePicks))
        }
        let showsHeader = HomeModulePreferences.headerEnabled(headerEnabled, legacyHidden: hiddenModules)
        let dutyClockID = "\(isHomeVisible && scenePhase == .active)-\(dutyClockRevision)"
        LibraryNavigationStack(navigation: navigation) {
            ZStack {
                HomeAtmosphere()
                homeScroll(showsHeader: showsHeader, modules: modules, entries: visiblePicks)
                    .allowsHitTesting(workActionsID == nil)
                    .accessibilityHidden(workActionsID != nil)
            }
            .onAppear {
                guard !isHomeVisible else { return }
                isHomeVisible = true
                refreshGreetingSelection(entries: visiblePicks, refresh: true)
                refreshHomeSelections(entries: visiblePicks)
            }
            .onDisappear {
                isHomeVisible = false
                workActionsID = nil
                quickPlayback.cancelQuickPlayback()
            }
            .foregroundStyle(theme.palette.primaryText)
            .overlay {
                if !quickPlayback.choices.isEmpty {
                    RosterQuickPlaybackPicker(choices: quickPlayback.choices, information: information,
                                              queuedIDs: Set(player.pendingItems.filter { $0.kind == .work }.map(\.id)),
                                              dismiss: quickPlayback.dismissQuickPlaybackPicker,
                                              select: playHomeWork,
                                              enqueue: { quickPlayback.enqueueQuickPlaybackChoices($0, player: player, context: modelContext) })
                }
            }
            .overlay {
                if let id = workActionsID {
                    RosterWorkPlaybackActions(dismiss: { workActionsID = nil }, play: {
                        workActionsID = nil
                        playHomeWork(id)
                    }, enqueue: {
                        workActionsID = nil
                        if let work = works.first(where: { $0.id == id }) {
                            quickPlayback.error = player.enqueueWork(work)
                        }
                    })
                }
            }
            .alert("播放提示", isPresented: Binding(
                get: { quickPlayback.error != nil }, set: { if !$0 { quickPlayback.error = nil } }
            )) {
                Button("好", role: .cancel) { quickPlayback.error = nil }
            } message: { Text(quickPlayback.error ?? "") }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onChange(of: visiblePicks.map(\.id), initial: true) {
                refreshHomeSelections(entries: visiblePicks)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, isHomeVisible { refreshHomeSelections(entries: visiblePicks) }
            }
            .onChange(of: hiddenModules) { if isHomeVisible { refreshHomeSelections(entries: visiblePicks) } }
            .onChange(of: peopleLoaded) { if peopleLoaded { refreshHomeSelections(entries: visiblePicks) } }
            .task(id: dutyClockID) {
                guard isHomeVisible, scenePhase == .active else { return }
                // 只等待下一次08:30／18:30，不轮询人物资料或反复随机。
                while !Task.isCancelled {
                    guard let next = HomeDutySelection.nextRefresh(after: .now) else { return }
                    do { try await Task.sleep(for: .seconds(max(0.1, next.timeIntervalSinceNow))) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    refreshHomeSelections(entries: self.visiblePicks)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                dutyClockRevision &+= 1
                if isHomeVisible { refreshHomeSelections(entries: visiblePicks) }
            }
            .onChange(of: visiblePicks.map(\.id), initial: true) { refreshGreetingSelection(entries: visiblePicks) }
            .onChange(of: greetingSettings) { refreshGreetingSelection(entries: visiblePicks) }
            .onChange(of: landscapeGreetingSettings) { refreshGreetingSelection(entries: visiblePicks) }
            .prepareObserved(seriesLinks, input: works.map(\.id)) { [works] in
                PlayerRecommendationIndex.seriesLinks(works)
            }
            .onChange(of: seriesLinks.value, initial: true) { _, links in
                recommendationIndex?.series = links
            }
            .onChange(of: preparedPeople.entries, initial: true) { _, people in
                recommendationIndex?.updateLeads(people)
            }
            .preparePeople(preparedPeople, automatic: picks, sources: pickSources, profiles: profiles)
            .task(id: works.map { HomeGreetingCatalog.Snapshot($0) }) {
                let trace = PerformanceTrace.begin(.homeLoad, count: works.count)
                defer { trace.end() }
                let entries = works.map { HomeGreetingCatalog.Snapshot($0) }
                // 与问候设置共享来源和自动人物，不再单独解析全库音轨标签。
                let result = await HomeGreetingCatalog.shared.load(entries, includingInformation: true)
                guard !Task.isCancelled else { return }
                let worker = Task.detached(priority: .userInitiated) {
                    let trace = PerformanceTrace.begin(.homePrepare, count: result.sources.count)
                    defer { trace.end() }
                    var info: [UUID: LibraryWorkInfo] = [:]
                    var memberships = PlayerRecommendationIndex.Memberships()
                    var purchases: [PurchaseRecord] = []
                    for source in result.sources {
                        if Task.isCancelled { break }
                        let purchase = PurchaseRecord(id: source.id, overview: source.overview, source: source,
                            preparedInformation: result.information[source.id])
                        // 列表／首页共享摘要，避免跨入口再算相同CV与日期。
                        info[source.id] = purchase.info
                        memberships.add(source.id, info: purchase.info)
                        purchases.append(purchase)
                    }
                    return (info, purchases, memberships)
                }
                let loaded = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                recommendationIndex?.install(loaded.2, information: loaded.0)
                information = loaded.0; picks = result.automatic
                purchases = .init(sources: entries, records: loaded.1, failedIDs: result.unreadableIDs)
                pickSources = result.sources
                peopleLoaded = true
            }
        }
    }

    private func homeScroll(showsHeader: Bool, modules: [HomeModulePreferences.Module], entries visiblePicks: [PickEntry]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: metrics.pageInset) {
                if showsHeader { welcomeBanner }
                ForEach(modules) { module in
                    homeModule(module, entries: visiblePicks)
                        .padding(.horizontal, metrics.pageInset)
                        .frame(maxWidth: 760).frame(maxWidth: .infinity)
                }
            }
            .padding(.top, showsHeader ? 0 : metrics.pageInset)
            .padding(.bottom, metrics.visual(24)).playbackContentPadding()
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .coordinateSpace(name: "homeScroll")
        .ignoresSafeArea(.container, edges: showsHeader ? .top : [])
        .allowsHitTesting(quickPlayback.choices.isEmpty)
        .accessibilityHidden(!quickPlayback.choices.isEmpty)
    }

    @ViewBuilder private func homeModule(_ module: HomeModulePreferences.Module, entries: [PickEntry]) -> some View {
        switch module {
        case .header: EmptyView()
        case .greeting: greetingCard(entries: entries)
        case .continuing: continueShelf(entries: entries)
        case .duty: pickShelf(entries: entries)
        case .invitation: invitationShelf(entries: entries)
        case .newcomer: newcomerShelf
        case .ranking: designationShelf(entries: entries)
        case .reunion: reunionShelf(entries: entries)
        case .later: laterShelf(entries: entries)
        case .frequent: frequentShelf(entries: entries)
        }
    }

    private var welcomeBanner: some View {
        HomeWelcomeBanner(title: headerTitle, greeting: headerGreeting, invitation: headerInvitation,
                          stretchesOnPull: false)
    }

    private var greetingPreferences: HomeGreetingPreferences {
        .readForHome(greetingSettings, legacy: landscapeGreetingSettings)
    }
    private func refreshGreetingSelection(entries: [PickEntry], refresh: Bool = false) {
        let ids = Set(entries.map(\.id))
        greetingRandomID = greetingPreferences.randomID(in: ids, retaining: greetingRandomID, refresh: refresh)
    }
    private func hasGreeting(entries visiblePicks: [PickEntry]) -> Bool {
        let preferences = greetingPreferences
        let id = preferences.source == .random ? greetingRandomID : preferences.fixedPersonID
        return preferences.enabled && preferences.available(in: Set(visiblePicks.map(\.id))).contains { $0.id == id }
    }
    @ViewBuilder private func greetingCard(entries visiblePicks: [PickEntry]) -> some View {
        let preferences = greetingPreferences
        let id = preferences.source == .random ? greetingRandomID : preferences.fixedPersonID
        if preferences.enabled,
           let entry = preferences.available(in: Set(visiblePicks.map(\.id))).first(where: { $0.id == id }),
           let person = visiblePicks.first(where: { $0.id == entry.personID }) {
            HomeGreetingCard(person: person, message: entry.message, layout: preferences.layout, image: entry.image, fontSize: entry.resolvedFontSize, position: entry.resolvedPosition, messageAlignment: entry.resolvedAlignment,
                             adaptiveDialogueSize: entry.resizesDialogue, cornerRadius: 22, counter: entry.counter)
        }
    }

    private func continueShelf(entries visiblePicks: [PickEntry]) -> some View {
        HomeContinueShelf(entries: visiblePicks, peopleLoaded: peopleLoaded && Set(works.map(\.id)) == Set(pickSources.map(\.id)))
    }

    private func pickShelf(entries visiblePicks: [PickEntry]) -> some View {
        HomeSection(title: "本日出勤", homeMetrics: metrics, accessory: {
            Button { refreshDutyPicks(entries: visiblePicks, force: true) } label: {
                HomeSectionActionLabel(title: "换一批")
            }.buttonStyle(.plain).disabled(visiblePicks.count < 2)
                .accessibilityIdentifier("home.duty.refresh")
                .accessibilityHint("随机刷新本日出勤角色")
        }) {
            if visiblePicks.isEmpty { emptyShelf("角色资料齐全的作品会出现在这里。") }
            else {
                pickCards(dutyPicks(from: visiblePicks), tagSuggestions: PickTags.unique(visiblePicks.flatMap(\.tags)))
            }
        }
    }

    private func invitationShelf(entries: [PickEntry]) -> some View {
        let tagOptions = PickTags.options(entries, category: tagCategory)
        let hitInset: CGFloat = metrics.visualScale < 1 ? 4 : 3
        return HomeSection(title: "今天想见", homeMetrics: metrics, accessory: {
            Button { showPick() } label: {
                HomeSectionActionLabel(title: "查看名册")
            }.buttonStyle(.plain)
        }) {
            VStack(alignment: .leading, spacing: metrics.visual(12)) {
                Picker("标签分类", selection: $tagCategory) {
                    ForEach(PickTagCategory.allCases) { Text(categoryTexts.title($0)).tag($0) }
                }.pickerStyle(.segmented)
                if tagOptions.isEmpty {
                    emptyShelf("还没有\(categoryTexts.title(tagCategory))标签，可以到人物名片里添加。")
                } else {
                    let catalog = PreparedPickCatalog(entries: picks, sources: pickSources,
                        loading: !peopleLoaded || Set(works.map(\.id)) != Set(pickSources.map(\.id)),
                        unreadable: purchaseFailures)
                    ScrollView(.vertical) {
                        PickTagLayout(spacing: metrics.visual(8), rowSpacing: 8, fillsRows: true) {
                            ForEach(tagOptions) { tag in
                                TagNavigationLink(tag: tag, catalog: catalog) {
                                    PickTagBadge(tag: tag, style: .invitation)
                                        .padding(.vertical, hitInset)
                                        .contentShape(Rectangle())
                                        .padding(.vertical, -hitInset)
                                }.buttonStyle(.plain)
                                    .accessibilityLabel("查看\(tag.name)人物合集")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .frame(height: tagViewportHeight)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(tagCategory)
                }
            }
        }
    }

    private func pickCards(_ entries: [PickEntry], tagSuggestions: [PickTag],
                           identifier: String = "home.duty",
                           playbackIDs: @escaping (PickEntry) -> [UUID] = { $0.workIDs }) -> some View {
        HomeHorizontalShelf(metrics: metrics) {
            ForEach(entries) { entry in
                let ids = playbackIDs(entry)
                PersonNavigationLink(entry: entry, tagSuggestions: tagSuggestions) {
                    HomeDutyPortraitCard(entry: entry, metrics: metrics)
                        .contentShape(.interaction, RoundedRectangle(cornerRadius: metrics.visual(23)))
                }.buttonStyle(.plain)
                    .highPriorityGesture(LongPressGesture().onEnded { _ in
                        beginHomeQuickPlayback(ids)
                    })
                    .accessibilityAction(named: "快速播放") { beginHomeQuickPlayback(ids) }
                    .accessibilityIdentifier(identifier + ".person." + entry.id)
            }
        }
    }
    private func beginHomeQuickPlayback(_ ids: [UUID]) {
        quickPlayback.beginQuickPlayback(ids, resumesPlayback: resumesPlayback, player: player, context: modelContext)
    }

    private func playHomeWork(_ id: UUID) {
        quickPlayback.startQuickPlayback(id, resumesPlayback: resumesPlayback, player: player, context: modelContext)
    }

    private var newcomerShelf: some View {
        HomeSection(title: "最近加入", homeMetrics: metrics, accessory: { EmptyView() }) {
            if works.isEmpty { emptyShelf("下一位让你心动的他，正在等你带回家。") }
            else { storyCards(Array(works.prefix(recentLimit))) }
        }
    }

    private func storyCards(_ stories: [Work]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: metrics.visual(12)) {
                ForEach(stories) { work in
                    WorkLibraryCard(work: work, mode: .grid, info: information[work.id], usesSingleLineTitle: true)
                        .frame(width: metrics.visual(140))
                        .workPlaybackCardGesture(open: {
                            navigation.path.append(LibraryRoute.work(work.id))
                        }, showActions: {
                            workActionsID = work.id
                        })
                        .accessibilityAction(named: "快速播放") { playHomeWork(work.id) }
                        .accessibilityAction(named: "加入播放队列") { quickPlayback.error = player.enqueueWork(work) }
                }
            }
        }
    }

    private func frequentShelf(entries: [PickEntry]) -> some View {
        let preferences = HomeFrequentWorksPreferences.read(frequentWorks)
        let list = workLists.first { !$0.isDeleted && $0.id == preferences.listID }
        let members = list?.visibleItems.compactMap(\.work) ?? []
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let stories = preferences.orderedWorkIDs(members.map(\.id)).compactMap { byID[$0] }
        return HomeSection(title: HomeModulePreferences.Module.frequent.title, homeMetrics: metrics, accessory: {
            if let list {
                NavigationLink(value: LibraryRoute.workList(list.id)) {
                    HomeSectionActionLabel(title: "查看收藏夹", showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看完整收藏夹：\(list.name)")
            }
        }) {
            if list == nil {
                emptyShelf("请在首页模块设置中选择收藏夹。")
            } else if stories.isEmpty {
                emptyShelf("这个收藏夹还没有可展示的作品。")
            } else if preferences.mode == .stories {
                storyCards(Array(stories.prefix(preferences.limit)))
            } else if !peopleLoaded {
                ProgressView().accessibilityLabel("正在准备人物资料")
            } else {
                let storyIDs = stories.map(\.id)
                let memberIDs = Set(storyIDs)
                let people = Self.frequentPeople(entries, orderedStoryIDs: storyIDs, limit: preferences.limit).map(\.person)
                if people.isEmpty {
                    emptyShelf("这个收藏夹的作品还没有人物资料。")
                } else {
                    pickCards(people, tagSuggestions: PickTags.unique(entries.flatMap(\.tags)),
                              identifier: "home.frequent") { entry in
                        entry.workIDs.filter(memberIDs.contains)
                    }
                }
            }
        }
    }

    static func frequentPeople(_ entries: [PickEntry], orderedStoryIDs: [UUID], limit: Int) -> [(person: PickEntry, workID: UUID)] {
        let memberIDs = Set(orderedStoryIDs)
        var byStory: [UUID: [PickEntry]] = [:]
        for entry in entries {
            for id in entry.workIDs where memberIDs.contains(id) {
                byStory[id, default: []].append(entry)
            }
        }
        var seen = Set<String>()
        var people: [(person: PickEntry, workID: UUID)] = []
        for id in orderedStoryIDs {
            for entry in byStory[id, default: []] where seen.insert(entry.id).inserted {
                people.append((entry, id))
                if people.count == limit { return people }
            }
        }
        return people
    }

    private func designationShelf(entries: [PickEntry]) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let interval = ListeningHistory.interval(.week, at: context.date)
            HomeSection(title: "我的指名榜", homeMetrics: metrics, accessory: {
                Group {
                    if spendingRanking {
                        NavigationLink { [purchases] in
                            PurchaseRankingView(period: .all, sort: .spending, category: .actors, prepared: purchases, initialSection: .overview)
                        } label: {
                            HomeSectionActionLabel(title: "查看更多")
                        }.accessibilityLabel("查看更多消费排行")
                    } else {
                        NavigationLink { ListeningStatisticsView() } label: {
                            HomeSectionActionLabel(title: "查看更多")
                        }.accessibilityLabel("查看更多收听排行")
                    }
                }.buttonStyle(.plain)
            }) {
                VStack(alignment: .leading, spacing: metrics.visual(HomeSectionMetrics.spacing)) {
                    Picker("指名榜依据", selection: $spendingRanking) {
                        Text("本周收听").tag(false)
                        Text("累计消费").tag(true)
                    }.pickerStyle(.segmented)
                    designationRanks(during: interval, entries: entries)
                }
            }
        }
    }
    private func designationRanks(during interval: DateInterval?, entries: [PickEntry]) -> some View {
        HomeListeningRanking(works: works, information: information, interval: interval,
                             showsSpending: spendingRanking, spending: { purchaseRanks() }) { index, rank, work in
            NavigationLink(value: LibraryRoute.work(work.id)) {
                rankRow(index, name: displayName(work, entries: entries), cover: rank.cover,
                        value: ListeningStatistics.time(rank.seconds))
            }.buttonStyle(.plain)
        }
    }
    private func purchaseRanks() -> some View {
        let ids = Set(works.map(\.id))
        let records = PurchaseStatistics.records((purchases?.records ?? []).filter { ids.contains($0.id) }, during: nil)
            .filter { $0.price != nil }
        let ranks = Array(PurchaseStatistics.ranking(records, category: .actors, sort: .spending).prefix(3))
        return VStack(alignment: .leading, spacing: metrics.visual(12)) {
            if ranks.isEmpty { emptyShelf("填写声优与购入金额后，累计消费会显示在这里。") }
            ForEach(Array(ranks.enumerated()), id: \.element.id) { index, rank in
                NavigationLink(value: LibraryRoute.category(LibraryCategoryFilter(category: .actors, name: rank.name))) {
                    rankRow(index + 1, name: "CV · \(rank.name)", cover: rank.cover, value: purchaseUnit.money(rank.total))
                }.buttonStyle(.plain)
            }
            if purchaseFailures > 0 {
                Text("\(purchaseFailures) 部作品的购买资料暂未读取。").font(.caption2).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }
    private func rankRow(_ position: Int, name: String, cover: URL?, value: String) -> some View {
        HStack(spacing: metrics.visual(12)) {
            HomeRankNumber(position: position, metrics: metrics)
            LocalArtwork(url: cover)
                .frame(width: metrics.visual(48), height: metrics.visual(48))
                .clipShape(RoundedRectangle(cornerRadius: metrics.visual(8)))
            VStack(alignment: .leading, spacing: metrics.visual(6)) {
                if !name.isEmpty { Text(name).font(.subheadline.weight(metrics.prefersLighterInk ? .medium : .semibold)).lineLimit(2) }
                Text(value).font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }.frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight, alignment: .leading)
    }

    private func reunionShelf(entries: [PickEntry]) -> some View {
        let workID = reunionWorkID
        return HomeSection(title: "好久不见", homeMetrics: metrics, accessory: { EmptyView() }) {
            if let workID, let entry = entries.first(where: { $0.leadingWorkIDs.contains(workID) }) {
                let actor = entry.usingSource(workID).leadingActor
                HomeArtworkCard(cover: information[workID]?.cover, minimumHeight: 140, leadingFraction: 0.55) {
                    VStack(alignment: .leading, spacing: metrics.visual(10)) {
                        PersonNavigationLink(entry: entry, tagSuggestions: PickTags.unique(entries.flatMap(\.tags))) {
                            VStack(alignment: .leading, spacing: metrics.visual(4)) {
                                Text(entry.name).font(.headline.weight(metrics.prefersLighterInk ? .medium : .semibold)).lineLimit(2)
                                Text(actor.isEmpty ? "声优未填写" : "CV · \(actor)").font(.caption.weight(.medium))
                                    .foregroundStyle(theme.palette.primaryText.opacity(0.85)).lineLimit(2)
                            }
                            .frame(minHeight: metrics.visualScale < 1 ? AppLayout.interactionHeight : nil, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("打开人物名片")
                        if let date = reunionLastListened {
                            Text("上次相见 · \(date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption2).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                        }
                        Button { playHomeWork(workID) } label: {
                            Text("再次见面").font(.caption.weight(.semibold))
                                .foregroundStyle(theme == .day ? theme.palette.primaryText : Color(red: 0.17, green: 0.20, blue: 0.32))
                                .padding(.horizontal, metrics.visual(16)).padding(.vertical, metrics.visual(8))
                                .background(Color.white.opacity(0.75), in: Capsule())
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay { Capsule().strokeBorder(.white.opacity(0.85), lineWidth: metrics.stroke(1)) }
                                .frame(minHeight: metrics.visualScale < 1 ? AppLayout.interactionHeight : nil)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("播放推荐作品")
                    }
                }.frame(maxWidth: .infinity)
            } else { emptyShelf("暂时没有满 30 天没听的作品。") }
        }
    }

    private func laterShelf(entries: [PickEntry]) -> some View {
        let items = player.pendingItems
        let titles = Dictionary(uniqueKeysWithValues: player.laterItems.map { item in
            (item.id, item.track.work.map { displayName($0, entries: entries) } ?? item.groupTitle)
        })
        let covers = player.pendingArtwork
        let workCount = items.filter { $0.kind == .work }.count
        let trackCount = items.count - workCount
        let count = [workCount > 0 ? "\(workCount) 部" : nil, trackCount > 0 ? "\(trackCount) 轨" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return HomeSection(title: "稍后再听", homeMetrics: metrics, accessory: {
            if !items.isEmpty { Text(count).font(.caption).foregroundStyle(theme.palette.secondaryText) }
        }) {
            if items.isEmpty { emptyShelf("长按作品加入播放队列，或在音轨菜单选择「稍后再听」。") }
            else {
                VStack(spacing: metrics.visual(12)) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HomeLaterListeningRow(title: item.title, cover: covers[item.id] ?? information[item.id]?.cover, hidesTitle: item.kind == .work,
                            position: index + 1, subtitle: item.kind == .work ? "整部作品" : titles[item.id] ?? "单条音轨",
                            play: { player.playPending(item) },
                            remove: { player.removePending(item) })
                        if index < items.count - 1 {
                            Divider().overlay(theme.palette.border.opacity(0.4))
                        }
                    }
                }
            }
        }
    }

    private func emptyShelf(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
    }
    private func actorLabel(for work: Work?) -> String {
        guard let work, let actors = information[work.id]?.actors, !actors.isEmpty else { return "声优未填写" }
        return "CV · \(actors)"
    }
}
