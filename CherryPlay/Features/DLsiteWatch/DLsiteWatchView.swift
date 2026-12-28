import SwiftUI
import SwiftData

/// 关注清单：只在明确添加或刷新时查询公开资料。
struct DLsiteWatchView: View {
    enum Page: String, CaseIterable { case works = "作品关注", updates = "新作提醒" }
    enum Period: String, CaseIterable { case month = "本月", year = "本年" }
    enum OverviewMode: String, CaseIterable { case record = "纯记录", budget = "预算模式" }
    enum ListMode: String, CaseIterable { case all = "全部作品", folders = "自定义文件夹", cv = "按 CV 分类", circle = "按社团分类" }
    enum CardMode: String, CaseIterable { case expanded = "展开", collapsed = "收缩", minimal = "极简" }
    enum TargetKind: String, CaseIterable { case cv = "CV", circle = "社团", translation = "翻译作品" }
    struct WorkItem: Identifiable {
        let id: String
        let title: String
        var creators = ""
        var cover: URL?
        var price: Int?
        var originalPrice: Int?
        var discount: Int?
        var discountEndsAt: Date?
        var discountDeadlineText: String?
        var activityTags: [String] = []
        var targetPrice: Int?
        var targetDiscount: Int?
        var folder: String?
        var folderNames: [String] = []
        var status: String?
        var language: String?
        var lowestObserved: Int?
        var historicalLow: Int?
        var historicalLowDate: Date?
        var historyStatus: String?
        var circle: String?
        var priceChange: Int?
        var productURL: URL?
        var latestDiscountStart: Date?
        var latestDiscountEnd: Date?
        var latestDiscountPrice: Int?
        var historicalOriginalPrice: Int?
        var latestDiscountOriginalPrice: Int?
        var lowestObservedOriginalPrice: Int?
        var addedAt: Date?
        var refreshedAt: Date?
        var collectionIssue: String?
        var historyIssue: String?
        var historyCode: String?
        var cardStatus: DLsiteWatchCardStatus?
    }
    struct Target: Identifiable {
        let id: String
        let name: String
        let kind: TargetKind
        var detail = ""
    }
    struct Update: Identifiable {
        let id: String
        let title: String
        let detail: String
        var unread = true
    }
    struct Presentation {
        var monthSpending: Decimal?
        var yearSpending: Decimal?
        var works: [WorkItem] = []
        var folders: [String] = []
        var targets: [Target] = []
        var updates: [Update] = []
        var lastChecked: Date?
    }

    var presentation = Presentation()
    @State private var latestSuccessfulCheck: Date?
    @State private var loadedWorks: [WorkItem]?
    @State private var watchContext: ModelContext?
    @State private var records: [DLsiteWatchRecord] = []
    @State private var showingImport = false
    @State private var purchaseSelection: DLsiteWatchPurchaseSelection?
    @State private var removal: DLsiteWatchRemoval?
    @State private var showingTags = false
    @State private var showingSort = false
    @State private var sortingTags = false
    @State private var showingFolderSort = false
    @State private var showingFolderPriceFilter = false
    @State private var membershipCode: String?
    @State private var membershipTitle = ""
    @State private var membershipDrafts: [DLsiteWatchFolderDraft] = []
    @State private var quickFolderID: UUID?
    @State private var folderLow: Int?
    @State private var overviewChange: Int?
    @State private var priceFilter = "全部价格"
    @State private var showingPriceFilter = false
    @State private var folderValue: FolderValueSummary?
    @State private var selectedTag: String?
    @State private var availableTags: [String] = []
    @State private var preparedRevision = -1
    @AppStorage("dlsiteWatch.cardsExpanded") private var cardsExpanded = true
    @AppStorage("dlsiteWatch.cardMode") private var cardModeRaw = ""
    @State private var operation: Task<Void, Never>?
    @State private var progress: String?
    @State private var message: String?
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State var page: Page = .works
    @AppStorage("dlsiteWatch.consumptionPeriod") private var period: Period = .month
    @AppStorage("dlsiteWatch.overviewMode") private var overviewMode: OverviewMode = .record
    @State private var listMode: ListMode = .folders
    @State private var folders: [DLsiteWatchFolder] = []
    @State private var groups: [DLsiteWatchPresentation.GroupItem] = []
    @State private var shelfItems: [DLsiteWatchPresentation.ShelfItem] = []
    @State private var preparedVisible: [WorkItem] = []
    @State private var overviewValue = 0
    @State private var overviewCount = 0
    @State private var overviewMissing = 0
    @State private var preparedFolderWorks: [WorkItem] = []
    @State private var showingFolders = false
    @State private var customGroups: [DLsiteWatchPresentation.GroupItem] = []
    @State private var folderDrafts: [DLsiteWatchFolderDraft] = []
    @AppStorage("dlsiteWatch.sort") private var sortRaw = DLsiteWatchPresentation.Sort.added.rawValue
    @AppStorage("dlsiteWatch.ascending") private var ascending = false
    @State private var targetKind: TargetKind = .cv
    @State private var selectedFolder: String?
    @State private var unreadOnly = false
    @Environment(\.appTheme) private var theme
    @Environment(\.boxPageSelection) private var boxPageSelection
    @Environment(\.purchaseUnit) private var purchaseUnit
    @ScaledMetric(relativeTo: .footnote) private var controlFontSize = 14.0
    @ScaledMetric(relativeTo: .headline) private var sectionTitleSize = 17.0

