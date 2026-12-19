import SwiftUI
import SwiftData

/// 本地消费排行榜，榜单与购买日历均引用原作品。
struct PurchaseRankingView: View {
    struct PreparedRecords {
        let sources: [HomeGreetingCatalog.Snapshot]
        let records: [PurchaseRecord]
        let failedIDs: Set<UUID>
    }

    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @Environment(\.appTheme) private var theme
    @Environment(\.boxPageSelection) private var boxPageSelection
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @State private var prepared: PreparedRecords?
    @MainActor private static var cachedRecords: PreparedRecords?
    @State private var category: LibraryCategory = .actors
    @State private var workTitles: [UUID: String] = [:]
    @State private var rankingDescending = true
    @State private var sort: PurchaseSort = .count
    @State private var period: ReviewPeriod = .all
    @State private var selectedDate = Date()
    @State private var showingTrendDatePicker = false
    @State private var section: ReviewSection
    @State private var statisticsPeriod: ReviewPeriod
    @State private var calendarSelection = ListeningCalendarSelection()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heatmapStart = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: Date()) ?? Date()
    @State private var heatmapEnd = Date()
    @State private var trendMetric: PurchaseTrendMetric = .spending
    @State private var selectedChampion: PurchaseRank?
    private struct TitleRequest: Equatable {
        struct WorkInput: Equatable {
            let id: UUID
            let customTitle: String
            let officialTitle: String
            let archive: Data?
            let salesPlatform: String?
        }
        let works: [WorkInput]
        let showCodes: Bool
    }

    init(period: ReviewPeriod = .all, sort: PurchaseSort = .count, category: LibraryCategory = .actors,
         prepared: PreparedRecords? = nil, initialSection: ReviewSection = .calendar) {
        _section = State(initialValue: initialSection)
        let statisticsPeriod: ReviewPeriod = period == .day || period == .all ? .week : period
        _period = State(initialValue: initialSection == .overview ? .all : statisticsPeriod)
        _statisticsPeriod = State(initialValue: statisticsPeriod)
        _sort = State(initialValue: sort)
        _category = State(initialValue: category)
        _prepared = State(initialValue: prepared)
    }
    var body: some View {
        let ids = Set(works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }.map(\.id))
            .subtracting(ReviewExclusions.decode(hiddenPurchases))
        let sources = works.map { HomeGreetingCatalog.Snapshot($0) }
        let titleRequest = category == .works ? TitleRequest(works: works.map { work in
            .init(id: work.id, customTitle: work.customTitle, officialTitle: work.officialTitle,
                  archive: work.overviewArchive, salesPlatform: work.salesPlatform)
        }, showCodes: showWorkCodes) : nil
        let prepared = [self.prepared, Self.cachedRecords].compactMap { $0 }.first { $0.sources == sources }
        let visible = (prepared?.records ?? []).filter { ids.contains($0.id) }
        let failedCount = prepared?.failedIDs.intersection(ids).count ?? 0
        let totals = PurchaseStatistics.dailyTotals(visible)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                if let boxPageSelection {
                    BoxPageHeading(selection: boxPageSelection) {
                        TrailSummaryButton()
                    }
                }
                ReviewSectionControls(options: ReviewSection.allCases, section: section, select: selectSection)
            }
            .padding(.horizontal, 20).padding(.top, HomeSectionMetrics.spacing)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                                if prepared == nil {
                                    ProgressView("读取购买资料…").frame(maxWidth: .infinity)
                                } else if section == .calendar {
                                    PurchaseReviewCalendar(selection: calendarSelection, totals: totals, records: visible, works: works)
                                } else {
                                    statisticsContent(visible: visible, totals: totals)
                                }
                            }
                            .compositingGroup()
                            .id(section)
                            .transition(reduceMotion ? .identity : .opacity)
                        }
                        if failedCount > 0 {
                            Text("\(failedCount) 部作品的本地资料读取失败，本次未计入。退出后重新打开可重试。")
                                .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, HomeSectionMetrics.spacing)
                    .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
                    .frame(minHeight: max(viewport.size.height, calendarSelection.minimumContentHeight), alignment: .top)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        -geometry.frame(in: .named("purchaseReviewScroll")).minY
                    } action: { offset in
                        calendarSelection.recordScrollOffset(offset)
                    }
                }
                .coordinateSpace(name: "purchaseReviewScroll")
                .onChange(of: viewport.size.height, initial: true) { _, height in
                    calendarSelection.viewportHeight = height
                }
            }
        }
        .allowsHitTesting(!showingTrendDatePicker)
        .accessibilityHidden(showingTrendDatePicker)
        .overlay {
            if showingTrendDatePicker {
                ReviewTrendDatePicker(date: $selectedDate, period: period, dismiss: { showingTrendDatePicker = false })
            }
        }
        .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle(boxPageSelection == nil ? "消费回顾" : "")
        .toolbar(boxPageSelection == nil ? .visible : .hidden, for: .navigationBar)
        .sheet(item: $selectedChampion) { entry in
            LibraryNavigationStack {
                LibraryView(importedWork: .constant(nil), categoryFilter: LibraryCategoryFilter(category: .actors, name: entry.name))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("返回回顾") { selectedChampion = nil } }
                    }
            }.presentationDetents([.large])
        }
        .task(id: titleRequest) {
            guard titleRequest != nil else { return }
            let titles = works.reduce(into: [UUID: String]()) { titles, work in
                titles[work.id] = work.presentedTitle(showCode: showWorkCodes)
            }
            if workTitles != titles { workTitles = titles }
        }
        .task(id: sources) {
            if let prepared, prepared.sources == sources, prepared.failedIDs.isEmpty { return }
            let catalog = await HomeGreetingCatalog.shared.load(sources, includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            let worker = Task.detached {
                var records = catalog.sources.filter { !catalog.unreadableIDs.contains($0.id) }.map { source in
                    PurchaseRecord(id: source.id, overview: source.overview,
                                   customCV: source.customCV, customCVAliases: source.customCVAliases,
                                   preparedInformation: catalog.information[source.id])
                }
                var failed = Set<UUID>()
                // 共享资料缓存中的读取失败项仍允许重新进入时重试。
                for source in sources where catalog.unreadableIDs.contains(source.id) {
                    if Task.isCancelled { break }
                    do {
                        let overview = try WorkPresentation.overview(relativePath: source.directory, archivedData: source.archive)
                        records.append(PurchaseRecord(id: source.id, overview: overview, customCV: source.cv, customCVAliases: source.aliases))
                    } catch {
                        failed.insert(source.id)
                    }
                }
                return (records, failed)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            let result = PreparedRecords(sources: sources, records: loaded.0, failedIDs: loaded.1)
            self.prepared = result
            Self.cachedRecords = result
        }
    }

    private func selectSection(_ option: ReviewSection) {
        guard section != option else { return }
        withTransaction(reduceMotion ? reviewCalendarSelectionTransaction() : reviewSectionTransitionTransaction()) {
            calendarSelection.reserveCurrentScrollOffset()
            if section == .statistics { statisticsPeriod = period }
            section = option
            if option == .statistics { period = statisticsPeriod }
            if option == .overview { period = .all }
        }
    }

    @ViewBuilder private func statisticsContent(visible: [PurchaseRecord], totals: [String: PurchaseDaySummary]) -> some View {
        let selected = PurchaseStatistics.records(visible, during: section == .overview ? nil : ListeningHistory.interval(period, at: selectedDate))
        let usesTreemap = section == .overview && category != .works
        let ranks = PurchaseStatistics.ranking(selected, category: category,
                                               sort: usesTreemap || category == .works ? .spending : sort,
                                               descending: usesTreemap || rankingDescending, workTitles: workTitles)
        let entries = Array((usesTreemap ? ranks.filter { $0.total > 0 } : ranks).prefix(10))
        let lastIndex = entries.count - 1
        if section == .statistics {
            let champion = PurchaseStatistics.ranking(selected, category: .actors, sort: .spending)
                .first { $0.pricedCount > 0 && $0.total > 0 }
            championCard(champion, emptyMessage: championEmptyMessage(selected: selected, visible: visible))
            PurchaseReviewChart(
                dates: reviewTrendDates(period, at: selectedDate),
                totals: totals, monthly: period == .year,
                selectedDate: $selectedDate, period: $period, metric: $trendMetric, showingDate: $showingTrendDatePicker)
        } else {
            PurchaseReviewHeatmap(startingAt: $heatmapStart, endingAt: $heatmapEnd, totals: totals)
        }
        summary(selected, visible: visible)
        let undated = visible.filter { $0.hasPurchase && $0.date == nil }.count
        if undated > 0 {
            Text("\(undated) 部未填购入日期")
                .font(.caption).foregroundStyle(theme.palette.secondaryText)
        }
        HomeSection(title: "消费排行", showsFlowers: false, titleStyle: .headline, compactHeading: true, accessory: {
            if !usesTreemap { rankingOrderButton }
        }) {
            Picker("榜单分类", selection: $category) {
                Text("CV").tag(LibraryCategory.actors)
                Text("社团").tag(LibraryCategory.circles)
                Text("作品").tag(LibraryCategory.works)
            }.pickerStyle(.segmented)
            if usesTreemap {
                ReviewContributorTreemap(entries: entries.map { entry in
                    .init(id: entry.id, name: entry.name, cover: entry.cover,
                          value: NSDecimalNumber(decimal: entry.total).doubleValue,
                          valueLabel: purchaseUnit.money(entry.total))
                }, kind: category == .actors ? .cv : .circle, metric: "累计消费金额")
                .id(category)
            } else {
                if category != .works {
                    Picker("排名依据", selection: $sort) {
                        ForEach(PurchaseSort.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                if category == .works && workTitles.isEmpty && !entries.isEmpty {
                    ProgressView("读取作品名称…").frame(maxWidth: .infinity)
                } else if entries.isEmpty {
                    ContentUnavailableView("暂无购买排行", systemImage: "chart.bar", description: Text("试试切换统计周期。"))
                } else {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        HStack(spacing: 12) {
                            HomeRankNumber(position: index + 1)
                            LocalArtwork(url: entry.cover, maximumPixels: 192).frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    .foregroundStyle(theme.palette.primaryText)
                                if category == .works {
                                    purchaseUnit.amountLine(entry.pricedCount > 0 ? entry.total : nil, prefix: "购入价 ", missing: "未填写")
                                } else {
                                    purchaseUnit.amountLine(entry.pricedCount > 0 ? entry.total : nil, prefix: "\(entry.records.count) 部 · 花费 ", missing: "未填写")
                                    purchaseUnit.amountLine(entry.average, prefix: "均价 ", missing: "未填写")
                                }
                            }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                            Spacer(minLength: 0)
                        }.padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                        if index < lastIndex { Divider().opacity(0.4) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func championCard(_ champion: PurchaseRank?, emptyMessage: String) -> some View {
        if let champion {
            Button { selectedChampion = champion } label: {
                ZStack(alignment: .topTrailing) {
                    LocalArtwork(url: champion.cover)
                    LinearGradient(colors: [.black.opacity(0.08), .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "crown.fill").font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.86, blue: 0.55))
                        .padding(12).background(.ultraThinMaterial.opacity(0.8), in: Circle()).padding(16)
                }.frame(height: ReviewChampionCardLayout.height(for: typeSize)).frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(period.title)销冠 CV").font(.caption).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                            Text(champion.name).font(.system(.title2, design: .serif).weight(.semibold)).lineLimit(2)
                            purchaseUnit.amountLine(champion.total, suffix: " · \(champion.records.count) 部")
                                .font(.subheadline).monospacedDigit()
                            if champion.pricedCount < champion.records.count {
                                Text("\(champion.records.count - champion.pricedCount) 部未填购入价").font(.caption2)
                            }
                        }.foregroundStyle(theme.palette.primaryText.opacity(0.8))
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background((theme == .day ? theme.palette.backgroundTop : theme.palette.surface)
                                .opacity(reduceTransparency ? 1 : 0.62), in: RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.palette.border.opacity(0.4), lineWidth: 0.5) }
                            .padding(16)
                    }.homeGlass(artwork: true).clipShape(RoundedRectangle(cornerRadius: 22))
                    .contentShape(RoundedRectangle(cornerRadius: 22))
            }.buttonStyle(.plain)
                .accessibilityLabel("\(period.title)消费最多的CV，\(champion.name)，\(purchaseUnit.money(champion.total))，查看CV作品")
        } else {
            ReviewEmptyChampionCard(title: "等待销冠 CV", message: emptyMessage, symbol: "bag")
        }
    }

    private func championEmptyMessage(selected: [PurchaseRecord], visible: [PurchaseRecord]) -> String {
        if selected.isEmpty {
            return visible.contains(where: \.hasPurchase)
                ? "这段时间没有购买记录，换个周期看看吧。"
                : "记录第一笔购入后，这里会自动展示你的销冠 CV。"
        }
        if selected.allSatisfy({ $0.price == nil }) { return "已有购买记录，填入购入价和 CV 资料后，销冠会自动出现。" }
        if selected.allSatisfy({ ($0.price ?? 0) == 0 }) { return "已有免费购买记录。有已记录的支出后，销冠会自动出现。" }
        return "已有消费记录，补充作品的 CV 资料后，这里会自动显示销冠。"
    }

    private var rankingOrderButton: some View {
        HomeRankingOrderButton(descending: $rankingDescending, title: "消费排行")
    }

    private func summary(_ values: [PurchaseRecord], visible: [PurchaseRecord]) -> some View {
        let current = PurchaseStatistics.summary(values)
        let isOverview = section == .overview
        let previous = isOverview ? PurchaseDaySummary() : PurchaseStatistics.summary(PurchaseStatistics.records(visible,
            during: PurchaseStatistics.comparisonInterval(period, at: selectedDate)))
        let days = PurchaseStatistics.dailyTotals(values)
        let cvCount = Set(values.flatMap { $0.info.names(for: .actors).map { $0.precomposedStringWithCanonicalMapping } }).count
        let firstDay = values.compactMap(\.date).min()
        let elapsed = firstDay.map { max(0, ListeningHistory.calendar.dateComponents([.day], from: $0, to: ListeningHistory.calendar.startOfDay(for: Date())).day ?? 0) }
        let highest = values.compactMap(\.price).max()
        let previousTitle = period == .year ? "上年" : period.previousTitle
        let comparisonTitle = previousTitle + ((ListeningHistory.interval(period, at: selectedDate)?.end ?? .distantPast) > Date() ? "同期" : "")
        func comparison(_ amount: Decimal?, _ old: Decimal?) -> String {
            guard let amount, let old else { return "暂无可比较金额" }
            let difference = amount - old
            if difference == 0 { return "比\(comparisonTitle)持平" }
            return "比\(comparisonTitle)" + (difference > 0 ? "多 " : "少 ") + purchaseUnit.money(abs(difference))
        }
        let purchaseDays = ReviewDetailMetricCard("购入天数", value: "\(days.count) 天", detail: "单日最多购入 \(days.values.map(\.count).max() ?? 0) 部")
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ReviewDetailMetricCard(isOverview ? "累计花费" : "总花费", value: purchaseUnit.money(current.amount),
                    detail: isOverview ? (elapsed.map { "距首次购入已 \($0) 天" } ?? "暂无首次购入日期") : comparison(current.amount, previous.amount))
                if !isOverview { purchaseDays }
                ReviewDetailMetricCard("作品", value: "\(current.count) 部", detail: "\(cvCount) 位 CV")
                ReviewDetailMetricCard("平均购入价", value: current.average.map { purchaseUnit.money($0) } ?? "—",
                    detail: isOverview ? (highest.map { "最高购入价 " + purchaseUnit.money($0) } ?? "暂无购入价") : comparison(current.average, previous.average))
                if isOverview { purchaseDays }
            }
            if current.missingPrices > 0 {
                Text("\(current.missingPrices) 部未填购入价")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }
}
