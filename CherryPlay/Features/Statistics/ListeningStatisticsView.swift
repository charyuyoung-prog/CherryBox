import SwiftUI
import SwiftData

/// 只读取现有收听记录；CV冠军、榜单与趋势共享同一批可见作品。
struct ListeningStatisticsView: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @AppStorage(ReviewExclusions.firstListeningDateKey) private var firstListeningDate = ""
    @AppStorage(ListeningThresholds.workMinutesKey) private var workListeningMinutes = ListeningThresholds.defaultWorkMinutes
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @Environment(\.appTheme) private var theme
    @Environment(\.boxPageSelection) private var boxPageSelection
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @State private var rankingDescending = true
    @State private var kind: RankingKind = .actors
    @State private var sources = ListeningReviewSources()
    @State private var displayedReview: DisplayedReview?
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var workCodes: [UUID: String] = [:]
    @State private var selectedChampion: ListeningRank?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var period: ReviewPeriod = .week
    @State private var selectedDate = Date()
    @State private var showingTrendDatePicker = false
    @State private var section: ReviewSection = .calendar
    @State private var editingPurchaseListeningGoals = false
    @State private var showsLedgerSearch = false
    @State private var ledgerSort = PurchaseListeningSort()
    @State private var showsLedgerSettings = false
    @AppStorage(PurchaseListeningView.visibilityKey) private var showsPurchaseListening = false
    @AppStorage("purchaseListening.collapsed") private var ledgerCollapsed = false
    @State private var calendarSelection = ListeningCalendarSelection()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var statisticsPeriod: ReviewPeriod = .week
    @State private var heatmapStart = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: Date()) ?? Date()
    @State private var heatmapEnd = Date()

    private struct DisplayedReview {
        let exclusions: String
        let data: ListeningReviewData
        let calendarRanks: [String: [ListeningReviewData.CalendarRank]]
    }

    private struct ReviewRequest: Equatable {
        let sources: ListeningReviewSources.Request
        let exclusions: String
    }

    private struct InformationRequest: Equatable {
        let sources: [HomeGreetingCatalog.Snapshot]
        let salesPlatforms: [String?]
    }

    private var visibleWorks: [Work] { works.filter { !$0.isDeleted } }
    private var reviewData: ListeningReviewData? {
        displayedReview?.exclusions == hiddenListening ? displayedReview?.data : nil
    }
    private var interval: DateInterval? { section == .overview ? nil : ListeningHistory.interval(period, at: selectedDate) }
    var body: some View {
        let request = ReviewRequest(sources: .init(ids: visibleWorks.map(\.id), revision: sources.revision),
                                    exclusions: hiddenListening)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: adaptive.visual(HomeSectionMetrics.spacing)) {
                if let boxPageSelection {
                    BoxPageHeading(selection: boxPageSelection) {
                        if section == .purchaseListening {
                            PurchaseListeningTools(isEditing: $editingPurchaseListeningGoals, showsSearch: $showsLedgerSearch, showsSettings: $showsLedgerSettings)
                        } else {
                            TrailSummaryButton()
                        }
                    }
                }
                ReviewSectionControls(options: ReviewSection.allCases.filter { showsPurchaseListening || $0 != .purchaseListening }, section: section, select: selectSection)
            }
            .padding(.horizontal, adaptive.visual(20))
            .padding(.top, adaptive.visual(HomeSectionMetrics.spacing))
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            GeometryReader { viewport in
                ReviewScrollView(section: section) { proxy in
                    VStack(alignment: .leading, spacing: adaptive.visual(HomeSectionMetrics.spacing)) {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: adaptive.visual(HomeSectionMetrics.spacing)) {
                                if section == .purchaseListening {
                                    PurchaseListeningView(works: visibleWorks, isEditingGoals: editingPurchaseListeningGoals, showsSearch: showsLedgerSearch, sort: $ledgerSort, collapsed: $ledgerCollapsed, showsSettings: $showsLedgerSettings,
                                                          scrollToCards: { proxy.scrollTo(PurchaseListeningView.cardsTop, anchor: .top) })
                                } else if section == .calendar {
                                    ListeningReviewCalendar(selection: calendarSelection, review: reviewData,
                                                            calendarRanks: displayedReview?.exclusions == hiddenListening ? displayedReview?.calendarRanks : nil,
                                                            works: visibleWorks, information: information)
                                } else {
                                    statisticsContent
                                }
                            }
                            .compositingGroup()
                            .id(section)
                            .transition(reduceMotion ? .identity : .opacity)
                        }
                    }
                    .padding(.horizontal, adaptive.visual(20)).padding(.vertical, adaptive.visual(HomeSectionMetrics.spacing))
                    .frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
                    .frame(minHeight: max(viewport.size.height, calendarSelection.minimumContentHeight), alignment: .top)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        -geometry.frame(in: .named("listeningReviewScroll")).minY
                    } action: { offset in
                        calendarSelection.recordScrollOffset(offset)
                    }
                }
                .coordinateSpace(name: "listeningReviewScroll")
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
        .onChange(of: showsPurchaseListening, initial: true) { _, enabled in
            if !enabled, section == .purchaseListening {
                showsLedgerSettings = false
                selectSection(.calendar)
            }
        }
        .styledNavigationTitle(boxPageSelection == nil ? "收听回顾" : "")
        .toolbar(boxPageSelection == nil ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            if boxPageSelection == nil, section == .purchaseListening {
                ToolbarItem(placement: .topBarTrailing) {
                    PurchaseListeningTools(isEditing: $editingPurchaseListeningGoals, showsSearch: $showsLedgerSearch, showsSettings: $showsLedgerSettings)
                }
            }
        }
        .sheet(item: $selectedChampion) { entry in
            LibraryNavigationStack {
                LibraryView(importedWork: .constant(nil), categoryFilter: LibraryCategoryFilter(category: .actors, name: entry.name))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("返回回顾") { selectedChampion = nil } }
                    }
            }.presentationDetents([.large])
        }
        .task(id: request) {
            let expected = request.sources.revision
            guard let input = await sources.snapshot(visibleWorks), !Task.isCancelled,
                  sources.revision == expected else { return }
            guard let loaded = try? await ListeningReviewCache.shared.load(input),
                  let data = try? await loaded.review.excludingFromReview(ReviewExclusions.decode(request.exclusions)),
                  let calendarRanks = try? await data.calendarRanks(),
                  !Task.isCancelled, sources.revision == expected else { return }
            displayedReview = DisplayedReview(exclusions: request.exclusions, data: data, calendarRanks: calendarRanks)
        }
        .task(id: InformationRequest(sources: visibleWorks.map(HomeGreetingCatalog.Snapshot.init),
                                     salesPlatforms: visibleWorks.map(\.salesPlatform))) {
            let inputs = HomeGreetingCatalog.Snapshot.unique(visibleWorks)
            let loaded = await HomeGreetingCatalog.shared.load(inputs, includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            information = loaded.information
            let codes = visibleWorks.reduce(into: [UUID: String]()) { codes, work in
                codes[work.id] = WorkSalesIdentityStore.identity(for: work)?.code
            }
            if workCodes != codes { workCodes = codes }
        }
    }

    private func selectSection(_ option: ReviewSection) {
        guard section != option else { return }
        editingPurchaseListeningGoals = false
        showsLedgerSearch = false
        withTransaction(reduceMotion ? reviewCalendarSelectionTransaction() : reviewSectionTransitionTransaction()) {
            calendarSelection.prepareForSectionChange(from: section)
            if section == .statistics { statisticsPeriod = period }
            section = option
            if option == .statistics { period = statisticsPeriod }
            if option == .overview { period = .all }
        }
    }

    @ViewBuilder private var statisticsContent: some View {
        let totals = reviewData?.dailyTotals ?? [:]
        let values = reviewData?.secondsByWork(during: interval) ?? [:]
        let thresholds = ListeningThresholds(workMinutes: workListeningMinutes)
        let listened = Set(values.compactMap { id, seconds in
            thresholds.hasListenedToWork(seconds: seconds) ? id : nil
        })
        let usesTreemap = section == .overview && kind != .works
        let ranks = ListeningStatistics.ranking(visibleWorks, information: information, kind: kind, during: interval,
                                                descending: usesTreemap || rankingDescending, secondsByWork: values)
        let champion = kind == .actors && rankingDescending ? ranks.first
            : ListeningStatistics.ranking(visibleWorks, information: information, kind: .actors,
                                          during: interval, secondsByWork: values).first
        if reviewData == nil {
            ProgressView("汇总收听记录…").frame(maxWidth: .infinity)
        } else {
            if section == .statistics { championCard(champion, listened: listened) }
            if section == .statistics {
                ListeningReviewChart(dates: reviewTrendDates(period, at: selectedDate), totals: totals, monthly: period == .year,
                                     selectedDate: $selectedDate, selectedPeriod: $period, showingDate: $showingTrendDatePicker)
            } else {
                ListeningReviewHeatmap(startingAt: $heatmapStart, endingAt: $heatmapEnd, totals: totals)
            }
            if section == .overview {
                overviewMetrics(totals: totals, values: values, listened: listened)
            } else {
                reviewMetrics(totals: totals, values: values, listened: listened)
            }
            rankingCard(ranks)
        }
    }

    @ViewBuilder private func championCard(_ champion: ListeningRank?, listened: Set<UUID>) -> some View {
        if let champion {
            Button { selectedChampion = champion } label: {
                ZStack(alignment: .topTrailing) {
                    LocalArtwork(url: champion.cover)
                    LinearGradient(colors: [.black.opacity(0.08), .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "crown.fill").font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.86, blue: 0.55))
                        .padding(adaptive.visual(12)).background(.ultraThinMaterial.opacity(0.8), in: Circle()).padding(adaptive.visual(16))
                }.frame(height: ReviewChampionCardLayout.height(for: typeSize)).frame(maxWidth: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: adaptive.visual(5)) {
                            Text("\(period.title)收冠 CV").font(.caption).foregroundStyle(theme.palette.secondaryText.opacity(0.8))
                            Text(champion.name).font(.system(.title2, design: .serif).weight(.semibold)).lineLimit(2)
                            Text("\(ListeningHistory.reviewDuration(champion.seconds, compact: true)) · \(champion.workIDs.count(where: listened.contains)) 部")
                                .font(.subheadline).monospacedDigit()
                        }.foregroundStyle(theme.palette.primaryText.opacity(0.8))
                            .padding(.horizontal, adaptive.visual(14)).padding(.vertical, adaptive.visual(11))
                            .background((theme == .day ? theme.palette.backgroundTop : theme.palette.surface)
                                .opacity(reduceTransparency ? 1 : 0.62), in: RoundedRectangle(cornerRadius: adaptive.visual(14)))
                            .overlay { RoundedRectangle(cornerRadius: adaptive.visual(14)).strokeBorder(theme.palette.border.opacity(0.4), lineWidth: adaptive.stroke(0.5)) }
                            .padding(adaptive.visual(16))
                    }.homeGlass(artwork: true).clipShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
                    .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
            }.buttonStyle(.plain)
                .accessibilityLabel("\(period.title)收听最多的CV，\(champion.name)，\(ListeningHistory.reviewDuration(champion.seconds))，查看CV作品")
        } else {
            ReviewEmptyChampionCard(title: "等待收冠 CV", message: "这段时间暂无CV收听排行。", symbol: "headphones")
        }
    }

    private func overviewMetrics(totals: [String: Double], values: [UUID: Double], listened: Set<UUID>) -> some View {
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: Date())
        let days = totals.filter { $0.value > 0 }.compactMap { ListeningHistory.date($0.key) }
            .filter { $0 <= today }.sorted()
        let first = ListeningHistory.date(firstListeningDate) ?? days.first
        let elapsed = first.map { max(0, calendar.dateComponents([.day], from: $0, to: today).day ?? 0) }
        let cv = Set(listened.flatMap { information[$0]?.names(for: .actors) ?? [] })
        let datedTotal = totals.values.reduce(0, +)
        let average = days.isEmpty ? 0 : datedTotal / Double(days.count)
        let todaySeconds = totals[ListeningHistory.key(today), default: 0]
        let previousDays = days.count - (todaySeconds > 0 ? 1 : 0)
        let previousAverage = previousDays > 0 ? (datedTotal - todaySeconds) / Double(previousDays) : 0
        let change = average - previousAverage
        let comparison = previousDays == 0 ? "暂无昨日对比" : abs(change) < 60 ? "较昨日持平"
            : "较昨日" + (change > 0 ? "增长" : "下降") + ListeningHistory.reviewDuration(abs(change), compact: true)
        var longest = 0
        var streak = 0
        var previous: Date?
        for day in days {
            streak = previous.flatMap { calendar.dateComponents([.day], from: $0, to: day).day } == 1 ? streak + 1 : 1
            longest = max(longest, streak)
            previous = day
        }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(10)), count: 2), spacing: adaptive.visual(10)) {
            ReviewDetailMetricCard("听歌时长", value: ListeningHistory.reviewDuration(values.values.reduce(0, +), compact: true),
                           detail: elapsed.map { "距首次收听已\($0)天" } ?? "暂无首次收听日期")
            ReviewDetailMetricCard("作品", value: "\(listened.count) 部", detail: "\(cv.count) 位CV")
            ReviewDetailMetricCard("平均时长", value: ListeningHistory.reviewDuration(average, compact: true), detail: comparison)
            ReviewDetailMetricCard("收听天数", value: "\(days.count) 天", detail: "最长连续收听\(longest)天")
        }
    }

    private func reviewMetrics(totals: [String: Double], values: [UUID: Double], listened: Set<UUID>) -> some View {
        let calendar = ListeningHistory.calendar
        let previous = ListeningHistory.interval(period, at: ListeningHistory.shifted(selectedDate, period: period, by: -1))
        let previousTotal = ListeningStatistics.total(totals, during: previous)
        let total = values.values.reduce(0, +)
        let days = totals.compactMap { key, seconds -> Date? in
            guard seconds > 0, let day = ListeningHistory.date(key), day <= Date(),
                  interval.map({ day >= $0.start && day < $0.end }) == true else { return nil }
            return day
        }.sorted()
        let elapsed = interval.map { ListeningHistory.elapsedDays($0) } ?? 0
        let previousElapsed = previous.map { ListeningHistory.elapsedDays($0) } ?? 0
        let average = elapsed > 0 ? total / Double(elapsed) : 0
        let previousAverage = previousElapsed > 0 ? previousTotal / Double(previousElapsed) : 0
        let cv = Set(listened.flatMap { information[$0]?.names(for: .actors) ?? [] })
        var longest = 0
        var streak = 0
        var previousDay: Date?
        for day in days {
            streak = previousDay.flatMap { calendar.dateComponents([.day], from: $0, to: day).day } == 1 ? streak + 1 : 1
            longest = max(longest, streak)
            previousDay = day
        }
        let previousTitle = period == .year ? "上年" : period.previousTitle
        func comparison(_ difference: Double) -> String {
            if difference == 0 { return "比\(previousTitle)持平" }
            return "比\(previousTitle)" + (difference > 0 ? "多" : "少") + ListeningHistory.reviewDuration(abs(difference), compact: true)
        }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(10)), count: 2), spacing: adaptive.visual(10)) {
            ReviewDetailMetricCard("听歌时长", value: ListeningHistory.reviewDuration(total, compact: true), detail: comparison(total - previousTotal))
            ReviewDetailMetricCard("收听天数", value: "\(days.count) 天", detail: "最长连续收听\(longest)天")
            ReviewDetailMetricCard("作品", value: "\(listened.count) 部", detail: "\(cv.count) 位CV")
            ReviewDetailMetricCard("平均时长", value: ListeningHistory.reviewDuration(average, compact: true), detail: comparison(average - previousAverage))
        }
    }

    private var rankingOrderButton: some View {
        HomeRankingOrderButton(descending: $rankingDescending, title: "收听排行")
    }

    private func rankingCard(_ rankings: [ListeningRank]) -> some View {
        // 在行闭包外汇总一次，避免每行读取 count 时重新遍历全库音轨。
        // 榜单只展示排名；详情入口仅保留冠军卡。
        let entries = Array(rankings.prefix(10))
        let lastIndex = entries.count - 1
        let usesTreemap = section == .overview && kind != .works
        return HomeSection(title: "收听排行", showsFlowers: false, titleStyle: .headline, compactHeading: true, accessory: {
            if !usesTreemap { rankingOrderButton }
        }) {
            VStack(spacing: adaptive.visual(HomeSectionMetrics.spacing)) {
                Picker("榜单分类", selection: $kind) {
                    Text("CV").tag(RankingKind.actors)
                    Text("社团").tag(RankingKind.circles)
                    Text("作品").tag(RankingKind.works)
                }.pickerStyle(.segmented)
                VStack(spacing: adaptive.visual(12)) {
                    if entries.isEmpty {
                        Text(kind == .works ? "暂无作品收听排行" : "暂无\(kind == .actors ? "CV" : "社团")收听排行")
                            .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).padding(.vertical, adaptive.visual(24))
                    } else if usesTreemap {
                        ReviewContributorTreemap(entries: entries.map { entry in
                            .init(id: entry.id, name: entry.name, cover: entry.cover, value: entry.seconds,
                                  valueLabel: ListeningHistory.reviewDuration(entry.seconds, compact: true))
                        }, kind: kind == .actors ? .cv : .circle, metric: "累计收听时长")
                        .id(kind)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            let code = entry.workIDs.first.flatMap { workCodes[$0] }
                            let name = showWorkCodes && kind == .works ? code ?? entry.name : entry.name
                            HStack(spacing: adaptive.visual(12)) {
                                HomeRankNumber(position: index + 1)
                                LocalArtwork(url: entry.cover, maximumPixels: 192).frame(width: adaptive.visual(64), height: adaptive.visual(48))
                                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                                VStack(alignment: .leading, spacing: adaptive.visual(5)) {
                                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(ListeningHistory.reviewDuration(entry.seconds)).font(.caption).foregroundStyle(theme.palette.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, adaptive.visual(5))
                            .accessibilityElement(children: .combine)
                            if index < lastIndex { Divider().opacity(0.4) }
                        }
                    }
                }
            }
        }
    }

}