    private var cardMode: CardMode { CardMode(rawValue: cardModeRaw) ?? (cardsExpanded ? .expanded : .collapsed) }
    private var cardModeSymbol: String {
        switch cardMode {
        case .expanded: "arrow.down.right.and.arrow.up.left"
        case .collapsed: "rectangle.compress.vertical"
        case .minimal: "arrow.up.left.and.arrow.down.right"
        }
    }
    private func cycleCardMode() {
        let next: CardMode = switch cardMode { case .expanded: .collapsed; case .collapsed: .minimal; case .minimal: .expanded }
        cardModeRaw = next.rawValue; cardsExpanded = next == .expanded
    }
    private var visibleWorks: [WorkItem] { preparedVisible }
    private var sort: DLsiteWatchPresentation.Sort { DLsiteWatchPresentation.Sort(rawValue: sortRaw) ?? .added }
    private var categorySymbol: String {
        switch listMode { case .all: "square.grid.2x2"; case .folders: "folder"; case .cv: "mic"; case .circle: "building.2" }
    }
    private var visibleTargets: [Target] { presentation.targets.filter { $0.kind == targetKind } }
    private var visibleUpdates: [Update] { presentation.updates.filter { !unreadOnly || $0.unread } }

    var body: some View {
        presentedContent
        .onChange(of: priceFilter) { prepareList() }
        .onChange(of: selectedTag) { prepareList() }
        .onChange(of: listMode) { selectedFolder = nil; prepareList() }
        .onChange(of: sortRaw) { prepareList() }
        .onChange(of: ascending) { prepareList() }
        .onChange(of: scenePhase) { if scenePhase != .active { operation?.cancel() } else { prepareList() } }
        .onDisappear { operation?.cancel() }
    }

    @State private var showingReminderDates = false
    @State private var reminderDates: ClosedRange<Date>?
    @State private var reminderStartDraft: Date?
    @State private var reminderDateRevision = 0
    @State private var reminderRefreshRequest = 0
    @State private var canRefreshReminders = false

    private var pageContent: some View {
        ZStack {
            HomeAtmosphere()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                    if let boxPageSelection {
                        BoxPageHeading(selection: boxPageSelection) {
                            if page == .works {
                                importButton(inBox: true)
                                refreshButton(inBox: true)
                            } else {
                                Button { reminderRefreshRequest += 1 } label: {
                                    RosterToolIcon(symbol: "arrow.clockwise")
                                }
                                .accessibilityLabel("刷新新作提醒")
                                .disabled(!canRefreshReminders)
                            }
                        }
                    }
                    ReviewSectionControls(options: Page.allCases, section: page) { option in
                        withTransaction(reviewSectionTransitionTransaction()) { page = option }
                    }
                }
                .padding(.horizontal, 20).padding(.top, HomeSectionMetrics.spacing)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
                ScrollView {
                    VStack(spacing: 0) {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 0) {
                                if page == .works {
                                    worksHeader.padding(.horizontal, 20)
                                    worksList.padding(.horizontal, 20).padding(.bottom, 24)
                                } else {
                                    updatesPage
                                        .environment(\.boxReminderRefreshRequest, boxPageSelection == nil ? nil : reminderRefreshRequest)
                                        .onPreferenceChange(BoxReminderRefreshAvailability.self) { canRefreshReminders = $0 }
                                        .padding(.horizontal, 20).padding(.bottom, 24)
                                }
                            }
                            .id(page).transition(.opacity)
                        }
                    }
                    .padding(.top, HomeSectionMetrics.spacing)
                    .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
                }
            }
        }
        .overlay {
            if showingReminderDates {
                let allowed = DLsiteReminderDates.available
                let start = reminderStartDraft
                let selectable = start.map { $0...DLsiteReminderDates.latestEnd(startingAt: $0) } ?? allowed
                let initial = start == nil ? reminderDates?.lowerBound ?? DLsiteReminderDates.defaultStart
                    : min(selectable.upperBound, max(selectable.lowerBound, reminderDates?.upperBound ?? selectable.upperBound))
                RosterDatePicker(selection: DLsiteReminderDates.month(containing: initial),
                                 title: start == nil ? "选择开始年月" : "选择结束年月", availableDates: selectable,
                                 dismiss: { reminderStartDraft = nil; showingReminderDates = false }) { selection in
                    if let bounds = DLsiteReminderDates.bounds(for: selection, within: selectable) {
                        if let start {
                            reminderDates = start...bounds.upperBound
                        } else {
                            reminderStartDraft = bounds.lowerBound
                            return
                        }
                    } else {
                        reminderDates = nil
                    }
                    reminderStartDraft = nil
                    showingReminderDates = false
                    reminderDateRevision += 1
                }.id(start)
            }
        }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .styledNavigationTitle(boxPageSelection == nil ? "心愿清单" : "")
        .toolbar(boxPageSelection == nil ? .visible : .hidden, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if boxPageSelection == nil, page == .works {
                ToolbarItem(placement: .topBarTrailing) { importButton(inBox: false) }
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .topBarTrailing) { refreshButton(inBox: false) }
            }
        }
    }

    private func importButton(inBox: Bool) -> some View {
        Button { showingImport = true } label: {
            if inBox { RosterToolIcon(symbol: "plus") }
            else { PageActionSymbol(symbol: "plus") }
        }
        .accessibilityLabel("批量添加关注作品")
        .disabled(page != .works || progress != nil || watchContext == nil)
    }

    private func refreshButton(inBox: Bool) -> some View {
        Button { refresh(preparedVisible.map(\.id)) } label: {
            if inBox { RosterToolIcon(symbol: "arrow.clockwise") }
            else { PageActionSymbol(symbol: "arrow.clockwise") }
        }
        .help("刷新当前筛选的 \(preparedVisible.count) 部作品")
        .accessibilityLabel("刷新当前筛选的 \(preparedVisible.count) 部作品")
        .disabled(page != .works || preparedVisible.isEmpty || progress != nil)
    }

    private var presentedContent: some View {
        pageContent
        .task { load(force: preparedRevision != DLsiteWatchEditing.revision) }
        .sheet(item: Binding(get: { selectedFolder == nil ? purchaseSelection : nil }, set: { purchaseSelection = $0 }), onDismiss: { load(force: true) }) { DLsiteWatchPurchaseSheet(selection: $0) }
        .sheet(isPresented: Binding(get: { selectedFolder == nil && showingTags }, set: { showingTags = $0 }), onDismiss: { load(force: preparedRevision != DLsiteWatchEditing.revision) }) { DLsiteWatchTagSheet() }
        .sheet(isPresented: Binding(get: { selectedFolder == nil && membershipCode != nil }, set: { if !$0 { membershipCode = nil } })) { membershipEditor }
        .sheet(isPresented: $showingImport) { DLsiteWatchImportSheet(destination: .watch(add)) }
        .sheet(isPresented: Binding(get: { selectedFolder == nil && showingFolders }, set: { showingFolders = $0 })) { DLsiteWatchFolderSheet(folders: folderDrafts, initialFolderID: quickFolderID, works: loadedWorks ?? presentation.works, onSave: saveFolders) }
        .fullScreenCover(isPresented: Binding(get: { selectedFolder != nil }, set: { if !$0 { selectedFolder = nil } })) {
            folderContents
        }
        .alert("关注清单", isPresented: Binding(get: { selectedFolder == nil && message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .confirmationDialog(removal?.title ?? "删除关注", isPresented: Binding(get: { selectedFolder == nil && removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible) {
            if let pending = removal { Button("删除 \(pending.codes.count) 部关注", role: .destructive) { confirmRemoval(pending) } }
            Button("取消", role: .cancel) { removal = nil }
        } message: { Text("仅移除关注记录与对应关注封面，不删除已有作品档案、购入统计或源文件。") }

    }

    @MainActor private func load(force: Bool = false) {
        guard loadedWorks == nil || force else { return }
        // 预览传入的合成展示值不访问持久库。
        guard presentation.works.isEmpty else { prepareList(); return }
        let isolated = ModelContext(context.container)
        do {
            records = try isolated.fetch(FetchDescriptor<DLsiteWatchRecord>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)]))
            folders = DLsiteWatchFolderEditing.ordered(try isolated.fetch(FetchDescriptor<DLsiteWatchFolder>(sortBy: [SortDescriptor(\.addedAt)])))
            availableTags = try isolated.fetch(FetchDescriptor<DLsiteWatchTag>(sortBy: [SortDescriptor(\.name)])).map(\.name)
            if let selectedTag, !availableTags.contains(selectedTag) { self.selectedTag = nil }
            preparedRevision = DLsiteWatchEditing.revision
            watchContext = isolated
            prepareWorks()
        } catch { message = "读取关注清单失败：" + error.localizedDescription }
    }

    @MainActor private func prepareWorks() {
        latestSuccessfulCheck = records.compactMap(\.checkedAt).max()
        loadedWorks = records.map(DLsiteWatchPresentation.item)
        prepareList()
    }

    @MainActor private func prepareList() {
        let inputs = (loadedWorks ?? presentation.works).map { work in
            var item = work
            item.cardStatus = DLsiteWatchCardStatus(price: work.price, historicalLow: work.historicalLow, target: work.targetPrice, discount: work.discount, originalPrice: work.originalPrice, targetDiscount: work.targetDiscount, addedAt: work.addedAt)
            return item
        }
        let all = DLsiteWatchPresentation.matching(inputs, tag: selectedTag).filter { work in
            switch priceFilter {
            case "原价": return work.price != nil && (work.discount ?? 0) == 0
            case "折扣中": return (work.discount ?? 0) > 0
            case "史低": return work.cardStatus?.lowLabel != nil
            case "心理价": return work.cardStatus?.reachedTarget == true
            default: return true
            }
        }
        customGroups = folders.map { folder in
            .init(id: folder.id.uuidString, title: folder.name, codes: Set(all.filter { $0.folderNames.contains(folder.name) }.map(\.id)))
        }
        if listMode == .folders {
            groups = customGroups + [.init(id: "unfiled", title: "未分类", codes: Set(all.filter { $0.folderNames.isEmpty }.map(\.id)))]
        } else if listMode == .all { groups = [] }
        else {
            groups = DLsiteWatchPresentation.automaticGroups(all, cv: listMode == .cv)
            // 筛选为空时仍留在已打开的分类文件夹，允许直接调整筛选。
            if let selectedFolder, !groups.contains(where: { $0.id == selectedFolder }),
               let current = DLsiteWatchPresentation.automaticGroups(inputs, cv: listMode == .cv).first(where: { $0.id == selectedFolder }) {
                groups.append(current)
            }
        }
        if let selectedFolder, selectedFolder != "all", !groups.contains(where: { $0.id == selectedFolder }) { self.selectedFolder = nil }
        let sorted = DLsiteWatchPresentation.sorted(all, by: sort, ascending: ascending)
        shelfItems = DLsiteWatchPresentation.shelf(groups, works: sorted).filter { $0.id != "all" }
        let codes = selectedFolder.flatMap { selected in groups.first { $0.id == selected }?.codes }
        let filtered = codes.map { codes in all.filter { codes.contains($0.id) } } ?? all
        overviewValue = all.compactMap(\.price).reduce(0, +)
        overviewCount = all.count
        overviewMissing = all.filter { $0.price == nil }.count
        preparedVisible = sorted
        preparedFolderWorks = DLsiteWatchPresentation.sorted(filtered, by: sort, ascending: ascending)
        let knownLows = filtered.compactMap(\.historicalLow)
        folderLow = knownLows.isEmpty && !filtered.isEmpty ? nil : knownLows.reduce(0, +)
        folderValue = FolderValueSummary(prices: filtered.map { $0.price.map { Decimal($0) } })
    }

    @MainActor private func editFolders(_ initialID: UUID? = nil) {
        quickFolderID = initialID
        folderDrafts = folders.map { folder in
            .init(id: folder.id, name: folder.name, codes: Set(records.filter { $0.assignedFolders.contains(folder.name) }.map(\.code)))
        }
        showingFolders = true
    }
    @MainActor private func saveFolders(_ drafts: [DLsiteWatchFolderDraft]) throws {
        guard let watchContext, progress == nil else { throw CocoaError(.userCancelled) }
        folders = try DLsiteWatchFolderEditing.save(drafts, records: records, folders: folders, context: watchContext)
        if let selectedFolder, selectedFolder != "all", selectedFolder != "unfiled", !folders.contains(where: { $0.id.uuidString == selectedFolder }), listMode == .folders { self.selectedFolder = nil }
        prepareWorks()
    }

    @MainActor private func currentFolderDrafts() -> [DLsiteWatchFolderDraft] {
        folders.map { folder in .init(id: folder.id, name: folder.name, codes: Set(records.filter { $0.assignedFolders.contains(folder.name) }.map(\.code))) }
    }
    @MainActor private func dissolveFolder(_ id: String) {
        guard folders.contains(where: { $0.id.uuidString == id }) else { return }
        do { try saveFolders(currentFolderDrafts().filter { $0.id.uuidString != id }) }
        catch { message = error.localizedDescription }
    }
    @MainActor private func requestFolderRemoval(_ id: String) {
        guard let folder = folders.first(where: { $0.id.uuidString == id }) else { return }
        removal = .init(codes: Set(records.filter { $0.assignedFolders.contains(folder.name) }.map(\.code)), folderID: folder.id, title: "删除「" + folder.name + "」及其中全部关注？")
    }
    @MainActor private func confirmRemoval(_ removal: DLsiteWatchRemoval) {
        guard progress == nil else { return }
        do {
            try DLsiteWatchLifecycle.remove(removal, context: ModelContext(context.container))
            self.removal = nil; load(force: true)
        } catch { self.removal = nil; message = error.localizedDescription }
    }
    @MainActor private func editMembership(_ work: WorkItem) {
        membershipDrafts = currentFolderDrafts(); membershipTitle = work.title; membershipCode = work.id
    }
    @MainActor private func saveMembership(_ selected: Set<UUID>) throws {
        guard let membershipCode else { throw DLsiteWatchEditing.Invalid(reason: "作品已变化，请重新打开。") }
        let drafts = try DLsiteWatchFolderEditing.assigning(membershipCode, to: selected, in: currentFolderDrafts())
        try saveFolders(drafts)
    }
    @ViewBuilder private var membershipEditor: some View {
        if let membershipCode {
            DLsiteWatchFolderMembershipSheet(title: membershipTitle, folders: membershipDrafts,
                selected: Set(membershipDrafts.filter { $0.codes.contains(membershipCode) }.map(\.id)), onSave: saveMembership)
        }
    }

    @MainActor private func add(_ codes: [String]) {
        guard let watchContext, progress == nil, !codes.isEmpty, codes.count <= DLsiteWatchImport.limit else { return }
        let existing = Set(records.map(\.code))
        let additions = codes.filter { !existing.contains($0) }.map { DLsiteWatchRecord(code: $0) }
        do {
            for record in additions { watchContext.insert(record) }
            try watchContext.save()
            records.insert(contentsOf: additions, at: 0)
            prepareWorks(); showingImport = false
            if additions.isEmpty { message = "这些作品都已在关注清单中。" }
            else { refresh(additions.map(\.code)) }
        } catch {
            watchContext.rollback()
            message = "保存关注清单失败：" + error.localizedDescription
        }
    }

    private struct WatchRefreshRequest: Sendable {
        let code: String
        let productURL: String?
    }

    @MainActor private func refresh(_ codes: [String]) {
        guard progress == nil, let watchContext, !codes.isEmpty else { return }
        progress = "准备查询…"
        var seen = Set<String>()
        let indexed = Dictionary(uniqueKeysWithValues: records.map { ($0.code, $0) })
        let requests = codes.compactMap { code -> WatchRefreshRequest? in
            guard seen.insert(code).inserted, let record = indexed[code] else { return nil }
            return WatchRefreshRequest(code: code, productURL: record.productURL)
        }
        guard !requests.isEmpty else { progress = nil; return }
        let previousTotal = records.compactMap(\.price).reduce(0, +)
        operation = Task { @MainActor in
            defer { overviewChange = records.compactMap(\.price).reduce(0, +) - previousTotal; progress = nil; operation = nil }
            let client = DLsiteMetadataClient()
            var failures = 0
            var reachedTargets: [String] = []
            var historyUnavailable = false
            let batchSize = 5
            var snapshots: [String: Result<DLsiteWatchSnapshot, Error>] = [:]
            for (index, request) in requests.enumerated() {
                let code = request.code
                guard !Task.isCancelled else { break }
                if index.isMultiple(of: batchSize) {
                    let end = min(index + batchSize, requests.count)
                    progress = "正在查询 \(end)／\(requests.count)"
                    snapshots = await Self.fetchPriceBatch(Array(requests[index..<end]), client: client)
                }
                guard !Task.isCancelled else { break }
                guard let record = indexed[code],
                      let result = snapshots.removeValue(forKey: code) else { continue }
                var createdCover: ArchivedWorkImage?
                var savedCover = false
                var newlyReached = false
                defer {
                    if !savedCover, let file = try? createdCover?.url() { try? FileManager.default.removeItem(at: file) }
                }
                do {
                    let snapshot = try result.get()
                    // 临时恢复模式：已有条目刷新价格时补回缺失封面；用户确认恢复后撤回此段。
                    if request.productURL != nil {
                        let localCover = record.coverOwner.flatMap { owner in
                            record.coverFilename.flatMap { try? ArchivedWorkImage(owner: owner, filename: $0).url() }
                        }
                        if localCover.map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
                            do {
                                var remoteCover = record.coverURL.flatMap(URL.init(string:))
                                if remoteCover == nil {
                                    let metadata = try await client.fetchWatch(code)
                                    remoteCover = metadata.cover
                                }
                                if let remoteCover {
                                    createdCover = try await client.storeWatchCover(remoteCover, owner: record.coverOwner ?? UUID())
                                    try Task.checkCancellation()
                                    if let createdCover {
                                        record.coverOwner = createdCover.owner
                                        record.coverFilename = createdCover.filename
                                        record.coverURL = remoteCover.absoluteString
                                        record.coverError = nil
                                    }
                                } else { record.coverError = "暂无封面" }
                            } catch {
                                try Task.checkCancellation()
                                record.coverError = "封面补抓失败，可刷新重试"
                            }
                        }
                    }
                    if request.productURL == nil {
                        let owner = record.coverOwner ?? UUID()
                        var coverFailure: String?
                        if let url = snapshot.cover {
                            let oldURL = record.coverOwner.flatMap { owner in record.coverFilename.flatMap { try? ArchivedWorkImage(owner: owner, filename: $0).url() } }
                            let needsCover = record.coverURL != url.absoluteString || oldURL.map { !FileManager.default.fileExists(atPath: $0.path) } != false
                            if needsCover {
                                do { createdCover = try await client.storeWatchCover(url, owner: owner) }
                                catch { try Task.checkCancellation(); coverFailure = "封面获取失败，可刷新重试" }
                            }
                        } else { coverFailure = "暂无封面" }
                        let historyCode = snapshot.historyCode ?? code
                        let historySourceChanged = (record.historySourceCode ?? code) != historyCode
                        record.historyLookupCode = historyCode
                        var history: DLsiteWatchHistory?
                        var historyFailure = record.historyError
                        if historySourceChanged || record.historyPricingVersion != 1 || !record.historyDetailsFetched || record.historyCheckedAt.map({ Date().timeIntervalSince($0) < 6 * 3600 }) != true {
                            if historyUnavailable { historyFailure = "DLwatcher 暂时不可用" }
                            else {
                                do { history = try await client.fetchWatchHistory(historyCode); historyFailure = nil }
                                catch is DLsiteWatchHistoryError { historyFailure = "DLwatcher 暂无收录" }
                                catch {
                                    try Task.checkCancellation()
                                    historyUnavailable = true; historyFailure = "DLwatcher 暂时不可用"
                                }
                            }
                        }
                        try Task.checkCancellation()
                        record.title = snapshot.title; record.creators = snapshot.creators
                        record.circle = snapshot.circle ?? record.circle; record.productURL = snapshot.productURL?.absoluteString
                        record.coverURL = snapshot.cover?.absoluteString
                        if let createdCover { record.coverOwner = createdCover.owner; record.coverFilename = createdCover.filename }
                        record.coverError = coverFailure
                        record.language = snapshot.language
                        if let history {
                            record.historySourceCode = historyCode
                            record.historicalLow = history.price; record.historicalLowDate = history.date
                            record.historicalOriginalPrice = history.originalPrice
                            record.latestDiscountOriginalPrice = history.latestDiscountOriginalPrice
                            record.historyPricingVersion = 1
                            record.historyCheckedAt = history.checkedAt
                            record.historyDetailsFetched = true
                            record.latestDiscountStart = history.latestDiscountStart
                            record.latestDiscountEnd = history.latestDiscountEnd
                            record.latestDiscountPrice = history.latestDiscountPrice
                        }
                        record.historyError = historyFailure
                    }
                    // 价格接口缺原价时，沿用上次已核实的原价展示，折扣仍以本次报价重算。
                    let original = snapshot.originalPrice ?? record.originalPrice
                    let discount = DLsiteWatchValues.discount(price: snapshot.price, original: original)
                    newlyReached = record.recordPrice(snapshot.withPricing(originalPrice: original, discount: discount))
                    record.discount = discount
                    record.discountEndsAt = discount == nil ? nil : snapshot.discountEndsAt
                    record.lastError = snapshot.price == nil ? "本次价格不可用" : nil
                } catch {
                    if Task.isCancelled { break }
                    failures += 1; record.lastError = error.localizedDescription
                }
                do {
                    try watchContext.save(); savedCover = true
                    if newlyReached { reachedTargets.append(code + " · " + (record.price.map { "¥\($0)" } ?? "")) }
                }
                catch {
                    watchContext.rollback(); prepareWorks()
                    message = "保存查询结果失败：" + error.localizedDescription
                    return
                }
                prepareWorks()
                if (index + 1).isMultiple(of: batchSize) && index + 1 < requests.count {
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            if !Task.isCancelled {
                var notices: [String] = []
                if !reachedTargets.isEmpty { notices.append("达到目标：\n" + reachedTargets.joined(separator: "\n")) }
                if failures > 0 { notices.append("\(failures) 部未成功，可稍后点刷新重试。") }
                if !notices.isEmpty { message = notices.joined(separator: "\n\n") }
            }
        }
    }

    nonisolated private static func fetchPriceBatch(_ requests: [WatchRefreshRequest], client: DLsiteMetadataClient) async -> [String: Result<DLsiteWatchSnapshot, Error>] {
        await withTaskGroup(of: (String, Result<DLsiteWatchSnapshot, Error>).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let snapshot: DLsiteWatchSnapshot
                        if let url = request.productURL {
                            snapshot = try await client.fetchWatchPrice(code: request.code, productURL: url)
                        } else {
                            snapshot = try await client.fetchWatch(request.code)
                        }
                        return (request.code, .success(snapshot))
                    } catch { return (request.code, .failure(error)) }
                }
            }
            var results: [String: Result<DLsiteWatchSnapshot, Error>] = [:]
            for await (code, result) in group { results[code] = result }
            return results
        }
    }

    @ViewBuilder private var refreshProgress: some View {
            if let progress {
                HStack {
                    ProgressView()
                    Text(progress).font(.caption)
                    Spacer()
                    Button("停止") { operation?.cancel() }.font(.caption)
                }
            }
    }

    private var worksHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            consumptionOverview.padding(.bottom, 20)
            refreshProgress
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(theme.palette.accent).frame(width: 4, height: 18)
                    Text("关注清单").font(.system(size: sectionTitleSize, weight: .bold))
                }
                Spacer(minLength: 0)
                Text((latestSuccessfulCheck ?? presentation.lastChecked).map {
                    "刷新于 " + $0.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN")))
                } ?? "尚未刷新").font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            }
            RosterControlsRow(enlarged: false, keepsSingleLine: true) {
                Button { sortingTags = false; showingSort.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("\(visibleWorks.count) 部 · " + sort.rawValue)
                        Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.caption2)
                    }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                        .modifier(RosterSummaryFrame(enlarged: false)).frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) { sortingPanel(isPresented: $showingSort) }
                    .accessibilityLabel("排序与活动筛选").accessibilityValue(selectedTag ?? "全部活动")
            } tools: {
                HStack(spacing: 0) {
                    Button { showingPriceFilter.toggle() } label: {
                        RosterToolIcon(symbol: "line.3.horizontal.decrease", active: priceFilter != "全部价格", subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                    }.popover(isPresented: $showingPriceFilter) { priceFilterPanel(isPresented: $showingPriceFilter) }
                        .accessibilityLabel("价格筛选：" + priceFilter)
                    if listMode == .folders {
                        Button { editFolders() } label: {
                            RosterToolIcon(symbol: "plus", subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                        }.accessibilityLabel("管理文件夹").disabled(progress != nil || watchContext == nil)
                    }
                    Button {
                        switch listMode { case .all: listMode = .folders; case .folders: listMode = .cv; case .cv: listMode = .circle; case .circle: listMode = .all }
                    } label: {
                        RosterToolIcon(symbol: categorySymbol, subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                    }.accessibilityLabel("分类方式，点击切换").accessibilityValue(listMode.rawValue)
                    Button { ascending.toggle() } label: {
                        RosterToolIcon(symbol: ascending ? "arrow.up" : "arrow.down", subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                    }.accessibilityLabel(ascending ? "升序，点击改为降序" : "降序，点击改为升序")
                    Button { cycleCardMode() } label: {
                        RosterToolIcon(symbol: cardModeSymbol, subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                    }.accessibilityLabel("卡片视图，点击切换").accessibilityValue(cardMode.rawValue).disabled(listMode != .all)
                }.buttonStyle(.plain)
            }
            .padding(.top, listMode == .all ? 12 : 8).padding(.bottom, listMode == .all ? 12 : 2)
        }
    }

    private func priceFilterPanel(isPresented: Binding<Bool>) -> some View {
        CompactOptionPopover(rowCount: 5, width: 180) {
            ForEach(["全部价格", "原价", "折扣中", "史低", "心理价"], id: \.self) { option in
                CompactOptionRow(title: option, selected: priceFilter == option) { priceFilter = option; isPresented.wrappedValue = false }
            }
        }
    }

    private func sortingPanel(isPresented: Binding<Bool>) -> some View {
        CompactOptionPopover(rowCount: sortingTags ? availableTags.count + 2 : DLsiteWatchPresentation.Sort.allCases.count + 2,
                             dividerCount: 1, width: 200) {
            if sortingTags {
                CompactOptionRow(title: "返回排序", symbol: "chevron.left") { sortingTags = false }
                CompactOptionDivider()
                CompactOptionRow(title: "全部活动", selected: selectedTag == nil) { selectedTag = nil; isPresented.wrappedValue = false }
                ForEach(availableTags, id: \.self) { tag in
                    CompactOptionRow(title: tag, selected: selectedTag == tag) { selectedTag = tag; isPresented.wrappedValue = false }
                }
            } else {
                ForEach(DLsiteWatchPresentation.Sort.allCases, id: \.self) { option in
                    CompactOptionRow(title: option.rawValue, selected: sort == option) { sortRaw = option.rawValue; isPresented.wrappedValue = false }
                }
                CompactOptionDivider()
                CompactOptionRow(title: "筛选活动", symbol: "line.3.horizontal.decrease") { sortingTags = true }.disabled(progress != nil)
                CompactOptionRow(title: "管理活动标签", symbol: "tag") {
                    isPresented.wrappedValue = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(250))
                        showingTags = true
                    }
                }.disabled(progress != nil)
            }
        }
    }

    private var worksList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if listMode == .all {
                if visibleWorks.isEmpty {
                    emptyState("暂无关注作品", symbol: "square.grid.2x2", detail: "通过右上角添加作品，或调整活动筛选。")
                } else { workGrid(visibleWorks) }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], alignment: .leading, spacing: 8) {
                    ForEach(shelfItems) { item in
                        Button { selectedFolder = item.id; prepareList() } label: { DLsiteWatchFolderCard(item: item) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if listMode == .folders {
                                    if item.id != "unfiled" {
                                        Button("快速添加作品") { editFolders(UUID(uuidString: item.id)) }
                                        Button("编辑文件夹") { editFolders(UUID(uuidString: item.id)) }.disabled(progress != nil)
                                        Button("仅删除文件夹（保留关注）", role: .destructive) { dissolveFolder(item.id) }.disabled(progress != nil)
                                        Button("删除文件夹及关注作品", role: .destructive) { requestFolderRemoval(item.id) }.disabled(progress != nil)
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    private func workGrid(_ works: [WorkItem]) -> some View {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)],
                              alignment: .leading, spacing: 12) {
                        ForEach(works) { work in
                            DLsiteWatchCard(work: work, expanded: cardMode == .expanded, minimal: cardMode == .minimal)
                                .contextMenu {
                                    Button("已购买并建档") { purchaseSelection = .init(id: work.id, title: work.title) }.disabled(progress != nil)
                                    Button("直接删除", role: .destructive) { removal = .init(codes: [work.id], title: "删除这部关注作品？") }.disabled(progress != nil)
                                    if listMode == .folders || listMode == .all {
                                    Button("加入／移出文件夹") { editMembership(work) }
                                        .disabled(progress != nil || watchContext == nil)
                                    }
                                }
                        }
                    }
    }

    private func folderPriceCard(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(theme.palette.accent).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(16).homeGlass(showsFlowers: false)
    }

    private var folderContents: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    refreshProgress
                    HStack(spacing: 12) {
                        folderPriceCard("当前价", value: folderValue?.amount.map { "¥" + $0.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0))) } ?? "待查询")
                        folderPriceCard("史低价", value: folderLow.map { "¥" + $0.formatted(.number.locale(Locale(identifier: "en_US"))) } ?? "未收录")
                    }
                    RosterControlsRow(enlarged: false, keepsSingleLine: true) {
                        Button { sortingTags = false; showingFolderSort.toggle() } label: {
                            HStack(spacing: 4) {
                                Text("\(preparedFolderWorks.count) 部 · " + sort.rawValue)
                                Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.caption2)
                            }.font(.caption).foregroundStyle(theme.palette.secondaryText).modifier(RosterSummaryFrame(enlarged: false)).frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .popover(isPresented: $showingFolderSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                                sortingPanel(isPresented: $showingFolderSort)
                            }.accessibilityLabel("文件夹作品排序")
                    } tools: {
                        HStack(spacing: 0) {
                            Button { showingFolderPriceFilter.toggle() } label: {
                                RosterToolIcon(symbol: "line.3.horizontal.decrease", active: priceFilter != "全部价格", subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                            }.popover(isPresented: $showingFolderPriceFilter) { priceFilterPanel(isPresented: $showingFolderPriceFilter) }
                                .accessibilityLabel("价格筛选：" + priceFilter)

                            Button { ascending.toggle() } label: {
                                RosterToolIcon(symbol: ascending ? "arrow.up" : "arrow.down", subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                            }.accessibilityLabel(ascending ? "升序，点击改为降序" : "降序，点击改为升序")
                            Button { cycleCardMode() } label: {
                                RosterToolIcon(symbol: cardModeSymbol, subdued: true, enlarged: false, hitWidth: AppLayout.interactionHeight)
                            }.accessibilityLabel("卡片视图，点击切换").accessibilityValue(cardMode.rawValue)
                        }.buttonStyle(.plain)
                    }
                    if preparedFolderWorks.isEmpty {
                        emptyState(priceFilter != "全部价格" || selectedTag != nil ? "没有符合筛选的作品" : "这个收纳盒还是空的", symbol: "folder", detail: priceFilter != "全部价格" || selectedTag != nil ? "可以调整价格或活动筛选。" : "通过文件夹管理或作品的长按菜单整理关注作品。")
                    } else { workGrid(preparedFolderWorks) }
                }.padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle(shelfItems.first { $0.id == selectedFolder }?.title ?? "收纳盒")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if listMode == .folders, let selectedFolder, let id = UUID(uuidString: selectedFolder) {
                        Button { editFolders(id) } label: { PageActionSymbol(symbol: "plus") }.accessibilityLabel("快速添加作品")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { refresh(preparedFolderWorks.map(\.id)) } label: { PageActionSymbol(symbol: "arrow.clockwise") }
                        .help("刷新当前文件夹中显示的 \(preparedFolderWorks.count) 部作品")
                        .accessibilityLabel("刷新当前文件夹中显示的 \(preparedFolderWorks.count) 部作品")
                        .disabled(preparedFolderWorks.isEmpty || progress != nil)
                }
                ToolbarItem(placement: .cancellationAction) { Button { selectedFolder = nil } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("关闭") }
            }
            .alert("关注清单", isPresented: Binding(get: { selectedFolder != nil && message != nil }, set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
            .sheet(isPresented: Binding(get: { membershipCode != nil }, set: { if !$0 { membershipCode = nil } })) { membershipEditor }
            .sheet(isPresented: $showingTags, onDismiss: { load(force: preparedRevision != DLsiteWatchEditing.revision) }) { DLsiteWatchTagSheet() }
            .sheet(isPresented: $showingFolders) {
                DLsiteWatchFolderSheet(folders: folderDrafts, initialFolderID: quickFolderID, works: loadedWorks ?? presentation.works, onSave: saveFolders)
            }
            .sheet(item: $purchaseSelection, onDismiss: { load(force: true) }) { DLsiteWatchPurchaseSheet(selection: $0) }
            .confirmationDialog(removal?.title ?? "删除关注", isPresented: Binding(get: { selectedFolder != nil && removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible) {
                if let pending = removal { Button("删除 \(pending.codes.count) 部关注", role: .destructive) { confirmRemoval(pending) } }
                Button("取消", role: .cancel) { removal = nil }
            } message: { Text("仅移除关注记录与对应关注封面，不删除已有作品档案、购入统计或源文件。") }
        }
    }

    private var consumptionOverview: some View {
        DLsiteWatchConsumptionCard(period: $period, mode: $overviewMode, totalValue: overviewValue, totalCount: overviewCount, missingPrices: overviewMissing, totalChange: overviewChange)
    }

    private var updatesPage: some View {
        DLsiteWatchUpdatesView(showingDates: $showingReminderDates, dateRange: reminderDates,
                               dateRevision: reminderDateRevision)
    }

    private var targetSymbol: String {
        switch targetKind { case .cv: "mic"; case .circle: "building.2"; case .translation: "character.book.closed" }
    }
    private func emptyState(_ title: String, symbol: String, detail: String) -> some View {
        VStack(spacing: 12) {
            emptyText(title, symbol: symbol)
            Text(detail).font(.caption).foregroundStyle(theme.palette.secondaryText)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(maxWidth: .infinity).homeGlass(radius: 18, showsFlowers: false)
    }
    private func emptyText(_ title: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(theme.palette.accent)
            Text(title).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
        }.frame(maxWidth: .infinity).padding(.vertical, 12)
    }
}
