import SwiftUI
import SwiftData
import UIKit
import Photos
import ImageIO

struct MonthlyListeningSummary: View {
    @Environment(\.appLayout) private var adaptive
    enum Kind: String {
        case listening = "收听总结"
        case purchase = "消费总结"
    }

    @State private var selectedKind: Kind?
    private var kind: Kind? { initialKind ?? selectedKind }
    @State private var purchase: PurchaseReport?
    @AppStorage(ReviewExclusions.purchaseKey) private var purchaseExclusions = ""
    @AppStorage(ReviewExclusions.firstPurchaseDateKey) private var firstPurchaseDate = ""
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = "pt"

    var isAnnual = false
    var initialKind: Kind? = nil
    let onClose: () -> Void

    private var periodName: String { isAnnual ? "年份" : "月份" }
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReviewExclusions.listeningKey) private var exclusions = ""
    @AppStorage(ListeningThresholds.workMinutesKey) private var workListeningMinutes = ListeningThresholds.defaultWorkMinutes
    @Environment(\.modelContext) private var modelContext
    @State private var posterWidth: CGFloat = 390
    @State private var posterHeight: CGFloat = 740
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @AppStorage(ArtworkPrivacy.key) private var hideArtwork = false
    @AppStorage(ArtworkPrivacyMode.key) private var savedArtworkMode = ArtworkPrivacyMode.glass.rawValue
    @State private var previewStickerSeed = UUID()

    private var coverPrivacyMode: ArtworkPrivacyMode? {
        hideArtwork ? .saved(savedArtworkMode) : nil
    }

    @State private var page: Page = .overview
    @State private var prepared: PreparedSummary?
    @State private var loadFailed = false
    @State private var selectedMonth: Date?
    @State private var pickerYear = ListeningHistory.calendar.component(.year, from: Self.latestCompletedMonth)
    @State private var pickerMonth = ListeningHistory.calendar.component(.month, from: Self.latestCompletedMonth)
    @State private var exportFailed = false
    @State private var showingExport = false
    @State private var showingExportChoices = false
    @State private var exportOptions = MonthlyExportOptions()
    @State private var exportIdentities: [UUID: MonthlyExportIdentity] = [:]
    @State private var savingPhoto = false
    @State private var photoMessage: String?

    private enum Page: Hashable {
        case overview, yearCalendar, purchaseVoiceSeasons, works, workSeasons, voices, voiceSeasons, circles, characters, unheard, deals, purchaseListening, budget, premium
    }

    private nonisolated struct RankedItem: Identifiable, Sendable {
        let id: String
        let name: String
        let minutes: String
        var cover: CGImage?
        var listeningDetail: String?
        var barFraction: Double = 0
        var actor: String?
        var silhouette: String?
        var ownerWorkID: UUID?
    }

    private struct PeriodWork {
        let artwork: RankedItem
        let voices: [String]
        let circles: [String]
    }

    private struct SpendingGroup: Identifiable {
        let id: String
        let name: String
        var amount: Decimal = 0
        var count = 0
        var pricedCount = 0
    }

    private struct PricedWork {
        let record: PurchaseRecord
        let price: Decimal
    }

    private struct DiscountedWork {
        let purchase: PricedWork
        let original: Decimal
        var savedRate: Decimal { (original - purchase.price) / original }
    }

    private struct AnnualPurchaseHighlights {
        let dayCount: Int
        let daily: [String: PurchaseDaySummary]
        let firstPurchase: Date?
        let daysSinceFirstPurchase: Int?
        let lifetimePurchaseDays: Int
        let voiceCount: Int
        let firstVoice: String?
        let circleCount: Int
        let mostWorksForOneCircle: Int
        let topVoice: SpendingGroup?
        let voiceCovers: [RankedItem]
        let monthlyVoices: [String: RankedItem]
        let peakMonth: (month: Int, amount: Decimal)?
        let peakDay: (date: Date, count: Int)?
        let lowestPrice: (price: Decimal, count: Int)?
        let highestPrice: (price: Decimal, count: Int)?
        let savings: Decimal?
    }

    private struct PurchaseAward {
        let title: String
        let description: String
        let entry: RankedItem?
        let prefix: String
        let value: String?
        let suffix: String
    }

    private struct PurchaseReport {
        let annualHighlights: AnnualPurchaseHighlights?
        let date: Date
        let summary: PurchaseDaySummary
        let comparison: String
        let bars: [Double]
        let voices: [SpendingGroup]
        let ranking: [RankedItem]
        let circleRanking: [RankedItem]
        let rankedVoiceCount: Int
        let rankedCircleCount: Int
        let periodEndpoints: (first: PeriodWork?, last: PeriodWork?)
        let calendarPicks: [RankedItem]
        let budgetPicks: [RankedItem]
        let budgetCount: Int
        let budgetSpending: Decimal
        let premiumPicks: [RankedItem]
        let premiumCount: Int
        let premiumMax: Decimal?
        let biggestSavings: [RankedItem]
        let highestPrices: [RankedItem]
        let mostListened: [RankedItem]
        let leastListened: [RankedItem]
        let unheardCount: Int
        let annualAwards: [PurchaseAward]
        let savings: Decimal?
        let unit: PurchaseUnit
    }

    private var pages: [Page] {
        if kind == .purchase {
            let details: [Page] = [.voices, .circles, .budget, .deals, .purchaseListening]
            return isAnnual
                ? [.overview, .yearCalendar, .voices, .purchaseVoiceSeasons, .circles, .budget, .premium, .purchaseListening]
                : [.overview] + details
        }
        if isAnnual { return [.overview, .yearCalendar, .works, .workSeasons, .voices, .voiceSeasons, .circles, .characters] }
        return [.overview, .works, .voices, .circles, .characters, .unheard]
    }

    private struct PreparedSummary {
        let date: Date
        let month: Month
        let covers: [String: CGImage]
        let grid: (days: [Date?], weekdays: [String])
        let bars: [Double]
        let duration: String
        let comparison: String
        let average: String
        let workRanking: [RankedItem]
        let workCount: Int
        let mostDaysForOneWork: Int
        let trackRanking: [RankedItem]
        let voiceRanking: [RankedItem]
        let voiceCount: Int
        let rankedVoiceCount: Int
        let firstVoice: String?
        let circleRanking: [RankedItem]
        let rankedCircleCount: Int
        let periodEndpoints: (first: PeriodWork?, last: PeriodWork?)
        let purchasedCircleCount: Int
        let firstCircle: String?
        let characterRanking: [RankedItem]
        let unheard: [RankedItem]
        let unheardCount: Int
        let monthlyWorks: [String: RankedItem]
        let monthlyVoices: [String: RankedItem]
    }

    private struct Request: Equatable {
        let month: Date
        let exclusions: String
        let thresholds: ListeningThresholds
    }

    private nonisolated struct Month: Sendable {
        var seconds = 0.0
        var daily: [String: Double] = [:]
        var longestSeconds = 0.0

        static func compactDuration(_ seconds: Double) -> String {
            let minutes = seconds.isFinite && seconds > 0
                ? Int(min(seconds / 60, Double(Int32.max))) : 0
            return String(format: "%02dh %02dm", minutes / 60, minutes % 60)
        }

        static func minutes(_ seconds: Double) -> String {
            guard seconds.isFinite, seconds >= 0 else { return "—" }
            if seconds > 0 && seconds < 60 { return "不到 1 分钟" }
            return "\(Int(min(seconds / 60, Double(Int32.max)))) 分钟"
        }

        static func duration(_ seconds: Double) -> String {
            if seconds == 0 { return "0 分钟" }
            if seconds < 60 { return "不到 1 分钟" }
            let minutes = Int(min(seconds / 60, Double(Int32.max)))
            return minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时 \(minutes % 60) 分钟"
        }
    }

    private var calendar: Calendar { ListeningHistory.calendar }
    private static var latestCompletedMonth: Date {
        let calendar = ListeningHistory.calendar
        let start = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        return calendar.date(byAdding: .month, value: -1, to: start) ?? start
    }

    @ViewBuilder var body: some View {
        let request = selectedMonth.map {
            Request(month: $0, exclusions: kind == .purchase ? purchaseExclusions : exclusions,
                    thresholds: ListeningThresholds(workMinutes: workListeningMinutes))
        }
        let readyDate = kind == .purchase ? purchase?.date : prepared?.date
        let isReady = selectedMonth != nil && readyDate == selectedMonth
        let picker = ZStack {
            if !isReady {
                Color.black.opacity(theme == .day ? 0.20 : 0.42)
                    .ignoresSafeArea()
                    .onTapGesture { if selectedMonth == nil { onClose() } }
                    .accessibilityHidden(true)
                if kind == nil {
                    VStack(spacing: 12) {
                        Text(isAnnual ? "年度总结" : "月度总结").font(.headline)
                        HStack(spacing: 12) {
                            kindButton(.listening, icon: "headphones")
                            kindButton(.purchase, icon: "bag")
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 320)
                    .homeGlass(radius: 24, showsFlowers: false)
                    .background {
                        if theme == .day { HomeSettingsCardSurface(radius: 24) }
                        else { RoundedRectangle(cornerRadius: 24).fill(theme.palette.backgroundBottom) }
                    }
                    .padding(.horizontal, 24)
                } else if selectedMonth == nil {
                    monthPicker
                } else {
                    VStack(spacing: 16) {
                        if loadFailed {
                            Text("记录读取失败")
                        } else {
                            ProgressView("正在生成\(kind?.rawValue ?? "总结")")
                        }
                        Button(loadFailed ? "返回\(periodName)选择" : "取消并返回\(periodName)选择", action: returnToMonthPicker)
                    }
                    .padding(24)
                    .foregroundStyle(theme.palette.primaryText)
                    .homeGlass(radius: 24, showsFlowers: false)
                    .background {
                        if theme == .day { HomeSettingsCardSurface(radius: 24) }
                        else { RoundedRectangle(cornerRadius: 24).fill(theme.palette.backgroundBottom) }
                    }
                    .padding(.horizontal, 24)
                }
            } else {
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(.isModal)
        .task(id: request) {
            guard let request, readyDate != request.month else { return }
            if kind == .purchase { await generatePurchase(request) }
            else { await generateMonth(request) }
        }
        let showsReport = Binding(get: { isReady }, set: { if !$0 { onClose() } })
        if isAnnual && UIDevice.current.userInterfaceIdiom == .pad {
            picker.fullScreenCover(isPresented: showsReport) { reportPresentation(isReady: isReady) }
        } else {
            picker.sheet(isPresented: showsReport) { reportPresentation(isReady: isReady) }
        }
    }

    private func reportPresentation(isReady: Bool) -> some View {
        LibraryNavigationStack {
            Group {
                if let month = selectedMonth, isReady {
                    GeometryReader { viewport in
                        let width = min(viewport.size.width, 540)
                        let height = viewport.size.height
                        TabView(selection: $page) {
                            ForEach(pages, id: \.self) { item in
                                reportPage(item, date: month, exporting: false, height: height)
                                    .frame(width: width)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    .clipped()
                                    .tag(item)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .background { recordBackdrop(exporting: false) }
                        .overlay(alignment: .top) {
                            pageProgress(page)
                                .padding(.horizontal, adaptive.pageInset)
                                .frame(width: width)
                                .padding(.top, 17)
                                .allowsHitTesting(false)
                        }
                        .onChange(of: CGSize(width: width, height: height), initial: true) { _, size in
                            if size.width > 0 && size.height > 0 {
                                posterWidth = size.width
                                posterHeight = size.height
                            }
                        }
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                    .background { MonthlySummaryAtmosphere(exporting: false).ignoresSafeArea() }
                }
            }
            .environment(\.monthlyCoverPrivacyMode, coverPrivacyMode)
            .environment(\.monthlyStickerSeed, previewStickerSeed)
            .foregroundStyle(theme.palette.primaryText)
            .styledNavigationTitle("\(isAnnual ? "年度" : "月度")\(kind?.rawValue ?? "总结")")
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onClose)
                }
                if isReady {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { showingExportChoices = true } label: {
                            Label("导出全部页面", systemImage: "square.and.arrow.up")
                        }
                        .disabled(savingPhoto)
                    }
                }
            }
            .alert("图片生成失败", isPresented: $exportFailed) { Button("好", role: .cancel) {} }
            .confirmationDialog("导出全部页面", isPresented: $showingExportChoices, titleVisibility: .visible) {
                Button("保存到相册") { exportPosters() }
                Button("自定义到相册") {
                    exportOptions = MonthlyExportOptions()
                    showingExport = true
                }
            }
            .alert("相册", isPresented: Binding(get: { photoMessage != nil }, set: { if !$0 { photoMessage = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(photoMessage ?? "") }

        }
        .overlay {
            if showingExport {
                MonthlyExportOptionsPanel(options: $exportOptions, dismiss: { showingExport = false }) {
                    let options = exportOptions
                    showingExport = false
                    exportPosters(options: options)
                }
            }
        }
    }

    private func returnToMonthPicker() {
        selectedMonth = nil
        page = .overview
        prepared = nil
        purchase = nil
        loadFailed = false
    }

    private func kindButton(_ option: Kind, icon: String) -> some View {
        Button {
            selectedKind = option
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                Text(option.rawValue).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(theme.palette.primaryText)
            .frame(maxWidth: .infinity, minHeight: 72)
            .homeGlass(radius: 16, showsFlowers: false)
        }
        .buttonStyle(.plain)
    }

    private var monthPicker: some View {
        let latestMonth = Self.latestCompletedMonth
        let latestYear = calendar.component(.year, from: isAnnual ? .now : latestMonth)
        let latestDate = isAnnual ? (calendar.dateInterval(of: .year, for: .now)?.start ?? .now) : latestMonth
        let lastMonth = pickerYear == latestYear ? calendar.component(.month, from: latestMonth) : 12
        let date = calendar.date(from: DateComponents(year: pickerYear, month: isAnnual ? 1 : pickerMonth))
        return SummaryDatePickerPanel(title: "选择\(periodName)",
                                      dismissLabel: initialKind == nil ? "返回总结类型" : "关闭总结",
                                      applyLabel: "查看总结", canApply: date.map { $0 <= latestDate } ?? false,
                                      dismiss: {
                                          if initialKind == nil { selectedKind = nil }
                                          else { onClose() }
                                      }, apply: {
                                          guard let date, date <= latestDate else { return }
                                          loadFailed = false
                                          selectedMonth = date
                                      }) {
            HStack(spacing: 0) {
                Picker("年份", selection: $pickerYear) {
                    ForEach(1900...latestYear, id: \.self) { year in
                        Text(String(year) + " 年").tag(year)
                    }
                }
                if !isAnnual {
                    Picker("月份", selection: $pickerMonth) {
                        ForEach(1...lastMonth, id: \.self) { month in
                            Text("\(month) 月").tag(month)
                        }
                    }
                }
            }
            .onChange(of: lastMonth) { _, limit in pickerMonth = min(pickerMonth, limit) }
            .pickerStyle(.wheel)
            .frame(height: 135)
            .clipped()

        }
        .onAppear {
            if isAnnual { pickerYear = latestYear }
        }
    }

    private func poster(_ date: Date, exporting: Bool, minimumHeight: CGFloat = 0) -> some View {
        let summary = prepared?.date == date ? prepared : nil
        let selectedSummary = summary?.month
        let month = selectedSummary.flatMap { $0.daily.isEmpty ? nil : $0 }
        let title = "\(calendar.component(.year, from: date).formatted(.number.grouping(.never))) 年 \(calendar.component(.month, from: date)) 月"
        let headlineSize: CGFloat = 19
        let numberFont = Font.system(size: headlineSize, weight: .bold, design: .rounded)
        let monthText = highlightedMonth(title, size: headlineSize)
        let currentCovers = prepared?.date == date ? (prepared?.covers ?? [:]) : [:]
        let modules = VStack(alignment: .leading, spacing: 18) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit()
                        .frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    summaryExportWordmark
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            listeningSummaryCard {
                VStack(alignment: .leading, spacing: 19) {
                    if let month {
                        let duration = Text(summary?.duration ?? "—").font(numberFont).foregroundColor(theme.palette.primaryText)
                        let days = Text("\(month.daily.count) 天").font(numberFont).foregroundColor(theme.palette.primaryText)
                        let works = Text("\(summary?.workCount ?? 0)").font(numberFont).foregroundColor(theme.palette.primaryText)
                        Text("\(monthText)\n你收听了 \(duration)\n有声陪伴了 \(days)\n收听了 \(works) 部作品")
                            .foregroundStyle(theme.palette.secondaryText)
                            .font(.system(size: headlineSize)).lineSpacing(10).fixedSize(horizontal: false, vertical: true)
                        dailyBars(summary?.bars ?? [])
                    } else if loadFailed {
                        Text("记录读取失败").font(.system(size: 18)).fixedSize(horizontal: false, vertical: true)
                        dailyBars(summary?.bars ?? [])
                    } else if selectedSummary == nil {
                        Text("正在读取收听记录").font(.system(size: 18)).fixedSize(horizontal: false, vertical: true)
                        dailyBars(summary?.bars ?? [])
                    } else {
                        let works = Text("0").font(numberFont).foregroundColor(theme.palette.primaryText)
                        Text("\(monthText)\n这个月还没有收听记录\n收听了 \(works) 部作品")
                            .foregroundStyle(theme.palette.secondaryText)
                            .font(.system(size: headlineSize)).lineSpacing(10).fixedSize(horizontal: false, vertical: true)
                        dailyBars(summary?.bars ?? [])
                    }
                }
                .modifier(MonthlyMarkerStyle(color: markerColor))
            }

            Group {
                HStack(alignment: .top, spacing: 14) {
                    if isAnnual {
                        metric("最长收听", value: month.map { Month.minutes($0.longestSeconds) } ?? "—")
                    } else {
                        metric("与上月相比", value: summary?.comparison ?? "—")
                    }
                    metric("平均每天", value: summary?.average ?? "—")
                }
                if let summary {
                    calendarCard(summary.grid, daily: summary.month.daily, covers: currentCovers)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 22)
                        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, exporting ? 20 : adaptive.pageInset).padding(.top, exporting ? 24 : adaptive.visual(24))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        return modules.frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func listeningSummaryCard<Content: View>(
        verticalPadding: CGFloat = 20,
        horizontalPadding: CGFloat = 16,
        fillsHeight: Bool = false,
        tint: LinearGradient? = nil,
        decoration: AnyView? = nil,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .leading)
            .background {
                decoration?.clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .background { SummaryCardSurface(tint: tint ?? summaryTint) }
    }

    private struct SummaryCardSurface: View {
        let tint: LinearGradient
        var radius: CGFloat = 20
        @Environment(\.appTheme) private var theme

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius)
            shape.fill(tint)
                .opacity(theme == .day ? 0.78 : 1)
                .shadow(color: theme == .day ? Color(red: 0.68, green: 0.33, blue: 0.49).opacity(0.10) : .clear,
                        radius: 10, x: 0, y: 4)
                .overlay {
                    if theme != .day {
                        shape.strokeBorder(theme.palette.accent.opacity(0.22), lineWidth: 1)
                    }
                }
        }
    }

    struct RepoCardSurface: View {
        var isReview = false
        @Environment(\.appTheme) private var theme

        var body: some View {
            SummaryCardSurface(
                tint: MonthlyListeningSummary.annualPurchaseTint(isReview ? .mistBlue : .rose, theme: theme, featured: isReview),
                radius: 10
            )
        }
    }

    private func recordBackdrop(exporting: Bool) -> some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, 540)
            let croppedHeight = diameter / 2 + 32
            // 壁纸只露出唱片上半部，圆心贴近导出画布底边。
            let centerInset: CGFloat = exporting ? 36 : croppedHeight / 2 - 8
            let centerY = geometry.size.height - centerInset
            liquidRecord(exporting: exporting, diameter: diameter)
                .position(x: geometry.size.width / 2, y: centerY)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func reportPage(_ item: Page, date: Date, exporting: Bool, height: CGFloat) -> some View {
        if isAnnual {
            if exporting {
                annualReportPage(item, date: date, exporting: true)
            } else {
                ScrollView {
                    annualReportPage(item, date: date, exporting: false)
                        .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
        } else {
            monthlyPage(item, date: date, exporting: exporting, height: height)
                .frame(height: height, alignment: .topLeading)
                .clipped()
        }
    }

    @ViewBuilder private func annualReportPage(_ item: Page, date: Date, exporting: Bool) -> some View {
        if kind == .purchase {
            if let purchase, let highlights = purchase.annualHighlights, item == .overview {
                annualPurchasePoster(purchase, highlights: highlights, exporting: exporting)
            } else if let purchase, let highlights = purchase.annualHighlights, item == .yearCalendar {
                annualCollectionCalendar(purchase, highlights: highlights, exporting: exporting)
            } else if let highlights = purchase?.annualHighlights, item == .purchaseVoiceSeasons {
                annualVoiceSeasons("岁时流向", entries: highlights.monthlyVoices, date: date, exporting: exporting)
            } else if let purchase, item == .budget || item == .premium {
                annualPurchasePriceGallery(purchase, isBudget: item == .budget, exporting: exporting)
            } else if let purchase, item == .purchaseListening {
                annualPurchaseListeningPoster(purchase, exporting: exporting)
            } else {
                monthlyPage(item, date: date, exporting: exporting, height: 0)
            }
        } else if item == .yearCalendar, let prepared {
            annualListeningCalendar(prepared, exporting: exporting)
        } else {
            annualPage(item, date: date, exporting: exporting)
        }
    }

    private func monthlyPage(_ item: Page, date: Date, exporting: Bool, height: CGFloat) -> some View {
        Group {
            switch item {
            case .overview:
                if let purchase, kind == .purchase {
                    purchasePoster(purchase, exporting: exporting, height: height)
                } else {
                    if exporting {
                        poster(date, exporting: true, minimumHeight: height)
                    } else {
                        ScrollView {
                            poster(date, exporting: false, minimumHeight: height)
                                .padding(.bottom, 12)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            case .works, .voices, .circles, .characters:
                rankingPoster(item, date: date, exporting: exporting, height: height)
            case .yearCalendar, .purchaseVoiceSeasons, .workSeasons, .voiceSeasons, .premium:
                EmptyView()
            case .deals, .purchaseListening:
                if let purchase { purchaseWorksPoster(item, report: purchase, exporting: exporting, height: height) }
            case .budget:
                if let purchase {
                    coverGalleryPoster("\(periodPrefix)鸡蛋", subtitle: "\(purchase.budgetCount) 部 · <500 \(purchase.unit.code)",
                                       entries: purchase.budgetPicks, total: purchase.budgetCount,
                                       emptyText: "\(periodPrefix)没有符合条件的作品", exporting: exporting)
                }
            case .unheard:
                if exporting {
                    listeningPicksPoster(date: date, exporting: true)
                } else {
                    ScrollView {
                        listeningPicksPoster(date: date, exporting: false)
                    }
                }
            }
        }
    }

    private func pageProgress(_ item: Page) -> some View {
        HStack(spacing: 5) {
            ForEach(pages, id: \.self) { marker in
                Capsule().fill(theme.palette.accent.opacity(marker == item ? 0.86 : 0.24)).frame(height: 2)
            }
        }
        .padding(.bottom, 12)
        .accessibilityLabel("第 \((pages.firstIndex(of: item) ?? 0) + 1) 页，共 \(pages.count) 页")
    }

    private func rankingPoster(_ item: Page, date: Date, exporting: Bool, height: CGFloat) -> some View {
        let entries: [RankedItem]
        let title: String
        let missing: String
        switch item {
        case .works:
            entries = prepared?.workRanking ?? []; title = isAnnual ? "走得最深的故事" : "陪伴你最久的作品"; missing = missingListening
        case .voices:
            entries = kind == .purchase ? (purchase?.ranking ?? []) : (prepared?.voiceRanking ?? [])
            title = kind == .purchase ? (isAnnual ? "倾心最多的声音" : "花在这些声音上") : (isAnnual ? "耳畔常驻的声音" : "最常听的声音")
            missing = kind == .purchase ? "\(periodPrefix)暂无可归属到 CV 的消费" : "\(periodPrefix)收听的作品还没有声优资料"
        case .circles:
            entries = kind == .purchase ? (purchase?.circleRanking ?? []) : (prepared?.circleRanking ?? [])
            title = kind == .purchase ? (isAnnual ? "最常驻足的社团" : "花得最多的社团") : (isAnnual ? "最合拍的社团" : "最常听的社团")
            missing = kind == .purchase ? "\(periodPrefix)暂无可归属到社团的消费" : "\(periodPrefix)收听的作品还没有社团资料"
        case .characters:
            entries = prepared?.characterRanking ?? []; title = isAnnual ? "心底留名的角色" : "最熟悉的角色"; missing = "\(periodPrefix)收听的作品还没有关联角色"
        case .overview, .yearCalendar, .purchaseVoiceSeasons, .workSeasons, .voiceSeasons, .unheard, .deals, .purchaseListening, .budget, .premium:
            entries = []; title = ""; missing = ""
        }
        let annualPurchaseVoices = isAnnual && kind == .purchase && item == .voices
        let annualListeningWorks = isAnnual && kind == .listening && item == .works
        let annualListeningVoices = isAnnual && kind == .listening && item == .voices
        let annualPurchaseCircles = isAnnual && kind == .purchase && item == .circles
        let annualListeningCircles = isAnnual && kind == .listening && item == .circles
        let annualListeningCharacters = isAnnual && kind == .listening && item == .characters
        let usesAnnualOverviewStyle = annualPurchaseVoices || annualListeningWorks || annualListeningVoices || annualPurchaseCircles
        let year = String(calendar.component(.year, from: date))
        let sectionSpacing: CGFloat = 16
        let rowSpacing: CGFloat = 22
        return VStack(alignment: .leading, spacing: sectionSpacing) {
            summaryExportMark(exporting: exporting)
            if annualPurchaseVoices, let highlights = purchase?.annualHighlights {
                VStack(alignment: .leading, spacing: 8) {
                    annualInlineHeading(title, date: date)
                    annualSummaryMetrics {
                        annualSummaryMetric("CV走进了你的\(year)", value: highlights.voiceCount.formatted(),
                                            unit: "位", icon: "mic.fill", color: .rose)
                        annualSummaryMetric("首个相遇的CV", value: highlights.firstVoice ?? "暂无记录",
                                            unit: "", icon: "sparkles", color: theme == .day ? .apricot : .champagne)
                    }
                }
            } else if annualListeningVoices, let prepared {
                VStack(alignment: .leading, spacing: 8) {
                    annualInlineHeading(title, date: date)
                    annualSummaryMetrics {
                        annualSummaryMetric("CV走进了你的\(year)", value: prepared.voiceCount.formatted(),
                                            unit: "位", icon: "mic.fill", color: .rose)
                        annualSummaryMetric("首个收听的 CV", value: prepared.firstVoice ?? "暂无记录",
                                            unit: "", icon: "sparkles", color: theme == .day ? .apricot : .champagne)
                    }
                }
            } else if annualPurchaseCircles, let highlights = purchase?.annualHighlights {
                VStack(alignment: .leading, spacing: 8) {
                    annualInlineHeading(title, date: date)
                    annualSummaryMetrics {
                        annualSummaryMetric("社团走进了你的\(year)", value: highlights.circleCount.formatted(),
                                            unit: "家", icon: "person.2.fill", color: .rose)
                        annualSummaryMetric("在同一家社团消费了", value: highlights.mostWorksForOneCircle.formatted(),
                                            unit: "部", icon: "bag.fill", color: theme == .day ? .leaf : .lilac)
                    }
                }
            } else if annualListeningCircles, let prepared {
                VStack(alignment: .leading, spacing: 8) {
                    annualInlineHeading(title, date: date)
                    annualSummaryMetrics {
                        annualSummaryMetric("社团与你相遇在\(year)", value: prepared.purchasedCircleCount.formatted(),
                                            unit: "个", icon: "person.2.fill", color: .rose)
                        annualSummaryMetric("首个收听的社团", value: prepared.firstCircle ?? "暂无记录",
                                            unit: "", icon: "headphones", color: theme == .day ? .leaf : .lilac)
                    }
                }
            } else if annualListeningCharacters {
                annualInlineHeading(title, date: date)
            } else if annualListeningWorks, let prepared {
                VStack(alignment: .leading, spacing: 8) {
                    annualInlineHeading(title, date: date)
                    annualSummaryMetrics {
                        annualSummaryMetric("作品陪你度过了\(year)", value: prepared.workCount.formatted(),
                                            unit: "部", icon: "book.closed.fill", color: .rose)
                        annualSummaryMetric("你都在收听同一部作品", value: prepared.mostDaysForOneWork.formatted(),
                                            unit: "天", icon: "headphones", color: theme == .day ? .mistBlue : .lilac)
                    }
                }
            } else {
                summaryRankingHeading(title, subtitle: rankingDateTitle(date, item: item))
            }

            rankingEntries(entries, item: item, missing: missing, rowSpacing: rowSpacing,
                           usesAnnualOverviewStyle: usesAnnualOverviewStyle)
            if annualPurchaseCircles || annualListeningCircles {
                let endpoints = annualPurchaseCircles ? purchase?.periodEndpoints : prepared?.periodEndpoints
                let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: 2)
                LazyVGrid(columns: columns, spacing: 16) {
                    annualPeriodWorkCard("迎接\(year)", entry: endpoints?.first, color: .rose)
                    annualPeriodWorkCard("告别\(year)", entry: endpoints?.last, color: .mistBlue)
                }
                .padding(.top, 16)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private func rankingDateTitle(_ date: Date, item: Page) -> String {
        let title = summaryDateTitle(date)
        guard !isAnnual else { return title }
        let count: String?
        switch item {
        case .works:
            count = prepared.map { "\($0.workCount) 部作品" }
        case .voices:
            count = kind == .purchase ? purchase.map { "\($0.rankedVoiceCount) 位 CV" }
                : prepared.map { "\($0.rankedVoiceCount) 位 CV" }
        case .circles:
            count = kind == .purchase ? purchase.map { "\($0.rankedCircleCount) 个社团" }
                : prepared.map { "\($0.rankedCircleCount) 个社团" }
        default:
            count = nil
        }
        return count.map { title + " · " + $0 } ?? title
    }

    private var summaryExportWordmark: some View {
        Text("CherryBox")
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(theme.palette.primaryText)
    }

    @ViewBuilder private func summaryExportMark(exporting: Bool) -> some View {
        if exporting {
            HStack(spacing: 8) {
                Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                    .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                summaryExportWordmark
            }
        } else {
            Color.clear.frame(height: 14).accessibilityHidden(true)
        }
    }

    private func summaryRankingHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(.largeTitle, design: .rounded).weight(.bold))
                .foregroundStyle(theme.palette.primaryText)
                .minimumScaleFactor(0.80)
            Text(subtitle).font(.subheadline.weight(.medium))
                .foregroundStyle(theme.palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private func annualInlineHeading(_ title: String, date: Date, subtitle: String? = nil) -> some View {
        annualInlineHeading(title, note: summaryDateTitle(date), subtitle: subtitle)
    }

    private func annualInlineHeading(_ title: String, note: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(1).minimumScaleFactor(0.70)
                    .accessibilityAddTraits(.isHeader)
                Text(note)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
                    .fixedSize()
            }
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(theme.palette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func rankingEntries(_ entries: [RankedItem], item: Page, missing: String, rowSpacing: CGFloat,
                                            usesAnnualOverviewStyle: Bool) -> some View {
        let sectionSpacing: CGFloat = 16
            if let first = entries.first {
                let showsCrown = !isAnnual || item == .voices || (kind == .listening && item == .characters)
                if item == .circles {
                    VStack(spacing: 14) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            circleRow(entry, position: index + 1)
                        }
                    }
                } else {
                    Group {
                        if item == .characters {
                            characterChampion(first)
                        } else {
                            rankingRow(first, position: 1, isWork: item == .works, featured: true,
                                       usesAnnualOverviewStyle: usesAnnualOverviewStyle, showsCrown: showsCrown)
                                .padding(16)
                        }
                    }
                    .background(usesAnnualOverviewStyle ? annualPurchaseTint(.rose, featured: true) : summaryTint,
                                in: RoundedRectangle(cornerRadius: 20))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(alignment: .topTrailing) {
                        if showsCrown { rankingCrown }
                    }
                    if entries.count > 1 {
                        if item == .characters {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 15) {
                                ForEach(Array(entries.dropFirst().enumerated()), id: \.element.id) { index, entry in
                                    characterTile(entry, position: index + 2)
                                }
                            }
                            .padding(.top, 4)
                        } else {
                            VStack(spacing: rowSpacing) {
                                ForEach(Array(entries.dropFirst().enumerated()), id: \.element.id) { index, entry in
                                    rankingRow(entry, position: index + 2, isWork: item == .works, featured: false,
                                               usesAnnualOverviewStyle: usesAnnualOverviewStyle)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, max(0, rowSpacing - sectionSpacing))
                            .padding(.bottom, 14)
                        }
                    }
                }
            } else {
                Text(kind == .listening && prepared?.month.daily.isEmpty != false ? missingListening : missing)
                    .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(panelTint, in: RoundedRectangle(cornerRadius: 18))
            }
    }

    private var rankingCrownTint: Color {
        theme == .day ? Color(red: 0.66, green: 0.37, blue: 0.12)
            : Color(red: 1, green: 0.86, blue: 0.55)
    }

    private var rankingCrown: some View {
        Image(systemName: "crown.fill")
            .font(.system(size: 23, weight: .medium))
            .foregroundStyle(rankingCrownTint)
            .padding(7)
            .background(theme.palette.surface.opacity(0.56), in: Circle())
            .padding(10)
            .accessibilityLabel("第 1 名")
    }

    private func circleRow(_ entry: RankedItem, position: Int) -> some View {
        let featured = position == 1
        let height: CGFloat = featured ? 67 : 58
        return HStack(spacing: 7) {
            Text(String(position))
                .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.palette.secondaryText)
                .frame(width: 18, alignment: .leading)
                .accessibilityLabel("第 \(position) 名")
            GeometryReader { geometry in
                let width = geometry.size.width
                // 低排名保留可读的文字空间，剩余长度体现时长比例。
                let barWidth = width * (0.60 + 0.40 * entry.barFraction)
                RoundedRectangle(cornerRadius: 12)
                    .fill(featured ? summaryTint : circleBarTint(position))
                    .frame(width: barWidth, height: height)
                    .overlay {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: featured ? 18 : 15, weight: .semibold))
                                    .lineLimit(2)
                                Text(entry.minutes)
                                    .font(.system(size: featured ? 22 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(featured ? theme.palette.accent : theme.palette.secondaryText)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 12)
                            rankingArtwork(entry, icon: "building.2", width: height, height: height)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }

    private func circleBarTint(_ position: Int) -> LinearGradient {
        let tint: Color
        switch position {
        case 2: tint = Color(red: 0.97, green: 0.76, blue: 0.77)
        case 3: tint = Color(red: 0.76, green: 0.71, blue: 0.92)
        case 4: tint = Color(red: 0.67, green: 0.81, blue: 0.94)
        default: tint = Color(red: 0.68, green: 0.85, blue: 0.78)
        }
        let opacity = theme == .day ? 0.59 : 0.29
        return LinearGradient(colors: [tint.opacity(opacity), tint.opacity(opacity * 0.75)],
                              startPoint: .leading, endPoint: .trailing)
    }

    private func characterChampion(_ entry: RankedItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.name).font(.system(.headline, design: .serif).weight(.semibold)).lineLimit(2)
            if let actor = entry.actor, !actor.isEmpty {
                Text(actor).font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
            }
            Text(entry.minutes).font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.palette.accent)
            if let detail = entry.listeningDetail {
                Text(detail).font(.caption.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .padding(.leading, 158)
        .padding(.trailing, 52)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .leading)
        .background(alignment: .leading) {
            GeometryReader { geometry in
                rankingArtwork(entry, icon: "person.fill", width: 171, height: geometry.size.height)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                  .init(color: .black, location: 0.64),
                                                  .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func characterTile(_ entry: RankedItem, position: Int) -> some View {
        VStack(alignment: .center, spacing: 4) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geometry in
                        rankingArtwork(entry, icon: "person.fill", width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    }
                }
                .background(theme.palette.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(alignment: .topLeading) {
                    Text(String(position))
                        .font(.system(.caption, design: .rounded).bold().monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(theme.palette.surface.opacity(0.76), in: Capsule()).padding(5)
                        .accessibilityLabel("第 \(position) 名")
                }
            Text(entry.name).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1)
            Text(entry.minutes)
                .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.palette.accent).lineLimit(1)
            if let detail = entry.listeningDetail {
                Text(detail).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    .lineLimit(isAnnual ? 2 : 1).minimumScaleFactor(isAnnual ? 0.82 : 1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func rankingArtwork(
        _ entry: RankedItem, icon: String, width: CGFloat, height: CGFloat, contentMode: ContentMode = .fill
    ) -> some View {
        Group {
            if let cover = entry.cover {
                Image(decorative: cover, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: contentMode)
            } else if let silhouette = entry.silhouette {
                Image(silhouette).resizable().interpolation(.high).aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: icon).foregroundStyle(theme.palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width, height: height)
        .modifier(MonthlyCoverPrivacy(id: entry.cover == nil ? nil : entry.id))
    }

    private func rankingRow(_ entry: RankedItem, position: Int, isWork: Bool, featured: Bool,
                            usesAnnualOverviewStyle: Bool, showsCrown: Bool = false) -> some View {
        let size: CGFloat = featured ? 98 : (isWork ? 64 : 66)
        let nameFont: Font = usesAnnualOverviewStyle ? annualNameFont
            : .system(size: isWork ? (featured ? 15 : 13) : (featured ? 18 : 15),
                      weight: isWork ? .regular : .semibold)
        let numberColor = featured ? purchaseNumberInk(.rose) : purchaseSecondaryText
        let artworkWidth: CGFloat = isWork ? (featured ? 116 : 80) : size
        return HStack(spacing: 6) {
            if !featured {
                Text(String(position))
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.palette.secondaryText)
                    .frame(width: 17, alignment: .leading)
                    .accessibilityLabel("第 \(position) 名")
            }
            rankingArtwork(entry, icon: isWork ? "waveform" : "person.fill", width: artworkWidth, height: size)
            .background(theme.palette.accent.opacity(0.11))
            .clipShape(RoundedRectangle(cornerRadius: isWork ? 10 : size / 2))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if isWork { workLabel(entry) }
                    else { Text(entry.name) }
                }
                    .font(nameFont)
                    .foregroundStyle(usesAnnualOverviewStyle ? annualNameInk : theme.palette.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.minutes).font(.system(size: featured ? 22 : 19, weight: .semibold, design: .rounded).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(usesAnnualOverviewStyle ? numberColor : (featured ? theme.palette.accent : theme.palette.secondaryText))
                if let detail = entry.listeningDetail {
                    Text(detail)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, featured && (!usesAnnualOverviewStyle || showsCrown) ? (isWork ? 59 : 44) : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var rankingListTint: LinearGradient {
        guard theme == .day else { return panelTint }
        return LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.98).opacity(0.74),
                                       Color(red: 0.99, green: 0.94, blue: 0.96).opacity(0.74)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static var monthlyNightPurple: [Color] {
        [Color(red: 0.42, green: 0.39, blue: 0.65), Color(red: 0.31, green: 0.29, blue: 0.54)]
    }

    private var summaryTint: LinearGradient {
        let colors = theme == .day
            ? [.white, Color(red: 1, green: 0.975, blue: 0.987), Color(red: 0.99, green: 0.925, blue: 0.955)]
            : Self.monthlyNightPurple
        return LinearGradient(colors: colors.map { $0.opacity(theme == .day ? 1 : 0.91) },
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var panelTint: LinearGradient {
        let colors = theme == .day
            ? [Color(red: 1, green: 0.97, blue: 0.98), Color(red: 0.99, green: 0.94, blue: 0.96)]
            : [Color(red: 0.25, green: 0.24, blue: 0.41), Color(red: 0.22, green: 0.21, blue: 0.38)]
        return LinearGradient(colors: colors.map { $0.opacity(0.86) },
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var markerColor: Color {
        theme == .day ? Color(red: 1, green: 0.68, blue: 0.80).opacity(0.48)
            : Color(red: 0.73, green: 0.59, blue: 0.92).opacity(0.25)
    }

    private func highlightedMonth(_ title: String, size: CGFloat) -> Text {
        if #available(iOS 18, *) {
            return Text(title).bold().foregroundColor(theme.palette.primaryText).customAttribute(MonthlyMarker())
        }
        var titleText = AttributedString(title)
        titleText.font = .system(size: size, weight: .semibold)
        titleText.backgroundColor = markerColor
        return Text(titleText)
    }

    private func liquidRecord(exporting: Bool, diameter: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: exporting || reduceMotion)) { timeline in
            let t = exporting || reduceMotion ? 4 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120)
            let turn = t / 120
            let clockwiseAngle = Angle.degrees(turn * 1440)
            let pink = theme == .day ? Color(red: 0.96, green: 0.56, blue: 0.66) : Color(red: 0.69, green: 0.55, blue: 0.84)
            let violet = theme == .day ? Color(red: 0.91, green: 0.63, blue: 0.74) : Color(red: 0.40, green: 0.43, blue: 0.72)
            ZStack {
                Circle().fill(.white.opacity(theme == .day ? 0.30 : 0.07))
                Canvas(rendersAsynchronously: !exporting) { context, size in
                    for band in 0..<3 {
                        let phase = turn * 2 * .pi * Double(9 + band) + Double(band) * 1.7
                        let level = size.height * (0.29 + Double(band) * 0.09)
                        var wave = Path()
                        wave.move(to: CGPoint(x: 0, y: level + 21 * sin(phase) + 8 * sin(-phase)))
                        for sample in 1...32 {
                            let x = Double(sample) / 32
                            let y = level + 21 * sin(x * 7 + phase) + 8 * sin(x * 13 - phase)
                            wave.addLine(to: CGPoint(x: size.width * x, y: y))
                        }
                        wave.addLine(to: CGPoint(x: size.width, y: size.height))
                        wave.addLine(to: CGPoint(x: 0, y: size.height))
                        wave.closeSubpath()
                        context.fill(wave, with: .linearGradient(
                            Gradient(colors: [pink.opacity(0.30), violet.opacity(0.22), violet.opacity(0.035)]),
                            startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                    }
                }.mask {
                    Canvas { context, size in
                        let outer = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
                        let inset = size.width * 0.30
                        var ring = Path(ellipseIn: outer)
                        ring.addEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
                        context.fill(ring, with: .color(.white), style: FillStyle(eoFill: true))
                    }
                }
                Circle().strokeBorder(.white.opacity(0.40), lineWidth: 1)
                Circle().fill((theme == .day ? theme.palette.surface.opacity(0.67) : violet.opacity(0.21))).frame(width: diameter * 0.40, height: diameter * 0.40)
                Circle().strokeBorder(pink.opacity(0.38), lineWidth: 1).frame(width: diameter * 0.40, height: diameter * 0.40)

                ForEach(1...5, id: \.self) { ring in
                    Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6).padding(CGFloat(ring * 13))
                }
            }
            .frame(width: diameter, height: diameter)
            .overlay {
                Circle().strokeBorder(.white.opacity(0.48), lineWidth: 1.5)
                    .frame(width: diameter * 0.055, height: diameter * 0.055)
            }
            .overlay {
                Circle().fill(.black)
                    .frame(width: diameter * 0.043, height: diameter * 0.043)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .rotationEffect(clockwiseAngle)
            .offset(y: exporting ? 0 : diameter / 4 - 14)
            .frame(width: diameter, height: exporting ? diameter : diameter / 2 + 32).clipped()
            .opacity(theme == .day ? 0.68 : 0.79)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func dailyBars(_ heights: [Double], label: String = "本月每日收听时长") -> some View {
        SummaryDailyBars(heights: heights, label: label)
    }

    private func metric(
        _ title: String, value: String, detail: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.palette.primaryText)
                    .lineLimit(detail == nil ? nil : 1)
                    .minimumScaleFactor(detail == nil ? 1 : 0.72)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if let detail {
                    Spacer(minLength: 0)
                    Text(detail).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.72)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func calendarGrid(for date: Date) -> (days: [Date?], weekdays: [String]) {
        let monday = ListeningHistory.calendarDays(in: date)
        var sundayCalendar = calendar
        sundayCalendar.firstWeekday = 1
        let sunday = ListeningHistory.calendarDays(in: date, calendar: sundayCalendar)
        let loneEdge = monday.prefix(7).compactMap { $0 }.count == 1 || monday.suffix(7).compactMap { $0 }.count == 1
        let startsSunday = sunday.count < monday.count || (loneEdge && sunday.count == monday.count
            && sunday.prefix(7).compactMap { $0 }.count > 1 && sunday.suffix(7).compactMap { $0 }.count > 1)
        let activeDays = startsSunday ? sunday : monday
        let weekdays = startsSunday ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            : ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return (activeDays, weekdays)
    }

    private func calendarCard(_ grid: (days: [Date?], weekdays: [String]), daily: [String: Double],
                              covers: [String: CGImage]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 7) {
            ForEach(grid.weekdays, id: \.self) { day in
                Text(day).font(.caption2.bold()).foregroundStyle(theme.palette.secondaryText)
                    .offset(y: -6)
            }
            ForEach(grid.days.indices, id: \.self) { index in
                if let day = grid.days[index] {
                let key = ListeningHistory.key(day)
                let cover = covers[key]
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .background {
                        if let cover {
                            GeometryReader { geometry in
                                Image(decorative: cover, scale: 1).resizable().scaledToFill()
                                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                                    .modifier(MonthlyCoverPrivacy(id: key))
                            }
                        } else {
                            theme.palette.accent.opacity(daily[key] == nil ? 0.065 : 0.21)
                        }
                    }
                    .overlay {
                        if cover == nil {
                            Text(String(calendar.component(.day, from: day)))
                                .font(.caption2.monospacedDigit()).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("\(calendar.component(.day, from: day)) 日，\(daily[key] == nil ? "无收听" : "有收听")")
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
                }
            }
        }
    }

    private nonisolated static func purchaseColor(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    private enum PurchaseCardColor {
        case lilac, rose, champagne, apricot, leaf, mistBlue

        var day: Color {
            switch self {
            case .lilac: MonthlyListeningSummary.purchaseColor(0xEDE4FA)
            case .rose: MonthlyListeningSummary.purchaseColor(0xF9E0E4)
            case .champagne: MonthlyListeningSummary.purchaseColor(0xFDFFDE)
            case .mistBlue: MonthlyListeningSummary.purchaseColor(0xE9F7FF)
            case .apricot: MonthlyListeningSummary.purchaseColor(0xFFD5BE)
            case .leaf: MonthlyListeningSummary.purchaseColor(0xEFF5E6)
            }
        }

        var dayInk: Color {
            switch self {
            case .lilac: MonthlyListeningSummary.purchaseColor(0x655777)
            case .rose: MonthlyListeningSummary.purchaseColor(0xCA719B)
            case .champagne: MonthlyListeningSummary.purchaseColor(0x806643)
            case .mistBlue: MonthlyListeningSummary.purchaseColor(0x518CAA)
            case .apricot: MonthlyListeningSummary.purchaseColor(0x924F32)
            case .leaf: MonthlyListeningSummary.purchaseColor(0x92AB76)
            }
        }

        var night: Color {
            switch self {
            case .lilac: MonthlyListeningSummary.purchaseColor(0xCBB6F4)
            case .rose: MonthlyListeningSummary.purchaseColor(0xC09CF3)
            case .champagne: MonthlyListeningSummary.purchaseColor(0xE2C5B7)
            case .mistBlue: MonthlyListeningSummary.purchaseColor(0xB9D2EF)
            case .apricot: MonthlyListeningSummary.purchaseColor(0xE6B7D7)
            case .leaf: MonthlyListeningSummary.purchaseColor(0xC5CEED)
            }
        }
        var nightGlass: (start: UInt32, end: UInt32) {
            switch self {
            case .lilac: (0x635AA1, 0x483F83)
            case .rose: (0x6B63A6, 0x4F4A8A)
            case .champagne: (0x9086C7, 0x6E65AC)
            case .mistBlue: (0x7971B3, 0x5D5599)
            case .apricot: (0x8379BE, 0x6459A3)
            case .leaf: (0x5B5296, 0x423976)
            }
        }
    }

    private func annualPurchasePoster(
        _ report: PurchaseReport, highlights: AnnualPurchaseHighlights, exporting: Bool
    ) -> some View {
        let year = calendar.component(.year, from: report.date)
        let palette = theme.palette
        let heartColor: PurchaseCardColor = theme == .day ? .apricot : .champagne
        let spendingColor: PurchaseCardColor = theme == .day ? .leaf : .lilac
        let savingsColor: PurchaseCardColor = theme == .day ? .mistBlue : .champagne
        let metrics = VStack(spacing: 12) {
            listeningSummaryCard(verticalPadding: 6, fillsHeight: true, tint: annualPurchaseTint(heartColor),
                                 decoration: AnyView(annualPurchaseWatermark("camera.macro", color: heartColor))) {
                annualPurchaseMetric("今年购买天数", value: highlights.dayCount.formatted(),
                                     unit: "天", color: heartColor)
            }
            listeningSummaryCard(verticalPadding: 6, fillsHeight: true, tint: annualPurchaseTint(spendingColor),
                                 decoration: AnyView(annualPurchaseWatermark("music.note", color: spendingColor))) {
                annualPurchaseMetric("托付给热爱", value: report.summary.amount.map(purchaseNumber),
                                     unit: report.unit.code, color: spendingColor)
            }
        }
        return VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    annualStoryCard(year: year, label: "你一共收藏", count: report.summary.count)
                    annualPurchaseSquare { metrics }
                }
                .frame(minWidth: 350)
                AnnualPurchaseCoverLayout {
                    annualStoryCard(year: year, label: "你一共收藏", count: report.summary.count, square: false)
                    metrics
                }
            }
            if report.summary.missingPrices > 0 {
                Text("\(report.summary.missingPrices) 部未填购入价")
                    .font(.footnote).foregroundStyle(purchaseSecondaryText)
            }
            VStack(alignment: .leading, spacing: 12) {
                annualPurchaseSectionHeading("你的消费关键词")
                listeningSummaryCard(verticalPadding: 15, tint: annualPurchaseTint(.rose, featured: true)) {
                    let details = VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles").accessibilityHidden(true)
                            Text("年度最佳")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(purchaseNumberInk(.rose))
                        if let voice = highlights.topVoice {
                            Text(voice.name).font(.system(size: 22, weight: .bold))
                                .lineLimit(1).minimumScaleFactor(0.63)
                                .truncationMode(.tail)
                            annualPurchaseValue(purchaseNumber(voice.amount),
                                                unit: report.unit.code, size: 25, color: .rose)
                            annualUnitLabel(Text("\(voice.count.formatted()) 部作品"))
                        } else {
                            Text("暂无 CV 消费记录").font(.system(size: 16))
                                .foregroundStyle(purchaseSecondaryText)
                        }
                    }
                    if highlights.voiceCovers.isEmpty {
                        // 没有专辑时，装饰仍在右侧，但不占用文字的排版宽度。
                        details.frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
                            .background(alignment: .trailing) {
                                annualPurchaseAlbums([]).allowsHitTesting(false).accessibilityHidden(true)
                            }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                details.frame(minWidth: 84, maxWidth: .infinity, alignment: .leading)
                                annualPurchaseAlbums(highlights.voiceCovers)
                            }
                            HStack(spacing: 8) {
                                details.frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
                                annualPurchaseAlbums(highlights.voiceCovers, scale: 0.8)
                            }
                            HStack(spacing: 8) {
                                details.frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
                                annualPurchaseAlbums(highlights.voiceCovers, scale: 0.6)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                details.frame(maxWidth: .infinity, alignment: .leading)
                                annualPurchaseAlbums(highlights.voiceCovers, scale: 0.6)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }
                }
                HStack(spacing: 12) {
                    annualPurchaseSquare {
                        purchaseKeywordCard("满载而归", pairedFlowers: false, color: .apricot) {
                            if let peak = highlights.peakMonth {
                                annualPurchaseRow("\(peak.month)月消费了", value: purchaseNumber(peak.amount),
                                                  unit: report.unit.code, badge: "最高", color: .apricot)
                            } else {
                                annualPurchaseRow("月度消费峰值", value: nil, unit: report.unit.code, color: .apricot)
                            }
                        } second: {
                            if let peak = highlights.peakDay {
                                let month = ListeningHistory.calendar.component(.month, from: peak.date)
                                let day = ListeningHistory.calendar.component(.day, from: peak.date)
                                annualPurchaseRow("\(month)月\(day)日购入", value: String(peak.count),
                                                  unit: "部", badge: "最多", color: .apricot)
                            } else {
                                annualPurchaseRow("单日购入峰值", value: nil, unit: "部", color: .apricot)
                            }
                        }
                    }
                    annualPurchaseSquare {
                        purchaseKeywordCard("双向奔赴", pairedFlowers: true, color: .leaf) {
                            annualPurchaseRow("最低价", value: highlights.lowestPrice.map { purchaseNumber($0.price) },
                                              unit: report.unit.code, count: highlights.lowestPrice?.count, color: .leaf)
                        } second: {
                            annualPurchaseRow("最高价", value: highlights.highestPrice.map { purchaseNumber($0.price) },
                                              unit: report.unit.code, count: highlights.highestPrice?.count, color: .leaf)
                        }
                    }
                }
                listeningSummaryCard(verticalPadding: 10, tint: annualPurchaseTint(theme == .day ? savingsColor : .leaf, strongerNightGlass: true)) {
                    HStack(spacing: 9) {
                        annualPurchaseSavingsArtwork(savingsColor)
                        purchaseKeywordTitle("精打细算")
                        Spacer(minLength: 0)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            annualUnitLabel(Text("共节省"))
                                .fixedSize()
                            annualPurchaseValue(highlights.savings.map(purchaseNumber) ?? "—",
                                                unit: highlights.savings == nil ? "" : report.unit.code,
                                                size: 26, color: savingsColor)
                        }
                    }
                }
            }
            .padding(.top, 8)
        }
        .foregroundStyle(theme == .day ? palette.primaryText : purchaseSecondaryText)
        .padding(.horizontal, exporting ? 20 : adaptive.pageInset).padding(.top, exporting ? 24 : adaptive.visual(24))
    }

    private func annualPurchaseSectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 25, weight: .bold))
            .foregroundStyle(theme.palette.primaryText.opacity(0.72))
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 2)
    }

    private func annualCollectionCalendar(
        _ report: PurchaseReport, highlights: AnnualPurchaseHighlights, exporting: Bool
    ) -> some View {
        let override = ListeningHistory.date(firstPurchaseDate)
        let date = override ?? highlights.firstPurchase
        let elapsed = override.map { max(0, calendar.dateComponents([.day], from: $0, to: calendar.startOfDay(for: Date())).day ?? 0) }
            ?? highlights.daysSinceFirstPurchase
        let firstDate = date.map {
            let parts = calendar.dateComponents([.year, .month, .day], from: $0)
            return "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
        }
        return annualActivityCalendar(report.date, activeDays: Set(highlights.daily.keys),
                                      activity: "收藏", title: "消费日历", exporting: exporting) {
            annualSummaryMetric(firstDate.map { "\($0)入坑" } ?? "暂无购买日期",
                                 value: elapsed?.formatted(),
                                 unit: "天", icon: "camera.macro", color: .rose, labelScale: 0.62)
            annualSummaryMetric("累计购买天数", value: highlights.lifetimePurchaseDays.formatted(),
                                 unit: "天", icon: "music.note", color: theme == .day ? .leaf : .lilac)
        }
    }

    private func annualListeningCalendar(_ report: PreparedSummary, exporting: Bool) -> some View {
        let daily = report.month.daily.filter { $0.value.isFinite && $0.value > 0 }
        let peak = daily.min {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }
        let peakDate = peak.flatMap { ListeningHistory.date($0.key) }
        let label = peakDate.map {
            "\(calendar.component(.month, from: $0))月\(calendar.component(.day, from: $0))日最为沉浸"
        } ?? "暂无收听记录"
        let minutes = peak.map { day in
            day.value < 60 ? "<1" : Int(min(day.value / 60, Double(Int32.max))).formatted()
        } ?? "0"

        return annualActivityCalendar(report.date, activeDays: Set(daily.keys),
                                      activity: "收听", title: "收听日历", exporting: exporting) {
            annualSummaryMetric("今年你收听了", value: daily.count.formatted(),
                                 unit: "天", icon: "camera.macro", color: .rose)
            annualSummaryMetric(label, value: minutes, unit: "分钟",
                                 icon: "music.note", color: theme == .day ? .leaf : .lilac, labelScale: 0.62)
        }
    }

    private func annualSummaryMetrics<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12, content: content)
            .frame(height: 84)
    }

    private func annualSummaryMetric(
        _ label: String, value: String?, unit: String, icon: String,
        color: PurchaseCardColor, labelScale: CGFloat = 0.76
    ) -> some View {
        listeningSummaryCard(verticalPadding: 12, fillsHeight: true,
                             tint: annualPurchaseTint(color),
                             decoration: AnyView(annualPurchaseWatermark(icon, color: color))) {
            annualPurchaseMetric(label, value: value, unit: unit, color: color, labelScale: labelScale)
        }
    }

    private func annualActivityCalendar<Metrics: View>(
        _ date: Date, activeDays: Set<String>, activity: String, title: String, exporting: Bool,
        @ViewBuilder metrics: () -> Metrics
    ) -> some View {
        let yearStart = calendar.dateInterval(of: .year, for: date)?.start ?? date
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 9, alignment: .top), count: 3)

        return VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            VStack(alignment: .leading, spacing: 8) {
                annualInlineHeading(title, date: date)
                annualSummaryMetrics(content: metrics)
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(0..<12) { offset in
                    if let month = calendar.date(byAdding: .month, value: offset, to: yearStart) {
                        activityCalendarMonth(month, activeDays: activeDays, activity: activity)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func activityCalendarMonth(_ month: Date, activeDays: Set<String>, activity: String) -> some View {
        let number = calendar.component(.month, from: month)
        let days = ListeningHistory.calendarDays(in: month).map { day in
            day.map { activeDays.contains(ListeningHistory.key($0)) }
        }
        let isDay = theme == .day
        let mark = Self.purchaseColor(isDay ? 0xD84D87 : 0xFFF0BD)

        return Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(number)月")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(isDay ? purchaseSecondaryText : theme.palette.primaryText)
                        .fixedSize()

                    Canvas { context, size in
                        guard let symbol = context.resolveSymbol(id: 0) else { return }
                        let columnWidth = size.width / 7
                        let rowHeight = size.height / 6
                        for (index, day) in days.enumerated() {
                            guard let collected = day else { continue }
                            let center = CGPoint(x: (CGFloat(index % 7) + 0.5) * columnWidth,
                                                 y: (CGFloat(index / 7) + 0.5) * rowHeight)
                            if collected {
                                var light = context
                                light.addFilter(.shadow(color: mark.opacity(isDay ? 0.65 : 0.82), radius: 3.2))
                                light.draw(symbol, at: center)
                            } else {
                                let dot = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
                                context.fill(Path(ellipseIn: dot), with: .color(mark.opacity(isDay ? 0.22 : 0.25)))
                            }
                        }
                    } symbols: {
                        Group {
                            if isDay {
                                annualPurchaseBlossomPath(sharpNotch: true)
                                    .fill(Self.purchaseColor(0xE392B2))
                                    .frame(width: 26, height: 26)
                                    .scaleEffect(0.5)
                                    .frame(width: 13, height: 13)
                            } else {
                                collectionCalendarStar(mark)
                            }
                        }
                        .tag(0)
                    }
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 5)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(activity) \(days.compactMap { $0 }.filter { $0 }.count) 天")
    }

    private var purchaseSecondaryText: Color {
        theme == .day ? theme.palette.secondaryText : Self.purchaseColor(0xDDD3EE)
    }

    private func purchaseInk(_ color: PurchaseCardColor) -> Color {
        theme == .day ? color.dayInk : color.night
    }

    private func purchaseNumberInk(_ color: PurchaseCardColor) -> Color {
        if theme != .day, color == .rose { return theme.palette.accent }
        return purchaseInk(color)
    }

    private func annualPurchaseTint(
        _ color: PurchaseCardColor, featured: Bool = false, strongerNightGlass: Bool = false
    ) -> LinearGradient {
        Self.annualPurchaseTint(color, theme: theme, featured: featured, strongerNightGlass: strongerNightGlass)
    }

    private static func annualPurchaseTint(
        _ color: PurchaseCardColor, theme: AppTheme, featured: Bool, strongerNightGlass: Bool = false
    ) -> LinearGradient {
        let colors: [Color]
        if theme == .day {
            colors = [color.day.opacity(featured ? 0.86 : 0.68), .white.opacity(0.92), color.day.opacity(0.45)]
        } else {
            let glass = color.nightGlass
            let opacity = strongerNightGlass ? 0.73 : (featured ? 0.73 : 0.63)
            let purple = color == .rose ? monthlyNightPurple
                : [Self.purchaseColor(glass.start), Self.purchaseColor(glass.end)]
            colors = purple.map { $0.opacity(opacity) }
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func purchaseMotif(_ icon: String, color: PurchaseCardColor, size: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(
                LinearGradient(colors: [theme == .day ? color.dayInk : color.night, color.day],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private var annualPurchaseHeroArtwork: some View {
        ZStack {
            if theme == .day {
                annualPurchaseBlossom.scaleEffect(2.35).rotationEffect(.degrees(9))
                    .offset(x: 21, y: -8)
                annualPurchaseBlossom.scaleEffect(x: 0.92, y: 0.80).rotationEffect(.degrees(-26))
                    .opacity(0.52).offset(x: -20, y: 15)
                Ellipse().fill(Self.purchaseColor(0xE392B2))
                    .frame(width: 7, height: 13).rotationEffect(.degrees(-34))
                    .opacity(0.65).offset(x: 42, y: 17)
            } else {
                Circle().fill(PurchaseCardColor.rose.night.opacity(0.30))
                    .frame(width: 56, height: 56).blur(radius: 13).offset(x: 17, y: -12)
                purchaseMotif("sparkle", color: .rose, size: 44).offset(x: 22, y: -13)
                purchaseMotif("sparkle", color: .champagne, size: 18).offset(x: -10, y: -23)
                purchaseMotif("sparkle", color: .lilac, size: 16).offset(x: 38, y: 13)
                Circle().fill(PurchaseCardColor.lilac.night.opacity(0.75))
                    .frame(width: 4, height: 4).offset(x: 11, y: 18)
            }
        }
        .frame(width: 114, height: 90)
        .compositingGroup()
        .blendMode(theme == .day ? .multiply : .normal)
        .opacity(theme == .day ? 0.29 : 0.76)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(4)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var annualPurchaseBlossom: some View {
        annualPurchaseBlossomPath(sharpNotch: false)
            .fill(Self.purchaseColor(0xE392B2))
            .frame(width: 26, height: 26)
    }

    private func annualPurchaseBlossomPath(sharpNotch: Bool) -> Path {
        Path { path in
            for petal in 0..<5 {
                let angle = Double(petal) * 2 * .pi / 5
                func point(_ x: Double, _ y: Double) -> CGPoint {
                    CGPoint(x: 13 + x * cos(angle) - y * sin(angle),
                            y: 13 + x * sin(angle) + y * cos(angle))
                }
                // The next petal starts at the same valley, between two rounded petals.
                if petal == 0 { path.move(to: point(-2.94, -4.05)) }
                let tip = sharpNotch ? -13.0 : -12.0
                let petalCurve = sharpNotch ? -10.4 : -12.8
                path.addCurve(to: point(-2.25, tip), control1: point(-6.4, -7.2), control2: point(-5.75, petalCurve))
                if sharpNotch {
                    path.addLine(to: point(0, -10.3))
                    path.addLine(to: point(2.25, tip))
                } else {
                    path.addQuadCurve(to: point(0, -10.1), control: point(-0.7, -11.8))
                    path.addQuadCurve(to: point(2.25, tip), control: point(0.7, -11.8))
                }
                path.addCurve(to: point(2.94, -4.05), control1: point(5.75, petalCurve), control2: point(6.4, -7.2))
            }
            path.closeSubpath()
        }
    }

    private func collectionCalendarStar(_ color: Color) -> some View {
        let star = Path { path in
            for corner in 0..<10 {
                let angle = Double(corner) * .pi / 5
                let radius = corner.isMultiple(of: 2) ? 5.3 : 2.8
                let point = CGPoint(x: 6.5 + sin(angle) * radius, y: 6.5 - cos(angle) * radius)
                if corner == 0 { path.move(to: point) }
                else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        return star.fill(color)
            .overlay { star.stroke(color, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)) }
            .frame(width: 13, height: 13)
    }

    private static var purchaseBlossom: some View {
        let pink = purchaseColor(0xE9A6BE)
        return ZStack {
            ForEach(0..<5) { index in
                Ellipse()
                    .fill(pink)
                    .frame(width: 9, height: 13)
                    .offset(y: -6)
                    .rotationEffect(.degrees(Double(index) * 72))
            }
            Circle().fill(pink).frame(width: 5, height: 5)
        }
        .frame(width: 26, height: 26)
    }

    private func annualPurchaseSavingsArtwork(_ color: PurchaseCardColor) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(annualPurchaseTint(color, featured: true))
                .frame(width: 29, height: 31)
                .overlay {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(purchaseInk(color).opacity(0.4))
                }
                .offset(y: 3)
            Capsule().fill(purchaseInk(color).opacity(0.7))
                .frame(width: 23, height: 5).offset(y: -15)
            purchaseMotif("sparkles", color: color, size: 17).offset(y: 4)
        }
        .rotationEffect(.degrees(-9))
        .frame(width: 36, height: 40)
        .accessibilityHidden(true)
    }

    private func annualPurchaseWatermark(_ icon: String, color: PurchaseCardColor) -> some View {
        purchaseMotif(icon, color: color, size: 51)
            .rotationEffect(.degrees(icon == "music.note" ? 13 : -14))
            .opacity(theme == .day ? 0.23 : 0.30)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .padding(.trailing, 10)
    }

    private func annualPurchaseMetric(
        _ label: String, value: String?, unit: String, color: PurchaseCardColor, labelScale: CGFloat = 0.76
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if let value {
                    if unit.isEmpty {
                        Text(value)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(purchaseNumberInk(color))
                            .lineLimit(1).minimumScaleFactor(0.62)
                    } else {
                        annualPurchaseValue(value, unit: unit, size: 29, color: color)
                    }
                } else {
                    Text("未填写").font(.system(size: 20, weight: .semibold))
                }
            }
            .frame(minHeight: 35, alignment: .bottomLeading)
            Text(label).font(.system(size: 15))
                .foregroundStyle(purchaseSecondaryText)
                .lineLimit(1).minimumScaleFactor(labelScale)
        }
        .accessibilityElement(children: .combine)
    }

    private var annualNameFont: Font { .system(size: 15, weight: .semibold) }

    private var annualNameInk: Color {
        theme == .day ? theme.palette.primaryText : purchaseSecondaryText
    }

    private func annualUnitLabel(_ text: Text) -> Text {
        text.font(.system(size: 14)).foregroundColor(purchaseSecondaryText)
    }

    private func annualPurchaseValue(_ value: String, unit: String, size: CGFloat, color: PurchaseCardColor) -> some View {
        (
            Text(value).font(.system(size: size, weight: .heavy, design: .rounded))
                .foregroundColor(purchaseNumberInk(color))
            + annualUnitLabel(Text(" " + unit))
        )
        .lineLimit(1).minimumScaleFactor(0.62)
    }

    private func purchaseKeywordCard<First: View, Second: View>(
        _ title: String, pairedFlowers: Bool, color: PurchaseCardColor,
        @ViewBuilder first: () -> First, @ViewBuilder second: () -> Second
    ) -> some View {
        let backgroundColor = theme == .day ? color : PurchaseCardColor.leaf
        return listeningSummaryCard(verticalPadding: 10, fillsHeight: true,
                                    tint: annualPurchaseTint(backgroundColor, strongerNightGlass: true)) {
            VStack(alignment: .leading, spacing: 5) {
                purchaseKeywordHeading(title) {
                    ZStack {
                        if theme == .night {
                            purchaseMotif(pairedFlowers ? "sparkles" : "sparkle", color: color, size: 17)
                        } else {
                            Self.purchaseBlossom
                                .scaleEffect(pairedFlowers ? 0.55 : 0.81)
                                .offset(x: pairedFlowers ? -4 : 0, y: pairedFlowers ? 2 : 0)
                            if pairedFlowers {
                                Self.purchaseBlossom.scaleEffect(0.38).offset(x: 5, y: -4)
                            }
                        }
                    }
                }
                .padding(.bottom, 9)
                first()
                Rectangle().fill(purchaseInk(color).opacity(0.25)).frame(height: 1)
                second()
            }
        }
    }

    private func purchaseKeywordHeading<Icon: View>(
        _ title: String, @ViewBuilder icon: () -> Icon
    ) -> some View {
        HStack(spacing: 5) {
            purchaseKeywordTitle(title)
            icon().frame(width: 23, height: 19).accessibilityHidden(true)
        }
    }

    private func purchaseKeywordTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 19, weight: .bold))
            .foregroundStyle(purchaseSecondaryText)
            .lineLimit(1).minimumScaleFactor(0.75)
    }

    private func annualPurchaseRow(
        _ label: String, value: String?, unit: String, count: Int? = nil,
        badge: String? = nil, color: PurchaseCardColor
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 14)).foregroundStyle(purchaseSecondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let value {
                    annualPurchaseValue(value, unit: unit, size: 25, color: color)
                } else {
                    Text("暂无记录").font(.system(size: 16)).foregroundStyle(purchaseSecondaryText)
                }
                Spacer(minLength: 0)
                if let badge {
                    annualUnitLabel(Text(badge)).fixedSize()
                } else if let count {
                    annualUnitLabel(Text("\(count.formatted())部"))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
        }
    }

    private struct AnnualRotatedCover: ViewModifier {
        let angle: Double
        let width: CGFloat
        let height: CGFloat

        func body(content: Content) -> some View {
            content
                .rotationEffect(.degrees(angle))
                // Keep the rotated corners inside the rasterized area.
                .padding(16)
                .drawingGroup()
                .frame(width: width, height: height)
        }
    }

    private func annualPurchaseAlbums(_ covers: [RankedItem], scale: CGFloat = 1) -> some View {
        let coverShadow = theme == .day ? Self.purchaseColor(0xEACCEB) : Self.purchaseColor(0xA18BCF)
        let angles = [-11.0, 8.0, -5.0, 12.0, -8.0]
        let albums = Array(covers.prefix(angles.count))
        let trailingCenter: CGFloat = 55
        let spread: CGFloat = 30
        let artwork = ZStack {
            ForEach(albums.indices.reversed(), id: \.self) { index in
                dealCover(albums[index], height: 104, cornerRadius: 7)
                    .frame(width: 104)
                    .overlay {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.55), lineWidth: 1)
                    }
                    .modifier(AnnualRotatedCover(angle: angles[index], width: 104, height: 104))
                    .offset(x: trailingCenter - CGFloat(albums.count - 1 - index) * spread)
                    .shadow(color: coverShadow.opacity(0.5), radius: 4, x: 1, y: 4)
            }

            Group {
                if theme == .day {
                    Image(systemName: "sparkle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Self.purchaseColor(0xDD85AB))
                        .accessibilityHidden(true)
                } else {
                    purchaseMotif("sparkle", color: .champagne, size: 15)
                }
            }
            .offset(x: 101, y: -51)
        }
        .frame(width: 234, height: 132)
        .scaleEffect(scale)
        .frame(width: 234 * scale, height: 132 * scale)
        return artwork
    }

    private func annualPurchaseSquare<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay { content() }
    }

    private func annualPeriodWorkCard(
        _ title: LocalizedStringKey, entry: PeriodWork?, color: PurchaseCardColor
    ) -> some View {
        VStack(spacing: 8) {
            PeriodTitlePill(
                title: Text(title),
                tint: theme == .day ? color.dayInk.opacity(0.22) : color.night.opacity(0.24)
            )
            listeningSummaryCard(verticalPadding: 10, horizontalPadding: 10, tint: annualPurchaseTint(color)) {
                VStack(spacing: 4) {
                    if let entry {
                        dealCover(entry.artwork, height: nil, aspectRatio: 3.0 / 2.0)
                            .accessibilityHidden(true)
                            .padding(.bottom, 2)
                        HStack(spacing: 5) {
                            periodWorkNamePill(entry.voices, color: .rose)
                            periodWorkNamePill(entry.circles, color: .mistBlue)
                        }
                        .padding(.bottom, 3)
                    } else {
                        Text("暂无记录")
                            .font(.system(size: 13))
                            .foregroundStyle(purchaseSecondaryText)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    struct PeriodTitlePill: View {
        let title: Text
        var tint: Color? = nil
        var compact = false

        @Environment(\.appTheme) private var theme

        var body: some View {
            HStack(spacing: 5) {
                motif
                title
                    .font(.system(size: compact ? 12 : 16, weight: .semibold))
                    .foregroundStyle(theme == .day ? theme.palette.primaryText : MonthlyListeningSummary.purchaseColor(0xDDD3EE))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(compact ? 0.75 : 0.85)
                    .padding(.horizontal, compact ? 7 : 10)
                    .padding(.vertical, 4)
                    .frame(maxWidth: compact ? .infinity : nil)
                    .background(tint ?? roseTint, in: Capsule())
                motif
            }
        }

        private var roseTint: Color {
            theme == .day ? PurchaseCardColor.rose.dayInk.opacity(0.22) : PurchaseCardColor.rose.night.opacity(0.24)
        }

        private var motifScale: CGFloat { compact ? 0.7 : 1 }

        @ViewBuilder private var motif: some View {
            if theme == .day {
                MonthlyListeningSummary.purchaseBlossom
                    .scaleEffect(0.72 * motifScale)
                    .frame(width: 13 * motifScale, height: 13 * motifScale)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: compact ? "star.fill" : "sparkle")
                    .font(.system(size: compact ? 12 : 11, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [PurchaseCardColor.champagne.night, PurchaseCardColor.champagne.day],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private func periodWorkNamePill(_ names: [String], color: PurchaseCardColor) -> some View {
        if !names.isEmpty {
            Text(names.joined(separator: "、"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(annualNameInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme == .day ? color.dayInk.opacity(0.18) : color.night.opacity(0.30), in: Capsule())
        }
    }

    private struct AnnualPurchaseCoverLayout: Layout {
        private let spacing: CGFloat = 12

        private func columnWidths(_ width: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
            let available = max(0, width - spacing)
            let narrowness = min(1, max(0, (350 - width) / 70))
            let leading = available * (0.50 + 0.08 * narrowness)
            return (leading, available - leading)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 350
            let columns = columnWidths(width)
            let leadingHeight = subviews[0].sizeThatFits(.init(width: columns.leading, height: nil)).height
            let trailingHeight = subviews[1].sizeThatFits(.init(width: columns.trailing, height: nil)).height
            return CGSize(width: width, height: max((width - spacing) / 2, leadingHeight, trailingHeight))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let columns = columnWidths(bounds.width)
            subviews[0].place(at: bounds.origin, anchor: .topLeading,
                              proposal: .init(width: columns.leading, height: bounds.height))
            subviews[1].place(at: CGPoint(x: bounds.minX + columns.leading + spacing, y: bounds.minY), anchor: .topLeading,
                              proposal: .init(width: columns.trailing, height: bounds.height))
        }
    }

    @ViewBuilder
    private func annualStoryCard(year: Int, label: LocalizedStringKey, count: Int, square: Bool = true) -> some View {
        let card = listeningSummaryCard(verticalPadding: 12, fillsHeight: true,
                                        tint: annualPurchaseTint(.rose, featured: true),
                                        decoration: AnyView(annualPurchaseHeroArtwork)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(String(year))年")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(purchaseNumberInk(.rose))
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(label)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(purchaseSecondaryText)
                annualPurchaseValue(count.formatted(), unit: "个故事", size: 55, color: .rose)
                    .padding(.top, -4)
            }
        }
        if square { annualPurchaseSquare { card } }
        else { card }
    }

    private func purchaseNumber(_ amount: Decimal) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "zh_CN")))
    }

    private func purchaseSummaryHeading<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            highlightedMonth(title, size: 19)
                .modifier(MonthlyMarkerStyle(color: markerColor))
            content()
        }
        .font(.system(size: 19))
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(summaryTint, in: RoundedRectangle(cornerRadius: 20))
    }

    private func purchasePoster(_ report: PurchaseReport, exporting: Bool, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            purchaseSummaryHeading(summaryDateTitle(report.date)) {
                if report.summary.count == 0 {
                    Text("这个月还没有购入记录")
                } else {
                    let numberFont = Font.system(size: 19, weight: .semibold, design: .rounded)
                    Text("你购买了 ").foregroundColor(theme.palette.secondaryText) +
                    Text("\(report.summary.count) 部").font(numberFont)
                    Text("使用点数 ").foregroundColor(theme.palette.secondaryText) +
                    Text(report.unit.money(report.summary.amount)).font(numberFont)
                    if report.summary.missingPrices > 0 {
                        Text("\(report.summary.missingPrices) 部未填购入价")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                    dailyBars(report.bars, label: "本月每日消费")
                }
            }
            if report.summary.count > 0 {
                HStack(alignment: .top, spacing: 14) {
                    metric("与上月相比", value: report.comparison)
                    metric("平均每部", value: report.unit.money(report.summary.average))
                }
                purchaseCoverGrid(report.calendarPicks, total: report.summary.count, columnCount: 7, aspectRatio: 1,
                                  overflowCoversTile: true)
                spendingPie(groups: report.voices, total: report.summary.spending)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, exporting ? 20 : adaptive.pageInset).padding(.top, exporting ? 24 : adaptive.visual(24))
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private func purchaseWorksPoster(_ page: Page, report: PurchaseReport, exporting: Bool, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            VStack(alignment: .leading, spacing: 3) {
                Text(page == .deals ? "省在哪，花在哪" : "买回来，听了多久").font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(summaryDateTitle(report.date)).font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
            }
            if page == .deals {
                VStack(alignment: .leading, spacing: 5) {
                    if let savings = report.savings {
                        Text(savings < 0 ? "实付比原价高 \(report.unit.money(abs(savings)))" : "\(periodPrefix)共省 \(report.unit.money(savings))")
                            .font(.headline)
                    } else {
                        Text("\(periodPrefix)暂无可对比的价格").font(.subheadline)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(summaryTint, in: RoundedRectangle(cornerRadius: 18))
                dealGroup("优惠最多", entries: report.biggestSavings, emptyText: "\(periodPrefix)暂无可比较的优惠", horizontal: true)
                dealGroup("入手价最高", entries: report.highestPrices, emptyText: "\(periodPrefix)暂无其他已填写购入价的作品", horizontal: true)
            } else {
                dealGroup("听得最多", entries: report.mostListened, emptyText: "\(periodPrefix)购入的作品暂无收听记录")
                dealGroup("听得最少", entries: report.leastListened, emptyText: "\(periodPrefix)暂无可统计的购入作品")
                if report.unheardCount > 0 {
                    monthlyUnheardBadge(report.unheardCount)
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
    }

    private func annualPurchaseListeningPoster(_ report: PurchaseReport, exporting: Bool) -> some View {
        let thresholds = ListeningThresholds(workMinutes: workListeningMinutes)
        let unheardLabel = thresholds.isWorkThresholdEnabled ? " 部本年未听" : " 部尚未收听"
        let colors: [PurchaseCardColor] = [.rose, .apricot, .leaf, .lilac, .mistBlue]
        return VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            annualInlineHeading("念念不忘", date: report.date)
            VStack(spacing: 12) {
                ForEach(Array(report.annualAwards.enumerated()), id: \.element.title) { index, award in
                    annualPurchaseAwardCard(award, color: colors[index % colors.count])
                }
            }
            listeningSummaryCard(verticalPadding: 12, tint: annualPurchaseTint(.rose)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("未完待续").font(.system(size: 19, weight: .semibold))
                    (Text("全年购入 · ").foregroundColor(purchaseSecondaryText)
                     + Text(report.unheardCount.formatted()).fontWeight(.semibold)
                        .foregroundColor(purchaseNumberInk(.rose))
                     + Text(unheardLabel).foregroundColor(purchaseSecondaryText))
                        .font(.system(size: 16))
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func annualPurchaseAwardCard(_ award: PurchaseAward, color: PurchaseCardColor) -> some View {
        let artworkFill = theme == .day ? color.day.opacity(0.73) : color.night.opacity(0.16)
        let badgeFill = theme == .day ? color.day.opacity(0.93) : artworkFill
        return GeometryReader { geometry in
            let coverWidth = geometry.size.width * 0.4
            let height = geometry.size.height
            HStack(spacing: 0) {
                Group {
                    if let entry = award.entry {
                        rankingArtwork(entry, icon: "trophy.fill", width: coverWidth, height: height)
                    } else {
                        Image(systemName: "trophy.fill")
                            .font(.title2)
                            .foregroundStyle(purchaseNumberInk(color))
                            .frame(width: coverWidth, height: height)
                            .background(artworkFill)
                    }
                }
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                              .init(color: .black, location: 0.64),
                                              .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(award.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(annualNameInk)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(badgeFill, in: Capsule())
                    Spacer(minLength: 0)
                    if let value = award.value {
                        Text("\(award.prefix)\(value)\(award.suffix)")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundStyle(purchaseNumberInk(color))
                            .lineLimit(1).minimumScaleFactor(0.72)
                            .padding(.leading, 9)
                    } else {
                        Text("暂无符合条件的作品")
                            .font(.system(size: 15))
                            .foregroundStyle(purchaseSecondaryText)
                            .padding(.leading, 9)
                    }
                    Spacer(minLength: 0)
                    Text(award.description)
                        .font(.system(size: 12))
                        .foregroundStyle(purchaseSecondaryText.opacity(0.73))
                        .lineLimit(2)
                        .padding(.leading, 9)
                }
                .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height)
            }
        }
        .frame(height: 106)
        .background(summaryTint, in: RoundedRectangle(cornerRadius: 20))
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    private func monthlyUnheardBadge(_ count: Int) -> some View {
        let number = Text("\(count)").font(.system(.footnote, design: .rounded).weight(.medium))
        return Text("\(periodPrefix)购入 · \(number) 部未听")
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(theme.palette.accent.opacity(0.12), in: Capsule())
    }

    private func dealGroup(_ title: String, entries: [RankedItem], emptyText: String, horizontal: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if entries.isEmpty {
                Text(emptyText).font(.footnote).foregroundStyle(theme.palette.secondaryText)
            } else if horizontal {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
                    ForEach(entries) { entry in
                        VStack(spacing: 3) {
                            dealCover(entry, height: nil)
                                .overlay(alignment: .bottom) {
                                    coverCaption(entry.minutes)
                                }
                            dealDetail(entry, lines: 1)
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            } else {
                ForEach(entries) { entry in
                    monthlyListeningRow(entry)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func monthlyListeningRow(_ entry: RankedItem, isTrack: Bool = false) -> some View {
        HStack(spacing: 12) {
            dealCover(entry, height: 49)
                .frame(width: 60)
                .frame(width: 71)
            VStack(alignment: .leading, spacing: 3) {
                workLabel(entry, isTrack: isTrack)
                    .font(.caption).lineLimit(2)
                if isTrack, let work = entry.listeningDetail {
                    MonthlyWorkLabel(fallback: work, identity: entry.ownerWorkID.flatMap { exportIdentities[$0] })
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                } else {
                    dealDetail(entry, lines: 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dealValue(entry)
        }
        .accessibilityElement(children: .combine)
    }

    private func dealCover(_ entry: RankedItem, height: CGFloat?, cornerRadius: CGFloat = 8, aspectRatio: CGFloat = 1.24) -> some View {
        Group {
            if let height {
                Color.clear.frame(height: height)
            } else {
                Color.clear.aspectRatio(aspectRatio, contentMode: .fit)
            }
        }
            .overlay {
                GeometryReader { geometry in
                    rankingArtwork(entry, icon: "waveform", width: geometry.size.width, height: geometry.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .accessibilityLabel(hideWorkNames ? "作品封面" : entry.name)
    }

    @ViewBuilder private func dealDetail(_ entry: RankedItem, lines: Int) -> some View {
        if let detail = entry.listeningDetail {
            Text(detail)
                .font(.caption2)
                .foregroundStyle(theme.palette.secondaryText)
                .lineLimit(lines)
        }
    }

    private func dealValue(_ entry: RankedItem) -> some View {
        Text("000h 00m")
            .hidden()
            .overlay(alignment: .trailing) {
                Text(entry.minutes)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.system(.subheadline, design: isAnnual ? .default : .rounded).weight(.semibold)).monospacedDigit()
            .foregroundStyle(theme.palette.accent)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.minutes)
    }

    private func coverCaption(_ value: String, detail: String? = nil) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            if let detail {
                Text(detail).font(.caption2.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 4).padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(purchasePriceTint)
    }

    private var purchasePriceTint: Color {
        theme == .day ? Color(red: 0.99, green: 0.89, blue: 0.94).opacity(0.72)
            : Color(red: 0.32, green: 0.29, blue: 0.51).opacity(0.72)
    }

    private static let summaryMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let purchaseCalendarLimit = 35
    private static let coverGalleryLimit = 32
    private static let annualPriceGalleryLimit = 28
    private static let unheardGalleryLimit = 16

    private func purchaseCoverGrid(
        _ entries: [RankedItem], total: Int, columnCount: Int, aspectRatio: CGFloat, overflowCoversTile: Bool = false,
        showPanel: Bool = true, glassOverflow: Bool = false
    ) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: columnCount)
        let overflow = total - entries.count
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                dealCover(entry, height: nil, cornerRadius: 0, aspectRatio: aspectRatio)
                    .blur(radius: glassOverflow && entry.id == entries.last?.id && overflow > 0 ? 1.5 : 0)
                    .overlay(alignment: overflowCoversTile ? .center : .bottomTrailing) {
                        if entry.id == entries.last?.id, overflow > 0 {
                            Text("+\(overflow)")
                                .font(glassOverflow ? .system(size: 24, weight: .bold, design: .rounded)
                                      : .system(.caption, design: isAnnual ? .default : .rounded).weight(.semibold))
                                .monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.65)
                                .padding(4)
                                .frame(maxWidth: overflowCoversTile ? .infinity : nil,
                                       maxHeight: overflowCoversTile ? .infinity : nil)
                                .foregroundStyle(glassOverflow
                                                 ? Self.purchaseColor(theme == .day ? 0x963E67 : 0xE9DBFF)
                                                 : theme.palette.primaryText)
                                .background(glassOverflow ? purchasePriceTint.opacity(0.65) : purchasePriceTint)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(showPanel ? 10 : 0)
        .background {
            if showPanel { RoundedRectangle(cornerRadius: 18).fill(rankingListTint) }
        }
    }

    private enum ListeningPicksSection { case combined, tracks, unheard }

    private func listeningPicksPoster(
        date: Date, exporting: Bool, section: ListeningPicksSection = .combined
    ) -> some View {
        let total = prepared?.unheardCount ?? 0
        let entries = prepared?.unheard ?? []
        let dateTitle = "\(calendar.component(.year, from: date).formatted(.number.grouping(.never))) 年 \(calendar.component(.month, from: date)) 月"
        return VStack(alignment: .leading, spacing: 16) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    summaryExportWordmark
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("反复听，慢慢听").font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(dateTitle).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
            }
            if section != .unheard { monthlyTrackCard }
            if section != .tracks {
                VStack(alignment: .leading, spacing: 10) {
                    Text("待听故事").font(.headline)
                    if entries.isEmpty {
                        Text("本月购入且本月未听的作品为 0 部")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    } else {
                        purchaseCoverGrid(entries, total: total, columnCount: 4, aspectRatio: 1.24, showPanel: false)
                            .frame(maxWidth: 420)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
                if total > 0 {
                    monthlyUnheardBadge(total)
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var monthlyTrackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isAnnual ? "反复重温" : "最常听的音轨").font(.headline)
            if let tracks = prepared?.trackRanking, !tracks.isEmpty {
                ForEach(tracks) { track in
                    monthlyListeningRow(track, isTrack: true)
                }
            } else {
                Text("暂无可统计的音轨").font(.footnote).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func annualPurchasePriceGallery(_ report: PurchaseReport, isBudget: Bool, exporting: Bool) -> some View {
        let entries = isBudget ? report.budgetPicks : report.premiumPicks
        let count = isBudget ? report.budgetCount : report.premiumCount
        let amount = isBudget ? report.budgetSpending : report.premiumMax
        let limit = isBudget ? "< 500" : "> 1200"
        return VStack(alignment: .leading, spacing: 16) {
            summaryExportMark(exporting: exporting)
            VStack(alignment: .leading, spacing: 8) {
                annualInlineHeading(isBudget ? "花小钱办大事" : "心动不如行动",
                                    note: "\(limit)\(report.unit.code)")
                annualSummaryMetrics {
                    annualSummaryMetric(isBudget ? "攒下鸡蛋" : "迫不及待入手",
                                        value: count.formatted(), unit: isBudget ? "个" : "部",
                                        icon: isBudget ? "oval.fill" : "heart.fill", color: .rose)
                    annualSummaryMetric(isBudget ? "合计花费" : "最贵的一部",
                                        value: amount.map(purchaseNumber) ?? "—", unit: report.unit.code,
                                        icon: "bag.fill", color: theme == .day ? .leaf : .lilac)
                }
            }
            if entries.isEmpty {
                Text("本年没有符合条件的作品")
                    .font(.subheadline)
                    .foregroundStyle(theme.palette.secondaryText)
            } else {
                purchaseCoverGrid(entries, total: count, columnCount: 4, aspectRatio: 1.24,
                                  overflowCoversTile: true, glassOverflow: true)
                    .frame(maxWidth: 420)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func coverGalleryPoster(
        _ title: String, subtitle: String, entries: [RankedItem], total: Int, emptyText: String, exporting: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if exporting {
                HStack(spacing: 8) {
                    Image("CherryBoxShareMark").resizable().scaledToFit().frame(width: 25, height: 25)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                    summaryExportWordmark
                }
            } else {
                Color.clear.frame(height: 14).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(subtitle)
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
            }
            if entries.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(theme.palette.secondaryText)
            } else {
                purchaseCoverGrid(entries, total: total, columnCount: 4, aspectRatio: 1.24)
                    .frame(maxWidth: 420)
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .padding(.horizontal, exporting ? 20 : adaptive.pageInset).padding(.top, exporting ? 24 : adaptive.visual(24))
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func spendingPie(groups: [SpendingGroup], total: Decimal) -> some View {
        let colors: [Color] = theme == .day
            ? [Color(red: 0.94, green: 0.54, blue: 0.68), Color(red: 0.64, green: 0.79, blue: 0.49),
               Color(red: 0.73, green: 0.63, blue: 0.90), Color(red: 0.98, green: 0.74, blue: 0.50)]
            : [Color(red: 0.72, green: 0.69, blue: 0.96), Color(red: 0.87, green: 0.55, blue: 0.68),
               Color(red: 0.39, green: 0.73, blue: 0.72), Color(red: 0.86, green: 0.71, blue: 0.48)]
        let otherColor = theme == .day ? Color(red: 0.90, green: 0.80, blue: 0.86)
            : theme.palette.secondaryText.opacity(0.45)
        return VStack(alignment: .leading, spacing: 8) {
            if groups.isEmpty || total <= 0 {
                Text("暂无 CV 消费分布").font(.caption).foregroundStyle(theme.palette.secondaryText)
            } else {
                GeometryReader { geometry in
                    let chartWidth = geometry.size.width * 0.5
                    let diameter = min(chartWidth, geometry.size.height)
                    HStack(spacing: 12) {
                        Canvas { context, size in
                            let center = CGPoint(x: size.width / 2, y: size.height / 2)
                            var start = -90.0
                            for (index, group) in groups.enumerated() {
                                let end = start + 360 * fraction(group.amount, of: total)
                                var slice = Path()
                                slice.move(to: center)
                                slice.addArc(center: center, radius: min(size.width, size.height) / 2,
                                             startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
                                slice.closeSubpath()
                                let color = index < colors.count && !group.id.isEmpty ? colors[index] : otherColor
                                context.fill(slice, with: .color(color))
                                start = end
                            }
                        }
                        .frame(width: diameter, height: diameter)
                        .frame(width: chartWidth)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(groups.indices, id: \.self) { index in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(index < colors.count && !groups[index].id.isEmpty ? colors[index] : otherColor)
                                        .frame(width: 6, height: 6)
                                    Text(groups[index].name).lineLimit(1)
                                    Text(fraction(groups[index].amount, of: total).formatted(.percent.precision(.fractionLength(0))))
                                        .font(.system(.caption, design: .rounded))
                                        .monospacedDigit().fixedSize()
                                }
                                .font(.caption)
                                .foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: geometry.size.height)
                }
                .frame(height: 108)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rankingListTint, in: RoundedRectangle(cornerRadius: 18))
    }

    private func fraction(_ amount: Decimal, of total: Decimal) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, NSDecimalNumber(decimal: amount / total).doubleValue))
    }

    private func spendingGroups(_ records: [PurchaseRecord], category: LibraryCategory) -> [SpendingGroup] {
        var groups: [String: SpendingGroup] = [:]
        for record in records {
            var names: [String: String] = [:]
            for name in record.info.names(for: category) {
                names[name.precomposedStringWithCanonicalMapping] = name
            }
            if names.isEmpty { names[""] = "未填写" }
            for (key, name) in names {
                groups[key, default: SpendingGroup(id: key, name: name)].count += 1
                if let price = record.price {
                    groups[key, default: SpendingGroup(id: key, name: name)].amount += price / Decimal(names.count)
                    groups[key, default: SpendingGroup(id: key, name: name)].pricedCount += 1
                }
            }
        }
        return groups.values.filter { $0.amount > 0 }.sorted {
            $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount
        }
    }

    private func ringGroups(_ groups: [SpendingGroup]) -> [SpendingGroup] {
        let named = groups.filter { !$0.id.isEmpty }
        var result = Array(named.prefix(4))
        let other = named.dropFirst(4).reduce(Decimal.zero) { $0 + $1.amount }
        if other > 0 { result.append(SpendingGroup(id: "", name: "其他", amount: other)) }
        result.append(contentsOf: groups.filter { $0.id.isEmpty })
        return result
    }

    private func annualPurchaseHighlights(
        daily: [String: PurchaseDaySummary], topVoice: SpendingGroup?, voiceCovers: [RankedItem],
        monthlyVoices: [String: RankedItem],
        priced: [PricedWork], savings: Decimal?, records: [PurchaseRecord], period: DateInterval
    ) -> AnnualPurchaseHighlights {
        let today = calendar.startOfDay(for: Date())
        let purchaseDays = Set(records.compactMap { $0.date }.map { calendar.startOfDay(for: $0) }.filter { $0 <= today })
        let firstPurchase = purchaseDays.min()
        var firstPurchaseByVoice: [String: Date] = [:]
        var worksByCircle: [String: Set<UUID>] = [:]
        for record in records {
            guard let date = record.date, date >= period.start, date < period.end, date <= today else { continue }
            for name in record.info.names(for: .actors) where !name.isEmpty {
                let voice = name.precomposedStringWithCanonicalMapping
                firstPurchaseByVoice[voice] = min(firstPurchaseByVoice[voice] ?? date, date)
            }
            for name in record.info.names(for: .circles) where !name.isEmpty {
                worksByCircle[name.precomposedStringWithCanonicalMapping, default: []].insert(record.id)
            }
        }
        let firstVoice = firstPurchaseByVoice.min {
            $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
        }?.key
        let monthly = PurchaseStatistics.monthlyTotals(daily)
        let peakMonth = monthly.filter { $0.value.pricedCount > 0 }.min {
            $0.value.spending == $1.value.spending ? $0.key < $1.key : $0.value.spending > $1.value.spending
        }
        let peakDay = daily.min {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        func priceCount(_ item: PricedWork?) -> (price: Decimal, count: Int)? {
            item.map { item in (item.price, priced.count { $0.price == item.price }) }
        }
        return AnnualPurchaseHighlights(
            dayCount: daily.count,
            daily: daily,
            firstPurchase: firstPurchase,
            daysSinceFirstPurchase: firstPurchase.flatMap { calendar.dateComponents([.day], from: $0, to: today).day },
            lifetimePurchaseDays: purchaseDays.count,
            voiceCount: firstPurchaseByVoice.count,
            firstVoice: firstVoice,
            circleCount: worksByCircle.count,
            mostWorksForOneCircle: worksByCircle.values.map(\.count).max() ?? 0,
            topVoice: topVoice,
            voiceCovers: voiceCovers,
            monthlyVoices: monthlyVoices,
            peakMonth: peakMonth.flatMap { entry in Int(entry.key.suffix(2)).map { ($0, entry.value.spending) } },
            peakDay: peakDay.flatMap { entry in ListeningHistory.date(entry.key).map { ($0, entry.value.count) } },
            lowestPrice: priceCount(priced.first),
            highestPrice: priceCount(priced.last),
            savings: savings
        )
    }

    private func annualPurchaseAwardSelections(
        records: [PurchaseRecord], listening: ListeningReviewData.SummaryTotals, unit: PurchaseUnit,
        thresholds: ListeningThresholds
    ) -> [(title: String, description: String, record: PurchaseRecord?, prefix: String, value: String?, suffix: String)] {
        let listened = records.filter { listening.works[$0.id, default: 0] > 0 }.sorted {
            let left = listening.works[$0.id, default: 0]
            let right = listening.works[$1.id, default: 0]
            return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
        }
        let longest = listened.first
        let longestDuration = longest.map { record in
            let seconds = listening.works[record.id, default: 0]
            guard seconds >= 60 else { return "不到 1 分" }
            let minutes = Int(min(seconds / 60, Double(Int32.max)))
            return "\(minutes / 60) 时 \(minutes % 60) 分"
        }
        let bestValue = records.compactMap { record -> (record: PurchaseRecord, rate: Double)? in
            guard let price = record.price, price > 0,
                  let seconds = listening.cumulativeSecondsByWork[record.id], seconds > 0 else { return nil }
            let rate = NSDecimalNumber(decimal: price).doubleValue / (seconds / 3_600)
            guard rate.isFinite else { return nil }
            return (record, rate)
        }.min {
            $0.rate == $1.rate ? $0.record.id.uuidString < $1.record.id.uuidString : $0.rate < $1.rate
        }
        var monthCounts: [UUID: Int] = [:]
        for works in listening.monthlyWorks.values {
            for (id, work) in works where thresholds.hasListenedToWork(seconds: work.seconds) {
                monthCounts[id, default: 0] += 1
            }
        }
        let mostMonths = monthCounts.values.max()
        let returningWork = mostMonths.flatMap { count in listened.first { monthCounts[$0.id] == count } }
        let longestTrack = listening.tracks.first
        let trackWork = longestTrack.flatMap { track in records.first { $0.id == track.workID } }
        let today = calendar.startOfDay(for: Date())
        let longestWait = records.compactMap { record -> (record: PurchaseRecord, days: Int)? in
            guard let purchased = record.date, let key = listening.firstWorkDays[record.id],
                  let first = ListeningHistory.date(key), first >= purchased, first <= today,
                  let days = calendar.dateComponents([.day], from: purchased, to: first).day else { return nil }
            return (record, days)
        }.min {
            $0.days == $1.days ? $0.record.id.uuidString < $1.record.id.uuidString : $0.days > $1.days
        }
        func minutes(_ seconds: Double) -> String {
            seconds < 60 ? "<1" : Int(min(seconds / 60, Double(Int32.max))).formatted()
        }

        return [
            ("年度长情奖", "今年累计收听时长最长的作品", longest,
             "", longestDuration, ""),
            ("常回家看看", "今年换了好几轮月历，它还在", returningWork,
             "有 ", returningWork.flatMap { monthCounts[$0.id]?.formatted() }, " 个月听过它"),
            ("单曲循环钉子户", "今年累计播放时长最长的单条音轨", trackWork,
             "单曲播放 ", longestTrack.map { minutes($0.seconds) }, " 分钟"),
            ("性价比之王", "付费作品中，每小时收听成本最低", bestValue?.record,
             "每小时 ", bestValue.map { $0.rate.formatted(.number.precision(.fractionLength(0...2))) }, " \(unit.code)"),
            ("考古专家", "购入后隔最久才第一次收听的作品", longestWait?.record,
             "购入后 ", longestWait.map { $0.days.formatted() }, " 天收听")
        ]
    }

    private func generatePurchase(_ request: Request) async {
        do {
            let descriptor = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil })
            let works = try modelContext.fetch(descriptor).sorted { $0.importedAt > $1.importedAt }
            let excluded = ReviewExclusions.decode(request.exclusions)
            let catalog = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(works), includingPeople: false)
            try Task.checkCancellation()
            prepareExportIdentities(works, sources: Dictionary(uniqueKeysWithValues: catalog.sources.map { ($0.id, $0) }))
            let period: ReviewPeriod = isAnnual ? .year : .month
            guard let interval = ListeningHistory.interval(period, at: request.month),
                  let priorInterval = PurchaseStatistics.comparisonInterval(period, at: request.month) else { return }
            let elapsed = ListeningHistory.elapsedDays(interval)
            let periodEnd = isAnnual
                ? min(interval.end, calendar.date(byAdding: .day, value: elapsed, to: interval.start) ?? interval.end)
                : interval.end
            let currentInterval = DateInterval(start: interval.start, end: periodEnd)
            let coverRecords = catalog.sources.map {
                PurchaseRecord(id: $0.id, overview: $0.overview, source: $0)
            }
            let records = coverRecords.filter { !excluded.contains($0.id) }
            let current = PurchaseStatistics.records(records, during: currentInterval)
            let summary = PurchaseStatistics.summary(current)
            let previous = PurchaseStatistics.summary(PurchaseStatistics.records(records, during: priorInterval))
            let unit = PurchaseUnit(code: purchaseUnitCode)
            let comparison: String
            if let currentAmount = summary.amount, let previousAmount = previous.amount {
                let change = currentAmount - previousAmount
                comparison = change == 0 ? "持平" : (change > 0 ? "+" : "−") + unit.money(abs(change))
            } else {
                comparison = "暂无可比金额"
            }
            let daily = PurchaseStatistics.dailyTotals(current)
            let chartAmounts = isAnnual ? [] : ListeningHistory.calendarDays(in: request.month).compactMap { day in
                day.map { daily[ListeningHistory.key($0)]?.spending ?? 0 }
            }
            let peak = chartAmounts.max() ?? 0
            let bars = chartAmounts.map { amount in
                amount > 0 ? 5 + 39 * fraction(amount, of: peak) : 4
            }
            let voices = spendingGroups(current, category: .actors)
            let top = voices.filter { !$0.id.isEmpty }.prefix(5)
            let byMonth = isAnnual ? Dictionary(grouping: current) { record in
                record.date.map { String(ListeningHistory.key($0).prefix(7)) } ?? ""
            } : [:]
            let monthLeaders = byMonth.compactMapValues { records in
                spendingGroups(records, category: .actors).first { !$0.id.isEmpty }
            }
            let preferences = CategoryCoverPreferences.read(UserDefaults.standard.string(forKey: CategoryCoverPreferences.key) ?? "")
            var urls: [String: URL] = [:]
            let displayedVoices = Set(top.map(\.id)).union(monthLeaders.values.map(\.id))
            for voice in displayedVoices {
                let preferred = preferences[CategoryCoverPreferences.identity(.actors, voice)]
                let matches = coverRecords.filter { record in
                    record.info.cover != nil &&
                        record.info.names(for: .actors).contains { $0.precomposedStringWithCanonicalMapping == voice }
                }
                urls[voice] = (matches.first { $0.id == preferred } ?? matches.first)?.info.cover
            }
            let circles = spendingGroups(current, category: .circles)
            let topCircles = circles.filter { !$0.id.isEmpty }.prefix(5)
            for circle in topCircles {
                let matches = coverRecords.filter {
                    $0.info.cover != nil &&
                        $0.info.names(for: .circles).contains { $0.precomposedStringWithCanonicalMapping == circle.id }
                }
                let preferred = preferences[CategoryCoverPreferences.identity(.circles, circle.name)]
                urls["circle:" + circle.id] = (matches.first { $0.id == preferred } ?? matches.first)?.info.cover
            }
            let sourceByID = Dictionary(uniqueKeysWithValues: catalog.sources.map { ($0.id, $0) })
            var priced: [PricedWork] = []
            var comparable: [DiscountedWork] = []
            let compatibleUnits = ["PT", "JPY", "日元", "円"].contains(unit.code.uppercased())
            for record in current {
                guard let price = record.price else { continue }
                let item = PricedWork(record: record, price: price)
                priced.append(item)
                if compatibleUnits, let fields = sourceByID[record.id]?.overview.effectiveFields {
                    let rawPrice = fields[DLsiteMetadataDraft.officialPriceField] ?? fields[DLsiteMetadataDraft.officialPriceLabel]
                    if let original = PurchaseStatistics.price(rawPrice) {
                        comparable.append(DiscountedWork(purchase: item, original: original))
                    }
                }
            }
            priced.sort {
                if $0.price != $1.price { return $0.price < $1.price }
                return $0.record.id.uuidString < $1.record.id.uuidString
            }
            let budgetItems = compatibleUnits ? priced.filter { $0.price < 500 } : []
            let budget = budgetItems.prefix(isAnnual ? Self.annualPriceGalleryLimit : Self.coverGalleryLimit)
            let premiumItems = isAnnual && compatibleUnits ? priced.filter { $0.price > 1_200 } : []
            let premium = premiumItems.reversed().prefix(Self.annualPriceGalleryLimit)
            let chronologicalRecords = current.sorted {
                if $0.date != $1.date { return ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
                return $0.id.uuidString < $1.id.uuidString
            }
            let galleryCount = min(chronologicalRecords.count, Self.purchaseCalendarLimit)
            let calendarRecords = (0..<galleryCount).map { index in
                let position = isAnnual && galleryCount > 1
                    ? index * (chronologicalRecords.count - 1) / (galleryCount - 1)
                    : index
                return chronologicalRecords[position]
            }
            let discounted = comparable.filter { $0.original > $0.purchase.price }.sorted {
                let left = $0.original - $0.purchase.price
                let right = $1.original - $1.purchase.price
                if left != right { return left > right }
                return $0.purchase.record.id.uuidString < $1.purchase.record.id.uuidString
            }.prefix(6)
            let discountedIDs = Set(discounted.map { $0.purchase.record.id })
            let highest = priced.reversed().filter { !discountedIDs.contains($0.record.id) }.prefix(6)
            let originals = Dictionary(uniqueKeysWithValues: comparable.map { ($0.purchase.record.id, $0) })
            let listeningExcluded = ReviewExclusions.decode(exclusions)
            let listeningRecords = current.filter { !listeningExcluded.contains($0.id) }
            let listeningIDs = Set(listeningRecords.map(\.id))
            let dates = isAnnual ? annualDates(start: interval.start, count: elapsed)
                : ListeningHistory.calendarDays(in: request.month).compactMap { $0 }
            let listeningDays = Set(dates.map { ListeningHistory.key($0) })
            let sources = try ListeningReviewData.monthlySources(in: modelContext, excluding: [],
                                                                   including: listeningIDs, includeHistory: isAnnual)
            let listening = try await ListeningReviewData.monthlyOverview(sources: sources, days: listeningDays,
                                                                          excluding: [], includeHistory: isAnnual)
            let annualAwardSelections = isAnnual ? annualPurchaseAwardSelections(
                records: listeningRecords, listening: listening, unit: unit, thresholds: request.thresholds
            ) : []
            let unheardCount = listeningRecords.count { record in
                if isAnnual && !request.thresholds.isWorkThresholdEnabled {
                    return listening.cumulativeSecondsByWork[record.id] == nil && listening.firstWorkDays[record.id] == nil
                }
                return !request.thresholds.hasListenedToWork(seconds: listening.works[record.id] ?? 0)
            }
            let listened = listeningRecords.filter { (listening.works[$0.id] ?? 0) > 0 }
            let most = listened.sorted {
                let left = listening.works[$0.id] ?? 0
                let right = listening.works[$1.id] ?? 0
                return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
            }.prefix(4)
            let least = listeningRecords.sorted {
                let left = listening.works[$0.id] ?? 0
                let right = listening.works[$1.id] ?? 0
                if left != right { return left < right }
                if left == 0, $0.price != $1.price {
                    return ($0.price ?? -1) > ($1.price ?? -1)
                }
                return $0.id.uuidString < $1.id.uuidString
            }.prefix(4)
            let voiceCoverRecords: [PurchaseRecord]
            if isAnnual, let voice = top.first {
                let matchingCovers = chronologicalRecords.filter { record in
                    record.info.cover != nil && record.info.names(for: .actors).contains {
                        $0.precomposedStringWithCanonicalMapping == voice.id
                    }
                }
                voiceCoverRecords = Array(matchingCovers.shuffled().prefix(5))
            } else {
                voiceCoverRecords = []
            }
            var displayed = isAnnual ? premium.map { $0.record } : highest.map { $0.record }
            displayed.append(contentsOf: voiceCoverRecords)
            displayed.append(contentsOf: budget.map { $0.record })
            displayed.append(contentsOf: calendarRecords)
            if !isAnnual { displayed.append(contentsOf: discounted.map { $0.purchase.record }) }
            if isAnnual {
                displayed.append(contentsOf: annualAwardSelections.compactMap(\.record))
            } else {
                displayed.append(contentsOf: most)
                displayed.append(contentsOf: least)
            }
            for record in displayed {
                urls[record.id.uuidString] = record.info.cover
            }
            let endpointArtworkKeys = isAnnual
                ? Set([chronologicalRecords.first?.id, chronologicalRecords.last?.id].compactMap { $0?.uuidString })
                : []
            let coverURLs = urls
            let decoder = Task.detached(priority: .utility) {
                coverURLs.reduce(into: [String: CGImage]()) { images, item in
                    let (key, url) = item
                    guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
                    images[key] = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: endpointArtworkKeys.contains(key) ? 540 : 420
                    ] as CFDictionary)
                }
            }
            let covers = await withTaskCancellationHandler { await decoder.value } onCancel: { decoder.cancel() }
            try Task.checkCancellation()
            guard selectedMonth == request.month else { return }
            let ranking = top.map { voice in
                let average = unit.money(voice.amount / Decimal(voice.pricedCount))
                return RankedItem(id: voice.id, name: voice.name, minutes: unit.money(voice.amount),
                                  cover: covers[voice.id], listeningDetail: "购入 \(voice.count) 部 · 均价 \(average)")
            }
            let circleRanking = topCircles.map { circle in
                RankedItem(id: circle.id, name: circle.name, minutes: unit.money(circle.amount),
                           cover: covers["circle:" + circle.id],
                           barFraction: fraction(circle.amount, of: topCircles.first?.amount ?? 0))
            }
            let displayedIDs = Set(displayed.map(\.id))
            let titles = Dictionary(uniqueKeysWithValues: works.filter { displayedIDs.contains($0.id) }.map { work in
                (work.id, work.presentedTitle(showCode: showWorkCodes, fallback: sourceByID[work.id]?.overview.importFallbackTitle ?? ""))
            })
            func rankedWork(_ record: PurchaseRecord, value: String, detail: String? = nil) -> RankedItem {
                RankedItem(id: record.id.uuidString, name: titles[record.id] ?? "作品", minutes: value,
                           cover: covers[record.id.uuidString], listeningDetail: detail)
            }
            func priceRow(_ item: PricedWork) -> RankedItem {
                rankedWork(item.record, value: unit.money(item.price))
            }
            func discountRow(_ item: DiscountedWork) -> RankedItem {
                let rate = item.savedRate
                let percent = NSDecimalNumber(decimal: abs(rate)).doubleValue.formatted(.percent.precision(.fractionLength(0...1)))
                let description = rate == 0 ? "原价购入" : rate > 0 ? "省 \(percent)" : "高于原价 \(percent)"
                return rankedWork(item.purchase.record, value: unit.money(item.purchase.price), detail: description)
            }
            func listeningRow(_ record: PurchaseRecord) -> RankedItem {
                let seconds = listening.works[record.id] ?? 0
                return rankedWork(record, value: isAnnual ? Month.minutes(seconds) : Month.compactDuration(seconds),
                                  detail: "购入价 \(unit.money(record.price))")
            }
            let biggestSavings: [RankedItem] = isAnnual ? [] : discounted.map(discountRow)
            let highestPrices: [RankedItem] = isAnnual ? [] : highest.map { item in
                if let original = originals[item.record.id], original.original > 0 {
                    return discountRow(original)
                }
                return rankedWork(item.record, value: unit.money(item.price), detail: "暂无折扣资料")
            }
            let mostListened = isAnnual ? [] : most.map(listeningRow)
            let leastListened = isAnnual ? [] : least.map(listeningRow)
            let annualAwards = annualAwardSelections.map { selection in
                PurchaseAward(title: selection.title, description: selection.description,
                              entry: selection.record.map { rankedWork($0, value: "") },
                              prefix: selection.prefix, value: selection.value, suffix: selection.suffix)
            }
            let savings = comparable.isEmpty ? nil : comparable.reduce(Decimal.zero) { $0 + ($1.original - $1.purchase.price) }
            let annualHighlights = isAnnual ? annualPurchaseHighlights(
                daily: daily, topVoice: top.first,
                voiceCovers: voiceCoverRecords.filter { covers[$0.id.uuidString] != nil }
                    .map { rankedWork($0, value: unit.money($0.price)) },
                monthlyVoices: monthLeaders.mapValues { voice in
                    RankedItem(id: voice.id, name: voice.name, minutes: unit.money(voice.amount), cover: covers[voice.id])
                },
                priced: priced,
                savings: comparable.isEmpty ? nil : comparable.reduce(Decimal.zero) {
                    $0 + max(0, $1.original - $1.purchase.price)
                },
                records: records, period: currentInterval
            ) : nil
            func purchaseEndpoint(_ record: PurchaseRecord?) -> PeriodWork? {
                guard isAnnual, let record else { return nil }
                return PeriodWork(artwork: rankedWork(record, value: ""),
                                  voices: record.info.names(for: .actors),
                                  circles: record.info.names(for: .circles))
            }
            purchase = PurchaseReport(annualHighlights: annualHighlights,
                                      date: request.month, summary: summary, comparison: comparison,
                                      bars: bars, voices: ringGroups(voices),
                                      ranking: ranking, circleRanking: circleRanking,
                                      rankedVoiceCount: voices.filter { !$0.id.isEmpty }.count,
                                      rankedCircleCount: circles.filter { !$0.id.isEmpty }.count,
                                      periodEndpoints: (purchaseEndpoint(chronologicalRecords.first),
                                                        purchaseEndpoint(chronologicalRecords.last)),
                                      calendarPicks: calendarRecords.map { rankedWork($0, value: unit.money($0.price)) },
                                      budgetPicks: budget.map(priceRow),
                                      budgetCount: budgetItems.count,
                                      budgetSpending: budgetItems.reduce(Decimal.zero) { $0 + $1.price },
                                      premiumPicks: premium.map(priceRow), premiumCount: premiumItems.count,
                                      premiumMax: premiumItems.last?.price,
                                      biggestSavings: biggestSavings, highestPrices: highestPrices,
                                      mostListened: mostListened,
                                      leastListened: leastListened,
                                      unheardCount: unheardCount,
                                      annualAwards: annualAwards,
                                      savings: savings, unit: unit)
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private func generateMonth(_ request: Request) async {
        loadFailed = false
        prepared = nil
        let annual = isAnnual
        let interval = calendar.dateInterval(of: annual ? .year : .month, for: request.month)
        let elapsed = interval.map { ListeningHistory.elapsedDays($0) } ?? 0
        let dates = annual ? annualDates(start: request.month, count: elapsed)
            : ListeningHistory.calendarDays(in: request.month).compactMap { $0 }
        let days = Set(dates.map { ListeningHistory.key($0) })
        let previousMonth = annual ? nil : calendar.date(byAdding: .month, value: -1, to: request.month)
        let previousDays = Set(previousMonth.map {
            ListeningHistory.calendarDays(in: $0, calendar: calendar).compactMap { day in
                day.map { ListeningHistory.key($0, calendar: calendar) }
            }
        } ?? [])
        let excluded = ReviewExclusions.decode(request.exclusions)
        do {
            let result: ListeningReviewData.SummaryTotals
            if modelContext.hasChanges {
                // 待保存的记录只在当前 context 中可见，不能用后台旧快照替代。
                let input = try ListeningReviewData.monthlySources(in: modelContext, excluding: excluded, includeHistory: annual)
                result = try await ListeningReviewData.monthlyOverview(sources: input, days: days, excluding: [],
                                                                       includeHistory: annual, comparisonDays: previousDays)
            } else {
                let container = modelContext.container
                let work = Task.detached(priority: .userInitiated) {
                    let context = ModelContext(container)
                    context.autosaveEnabled = false
                    let input = try ListeningReviewData.monthlySources(in: context, excluding: excluded, includeHistory: annual)
                    return try await ListeningReviewData.monthlyOverview(sources: input, days: days, excluding: [],
                                                                         includeHistory: annual, comparisonDays: previousDays)
                }
                result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            }
            guard !Task.isCancelled else { return }
            let month = Month(seconds: result.totals.values.reduce(0, +), daily: result.totals,
                              longestSeconds: result.totals.values.max() ?? 0)
            let listenedIDs = Set(result.works.compactMap { id, seconds in
                request.thresholds.hasListenedToWork(seconds: seconds) ? id : nil
            })
            let media = try await prepareRankings(result, periodSeconds: month.seconds,
                                                  month: request.month, excluded: excluded, listenedIDs: listenedIDs)
            try Task.checkCancellation()
            guard selectedMonth == request.month else { return }
            let date = request.month
            let grid = calendarGrid(for: date)
            let bars = grid.days.compactMap { day -> Double? in
                guard let day else { return nil }
                let seconds = month.daily[ListeningHistory.key(day)] ?? 0
                return seconds > 0 ? 5 + 39 * seconds / max(1, month.longestSeconds) : 4
            }
            let formatDuration = annual ? Month.minutes : Month.duration
            let change = month.seconds - result.comparisonSeconds
            let comparison = change == 0 ? "持平" : (change > 0 ? "+" : "−") + Month.duration(abs(change))
            prepared = PreparedSummary(date: date, month: month, covers: media.covers, grid: grid,
                                       bars: bars, duration: formatDuration(month.seconds),
                                       comparison: comparison,
                                       average: month.daily.isEmpty ? "—" : formatDuration(month.seconds / Double(max(1, elapsed))),
                                       workRanking: media.works, workCount: listenedIDs.count,
                                       mostDaysForOneWork: result.workDays.values.map(\.count).max() ?? 0,
                                       trackRanking: media.tracks, voiceRanking: media.voices,
                                       voiceCount: media.voiceCount, rankedVoiceCount: media.rankedVoiceCount,
                                       firstVoice: media.firstVoice,
                                       circleRanking: media.circles, rankedCircleCount: media.rankedCircleCount,
                                       periodEndpoints: media.periodEndpoints,
                                       purchasedCircleCount: media.purchasedCircleCount,
                                       firstCircle: media.firstCircle,
                                       characterRanking: media.characters, unheard: media.unheard,
                                       unheardCount: media.unheardCount, monthlyWorks: media.monthlyWorks,
                                       monthlyVoices: media.monthlyVoices)
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private func prepareRankings(_ result: ListeningReviewData.SummaryTotals, periodSeconds: Double,
                                 month: Date, excluded: Set<UUID>, listenedIDs: Set<UUID>) async throws
        -> (covers: [String: CGImage], works: [RankedItem], voices: [RankedItem],
            circles: [RankedItem], characters: [RankedItem], unheard: [RankedItem], unheardCount: Int, tracks: [RankedItem],
            monthlyWorks: [String: RankedItem], monthlyVoices: [String: RankedItem], voiceCount: Int, firstVoice: String?,
            purchasedCircleCount: Int, firstCircle: String?,
            periodEndpoints: (first: PeriodWork?, last: PeriodWork?), rankedVoiceCount: Int, rankedCircleCount: Int) {
        let totals = result.works
        let winners = result.winners
        let workDays = result.workDays
        let tracks = result.tracks
        // 花名册的声优封面来自所有可见关联作品，包含本月没有收听的作品。
        let descriptor = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil })
        let visible = try modelContext.fetch(descriptor)
        let recent = visible.sorted {
            $0.importedAt == $1.importedAt ? $0.id.uuidString < $1.id.uuidString : $0.importedAt > $1.importedAt
        }
        let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(recent), includingPeople: !totals.isEmpty, includingInformation: true)
        try Task.checkCancellation()
        let sources = Dictionary(uniqueKeysWithValues: loaded.sources.map { ($0.id, $0) })
        prepareExportIdentities(recent, sources: sources)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let purchasePeriodKey = ListeningHistory.key(month).prefix(isAnnual ? 4 : 7)
        let purchaseExcluded = ReviewExclusions.decode(purchaseExclusions)
        let todayKey = ListeningHistory.key(.now)
        let purchasedCircles: Set<String> = isAnnual ? Set(loaded.sources.flatMap { source -> [String] in
            guard !purchaseExcluded.contains(source.id),
                  let date = LibraryWorkInfo.purchaseDate(in: source.overview) else { return [] }
            let day = ListeningHistory.key(date, calendar: utc)
            guard day.hasPrefix(purchasePeriodKey), day <= todayKey else { return [] }
            return LibraryWorkInfo.circleNames(in: source.overview)
                .filter { !$0.isEmpty }.map { $0.precomposedStringWithCanonicalMapping }
        }) : []
        let unheard: [Work] = isAnnual ? [] : recent.compactMap { work -> (work: Work, date: Date)? in
            guard !excluded.contains(work.id), !listenedIDs.contains(work.id),
                  let overview = sources[work.id]?.overview,
                  let date = LibraryWorkInfo.purchaseDate(in: overview),
                  ListeningHistory.key(date, calendar: utc).hasPrefix(purchasePeriodKey) else { return nil }
            return (work, date)
        }.sorted {
            $0.date == $1.date ? $0.work.id.uuidString < $1.work.id.uuidString : $0.date > $1.date
        }.map(\.work)
        guard !totals.isEmpty || !unheard.isEmpty else {
            return ([:], [], [], [], [], [], 0, [], [:], [:], 0, nil, purchasedCircles.count, nil, (nil, nil), 0, 0)
        }
        let titles = Dictionary(uniqueKeysWithValues: recent.filter { totals[$0.id] != nil }.map { work in
            (work.id, work.presentedTitle(showCode: showWorkCodes, fallback: sources[work.id]?.overview.importFallbackTitle ?? ""))
        })
        let bestWorks = totals.sorted {
            $0.value == $1.value ? $0.key.uuidString < $1.key.uuidString : $0.value > $1.value
        }.prefix(5)
        let voiceNames = totals.keys.reduce(into: [UUID: [String]]()) { names, id in
            guard let source = sources[id] else { return }
            names[id] = Array(Set((loaded.information[source.id]?.names(for: .actors) ?? [])
                .map { $0.precomposedStringWithCanonicalMapping })).sorted()
        }
        var firstListeningDayByVoice: [String: String] = [:]
        for (workID, names) in voiceNames {
            guard let firstDay = workDays[workID]?.min() else { continue }
            for name in names where !name.isEmpty {
                firstListeningDayByVoice[name] = min(firstListeningDayByVoice[name] ?? firstDay, firstDay)
            }
        }
        let firstVoice = firstListeningDayByVoice.min {
            $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
        }?.key
        let rankedVoices = rankVoices(voiceNames, seconds: totals, days: workDays)
        let bestVoices = rankedVoices.prefix(5)
        let monthlyWorkLeaders = result.monthlyWorks.compactMapValues { works in
            works.min {
                $0.value.seconds == $1.value.seconds ? $0.key.uuidString < $1.key.uuidString : $0.value.seconds > $1.value.seconds
            }
        }
        let monthlyVoiceLeaders = result.monthlyWorks.compactMapValues { works in
            rankVoices(voiceNames, seconds: works.mapValues(\.seconds), days: works.mapValues(\.days)).first
        }
        var circles: [String: (name: String, seconds: Double)] = [:]
        var firstListeningDayByCircle: [String: String] = [:]
        for (id, seconds) in totals {
            guard let source = sources[id] else { continue }
            let firstDay = workDays[id]?.min()
            var seen = Set<String>()
            for name in LibraryWorkInfo.circleNames(in: source.overview) {
                let key = name.precomposedStringWithCanonicalMapping
                if seen.insert(key).inserted {
                    circles[key, default: (name, 0)].seconds += seconds
                    if let firstDay, !key.isEmpty {
                        firstListeningDayByCircle[key] = min(firstListeningDayByCircle[key] ?? firstDay, firstDay)
                    }
                }
            }
        }
        let firstCircle = firstListeningDayByCircle.min {
            $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
        }?.key
        let bestCircles = circles.sorted {
            $0.value.seconds == $1.value.seconds ? $0.key < $1.key : $0.value.seconds > $1.value.seconds
        }.prefix(5)
        let profiles = totals.isEmpty ? [] : try modelContext.fetch(FetchDescriptor<PickProfile>())
        let people = PickProfileStore.entries(automatic: loaded.automatic, sources: loaded.sources, profiles: profiles)
        let bestCharacters = people.compactMap { person -> (person: PickEntry, seconds: Double, days: Int, firstDay: String?)? in
            let ids = Set(person.leadingWorkIDs)
            let seconds = ids.reduce(0.0) { $0 + (totals[$1] ?? 0) }
            guard seconds > 0 else { return nil }
            let dates = ids.reduce(into: Set<String>()) { $0.formUnion(workDays[$1] ?? []) }
            return (person, seconds, dates.count, ids.compactMap { result.firstWorkDays[$0] }.min())
        }.sorted {
            $0.seconds == $1.seconds ? $0.person.id < $1.person.id : $0.seconds > $1.seconds
        }.prefix(7)
        let preferences = CategoryCoverPreferences.read(UserDefaults.standard.string(forKey: CategoryCoverPreferences.key) ?? "")
        let voiceKeys = Set(bestVoices.map(\.key)).union(monthlyVoiceLeaders.values.map(\.key))
        var defaultCovers: [String: UUID] = [:]
        var chosenCovers: [String: UUID] = [:]
        for work in recent {
            try Task.checkCancellation()
            guard let source = sources[work.id], source.overview.cover != nil else { continue }
            for name in (loaded.information[source.id]?.names(for: .actors) ?? []) {
                let key = name.precomposedStringWithCanonicalMapping
                guard voiceKeys.contains(key) else { continue }
                if defaultCovers[key] == nil { defaultCovers[key] = source.id }
                if preferences[CategoryCoverPreferences.identity(.actors, name)] == source.id {
                    chosenCovers[key] = source.id
                }
            }
        }
        let voiceCoverIDs = defaultCovers.merging(chosenCovers) { _, chosen in chosen }
        let circleKeys = Set(bestCircles.map(\.key))
        var circleCoverIDs: [String: UUID] = [:]
        for work in recent {
            guard let source = sources[work.id], source.overview.cover != nil else { continue }
            for name in LibraryWorkInfo.circleNames(in: source.overview) {
                let key = name.precomposedStringWithCanonicalMapping
                guard circleKeys.contains(key) else { continue }
                if circleCoverIDs[key] == nil || preferences[CategoryCoverPreferences.identity(.circles, name)] == source.id {
                    circleCoverIDs[key] = source.id
                }
            }
        }
        let datedWorks = isAnnual ? workDays.compactMap { id, days -> (id: UUID, first: String, last: String)? in
            guard titles[id] != nil, let first = days.min(), let last = days.max() else { return nil }
            return (id, first, last)
        } : []
        let firstWork = datedWorks.min { ($0.first, $0.id.uuidString) < ($1.first, $1.id.uuidString) }
        let lastWork = datedWorks.max { ($0.last, $0.id.uuidString) < ($1.last, $1.id.uuidString) }
        let displayedUnheard = unheard.prefix(Self.unheardGalleryLimit)
        let unheardArtworkKeys = Set(displayedUnheard.map { $0.id.uuidString })
        let artworkIDs = Set(isAnnual ? [] : Array(winners.values))
            .union(bestWorks.map(\.key)).union(monthlyWorkLeaders.values.map(\.key))
            .union(voiceCoverIDs.values).union(circleCoverIDs.values)
            .union(displayedUnheard.map(\.id)).union(tracks.map(\.workID))
            .union([firstWork?.id, lastWork?.id].compactMap { $0 })
        var artworkURLs = Dictionary(uniqueKeysWithValues: loaded.sources.compactMap { source in
            guard artworkIDs.contains(source.id), let cover = source.overview.cover else { return nil as (String, URL)? }
            return (source.id.uuidString, cover)
        })
        for entry in bestCharacters {
            let person = entry.person
            if let url = person.photoURL ?? (person.silhouette == nil ? person.cover : nil) {
                artworkURLs["character:" + person.id] = url
            }
        }
        var overviewArtworkKeys = Set<String>()
        if isAnnual {
            if let id = bestWorks.first?.key { overviewArtworkKeys.insert(id.uuidString) }
            if let key = bestVoices.first?.key, let id = voiceCoverIDs[key] {
                overviewArtworkKeys.insert(id.uuidString)
            }
            if let key = bestCircles.first?.key, let id = circleCoverIDs[key] {
                overviewArtworkKeys.insert(id.uuidString)
            }
        }
        let endpointArtworkKeys = Set([firstWork?.id, lastWork?.id].compactMap { $0?.uuidString })
        let overviewCovers = overviewArtworkKeys
        let urls = artworkURLs
        let decoder = Task.detached(priority: .utility) {
            var images: [String: CGImage] = [:]
            for (key, url) in urls {
                guard !Task.isCancelled else { break }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
                let needsLargerThumbnail = key.hasPrefix("character:") || unheardArtworkKeys.contains(key)
                    || endpointArtworkKeys.contains(key)
                images[key] = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: needsLargerThumbnail ? 540 : (overviewCovers.contains(key) ? 420 : 160)
                ] as CFDictionary)
            }
            return images
        }
        let thumbnails = await withTaskCancellationHandler { await decoder.value } onCancel: { decoder.cancel() }
        try Task.checkCancellation()
        let workRanking = bestWorks.map { entry in
            RankedItem(id: entry.key.uuidString, name: titles[entry.key] ?? "作品", minutes: rankingMinutes(entry.value),
                       cover: thumbnails[entry.key.uuidString])
        }
        let voiceRanking = bestVoices.map { entry in
            let cover = voiceCoverIDs[entry.key].flatMap { thumbnails[$0.uuidString] }
            let detail: String?
            if periodSeconds > 0 {
                let ratio = min(1, entry.value.seconds / periodSeconds)
                let share = ratio.formatted(.percent.precision(.fractionLength(0...1)))
                detail = "占\(periodPrefix) \(share) · 收听 \(entry.value.days.count) 天"
            } else {
                detail = nil
            }
            return RankedItem(id: entry.key, name: entry.key, minutes: rankingMinutes(entry.value.seconds),
                              cover: cover, listeningDetail: detail)
        }
        let maxCircleSeconds = bestCircles.first?.value.seconds ?? 1
        let circleRanking = bestCircles.map { entry in
            RankedItem(id: entry.key, name: entry.value.name, minutes: rankingMinutes(entry.value.seconds),
                       cover: circleCoverIDs[entry.key].flatMap { thumbnails[$0.uuidString] },
                       barFraction: entry.value.seconds / maxCircleSeconds)
        }
        let characterRanking = bestCharacters.map { entry in
            let days = "收听 \(entry.days) 天"
            let firstDate = entry.firstDay.flatMap { ListeningHistory.date($0) }
            let detail = firstDate.map {
                let year = calendar.component(.year, from: $0)
                let month = calendar.component(.month, from: $0)
                return "\(year)年\(month)月相识\n\(days)"
            } ?? days
            return RankedItem(id: entry.person.id, name: entry.person.name, minutes: rankingMinutes(entry.seconds),
                       cover: thumbnails["character:" + entry.person.id], listeningDetail: detail,
                       actor: entry.person.leadingActor, silhouette: entry.person.silhouette ?? PickSilhouette.short.rawValue)
        }
        let unheardEntries = displayedUnheard.map { work in
            RankedItem(id: work.id.uuidString,
                       name: work.presentedTitle(showCode: showWorkCodes, fallback: sources[work.id]?.overview.importFallbackTitle ?? ""),
                       minutes: "", cover: thumbnails[work.id.uuidString])
        }
        let trackEntries = tracks.compactMap { entry -> RankedItem? in
            guard let owner = recent.first(where: { $0.id == entry.workID }),
                  let track = WorkVisibility.visibleTracks(in: owner).first(where: { $0.id == entry.trackID }) else { return nil }
            return RankedItem(id: track.id.uuidString, name: track.displayTitle,
                              minutes: isAnnual ? Month.minutes(entry.seconds) : Month.compactDuration(entry.seconds), cover: thumbnails[owner.id.uuidString],
                              listeningDetail: titles[owner.id] ?? owner.presentedTitle(showCode: showWorkCodes, fallback: sources[owner.id]?.overview.importFallbackTitle ?? ""),
                              barFraction: entry.seconds / max(1, tracks.first?.seconds ?? 1), ownerWorkID: owner.id)
        }
        let monthlyWorks = monthlyWorkLeaders.mapValues { entry in
            RankedItem(id: entry.key.uuidString, name: titles[entry.key] ?? "作品",
                       minutes: Month.minutes(entry.value.seconds), cover: thumbnails[entry.key.uuidString])
        }
        let monthlyVoices = monthlyVoiceLeaders.mapValues { entry in
            RankedItem(id: entry.key, name: entry.key, minutes: Month.minutes(entry.value.seconds),
                       cover: voiceCoverIDs[entry.key].flatMap { thumbnails[$0.uuidString] })
        }
        func listeningEndpoint(_ id: UUID?) -> PeriodWork? {
            guard let id, let source = sources[id], let title = titles[id] else { return nil }
            let artwork = RankedItem(id: id.uuidString, name: title, minutes: "", cover: thumbnails[id.uuidString])
            return PeriodWork(artwork: artwork, voices: voiceNames[id] ?? [],
                              circles: LibraryWorkInfo.circleNames(in: source.overview))
        }
        let periodEndpoints = (listeningEndpoint(firstWork?.id), listeningEndpoint(lastWork?.id))
        return (winners.compactMapValues { thumbnails[$0.uuidString] }, workRanking, voiceRanking, circleRanking,
                characterRanking, unheardEntries, unheard.count, trackEntries, monthlyWorks, monthlyVoices,
                Set(listenedIDs.flatMap { voiceNames[$0] ?? [] }).count, firstVoice, purchasedCircles.count, firstCircle, periodEndpoints,
                rankedVoices.filter { !$0.key.isEmpty }.count, circles.keys.filter { !$0.isEmpty }.count)
    }

    private func prepareExportIdentities(_ works: [Work], sources: [UUID: PickSource]) {
        exportIdentities = Dictionary(uniqueKeysWithValues: works.map { work in
            let overview = sources[work.id]?.overview
            let code = overview.flatMap { WorkSalesIdentity.resolve(fields: $0.effectiveFields, platform: work.salesPlatform)?.code }
                ?? WorkSalesIdentityStore.identity(for: work)?.code
            let title = work.presentedTitle(showCode: false, fallback: overview?.importFallbackTitle ?? "")
            return (work.id, MonthlyExportIdentity(title: title, code: code))
        })
    }

    private func workLabel(_ entry: RankedItem, isTrack: Bool = false) -> some View {
        MonthlyWorkLabel(fallback: entry.name,
                         identity: UUID(uuidString: entry.id).flatMap { exportIdentities[$0] },
                         placeholder: isTrack ? "音轨" : "作品", isTrack: isTrack)
    }

    private func rankingMinutes(_ seconds: Double) -> String {
        Month.minutes(seconds)
    }

    private func exportPosters(options: MonthlyExportOptions? = nil) {
        guard let month = selectedMonth, (kind == .purchase ? purchase?.date : prepared?.date) == month, !savingPhoto else { return }
        let exportPrivacyMode = options == nil ? coverPrivacyMode : options?.resolvedCoverMode
        let exportStickerSeed = options == nil ? previewStickerSeed : UUID()
        savingPhoto = true
        Task {
            defer { savingPhoto = false }
            let screenPixels = UIScreen.main.nativeBounds.size
            let pixelWidth = min(screenPixels.width, screenPixels.height)
            let pixelHeight = max(screenPixels.width, screenPixels.height)
            let scale = pixelWidth / posterWidth
            let size = CGSize(width: posterWidth, height: pixelHeight / scale)
            let contentHeight = min(posterHeight, size.height)
            var images: [UIImage] = []
            @MainActor func renderPicks(_ section: ListeningPicksSection) -> UIImage? {
                let renderer = ImageRenderer(content: listeningPicksPoster(date: month, exporting: true, section: section)
                    .frame(width: size.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.appTheme, theme)
                    .environment(\.monthlyExportOptions, options)
                    .environment(\.monthlyCoverPrivacyMode, exportPrivacyMode)
                    .environment(\.monthlyStickerSeed, exportStickerSeed)
                    .environment(\.dynamicTypeSize, typeSize))
                renderer.scale = scale
                return renderer.uiImage
            }
            for item in pages {
                if isAnnual || (item == .overview && kind == .listening) {
                    let content = Group {
                        if isAnnual {
                            annualReportPage(item, date: month, exporting: true)
                        } else {
                            poster(month, exporting: true)
                        }
                    }
                    guard let image = listeningPosterImage(content, size: size, scale: scale, options: options,
                                                           privacyMode: exportPrivacyMode, seed: exportStickerSeed) else {
                        exportFailed = true
                        return
                    }
                    images.append(image)
                    await Task.yield()
                    continue
                }
                let pageContents: [UIImage?]
                if item == .unheard {
                    guard let combined = renderPicks(.combined) else { exportFailed = true; return }
                    if combined.size.height <= size.height {
                        pageContents = [combined]
                    } else {
                        guard let tracks = renderPicks(.tracks), let unheard = renderPicks(.unheard) else {
                            exportFailed = true
                            return
                        }
                        pageContents = [tracks, unheard]
                    }
                } else {
                    pageContents = [nil]
                }
                for picksImage in pageContents {
                    let renderer = ImageRenderer(content: Group {
                        if let picksImage {
                            Image(uiImage: picksImage).resizable()
                                .frame(width: size.width, height: picksImage.size.height)
                        } else {
                            reportPage(item, date: month, exporting: true, height: contentHeight)
                        }
                    }
                        .frame(width: size.width, height: max(contentHeight, picksImage?.size.height ?? 0), alignment: .top)
                        .frame(width: size.width, height: size.height)
                        .background { recordBackdrop(exporting: true) }
                        .background { MonthlySummaryAtmosphere(exporting: true) }
                        .environment(\.appTheme, theme)
                        .environment(\.monthlyExportOptions, options)
                        .environment(\.monthlyCoverPrivacyMode, exportPrivacyMode)
                        .environment(\.monthlyStickerSeed, exportStickerSeed)
                        .environment(\.dynamicTypeSize, typeSize))
                    renderer.proposedSize = ProposedViewSize(size)
                    renderer.scale = scale
                    guard let image = renderer.uiImage else { exportFailed = true; return }
                    images.append(image)
                }
                await Task.yield()
            }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                photoMessage = "请在系统设置中允许 CherryBox 添加照片。"
                return
            }
            let files = images.compactMap { $0.pngData() }
            guard files.count == images.count else { exportFailed = true; return }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for file in files {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: file, options: nil)
                    }
                }
                photoMessage = "已保存 \(files.count) 张图片到相册。"
            } catch {
                photoMessage = "保存失败，请重试。"
            }
        }
    }




}

private extension MonthlyListeningSummary {
    var periodPrefix: String { isAnnual ? "本年" : "本月" }
    var missingListening: String { isAnnual ? "这一年还没有收听记录" : "这个月还没有收听记录" }

    func summaryDateTitle(_ date: Date) -> String {
        let year = calendar.component(.year, from: date).formatted(.number.grouping(.never))
        if isAnnual { return "\(year) 年" }
        return "\(year) 年 \(calendar.component(.month, from: date)) 月"
    }

    func annualDates(start: Date, count: Int) -> [Date] {
        (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func rankVoices(_ names: [UUID: [String]], seconds: [UUID: Double], days: [UUID: Set<String>])
        -> [(key: String, value: (seconds: Double, days: Set<String>))] {
        var voices: [String: (seconds: Double, days: Set<String>)] = [:]
        for id in seconds.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            for name in names[id] ?? [] {
                voices[name, default: (0, [])].seconds += seconds[id] ?? 0
                voices[name, default: (0, [])].days.formUnion(days[id] ?? [])
            }
        }
        return voices.sorted {
            $0.value.seconds == $1.value.seconds ? $0.key < $1.key : $0.value.seconds > $1.value.seconds
        }
    }

    @ViewBuilder private func annualPage(_ page: Page, date: Date, exporting: Bool) -> some View {
        switch page {
        case .works, .voices, .circles, .characters:
            rankingPoster(page, date: date, exporting: exporting, height: 0)
        case .workSeasons:
            VStack(alignment: .leading, spacing: 14) {
                summaryExportMark(exporting: exporting)
                annualInlineHeading("春生夏长", date: date, subtitle: "每月收听最高的作品")
                annualMonthGrid(date: date, entries: prepared?.monthlyWorks ?? [:], spacing: 12) { index, entry in
                    annualWorkPhoto(Self.summaryMonths[index], index: index, entry: entry)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        case .voiceSeasons:
            annualVoiceSeasons("秋收冬藏", entries: prepared?.monthlyVoices ?? [:], date: date, exporting: exporting)
        case .overview:
            VStack(alignment: .leading, spacing: 16) {
                summaryExportMark(exporting: exporting)
                if let prepared { annualOverview(prepared, exporting: exporting) }
            }
            .padding(.horizontal, 20).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .foregroundStyle(theme.palette.primaryText)
        default:
            EmptyView()
        }
    }

    private func annualOverview(_ report: PreparedSummary, exporting: Bool) -> some View {
        let year = calendar.component(.year, from: report.date)
        let encounterColor: PurchaseCardColor = theme == .day ? .apricot : .champagne
        let dialogueColor: PurchaseCardColor = theme == .day ? .leaf : .lilac
        let seconds = report.month.seconds
        let minutes: String? = if !seconds.isFinite || seconds < 0 {
            nil
        } else if seconds > 0 && seconds < 60 {
            "<1"
        } else {
            Int(min(seconds / 60, Double(Int32.max))).formatted()
        }
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top), count: 2)

        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                annualStoryCard(year: year, label: "你一共走过", count: report.workCount)
                annualPurchaseSquare {
                    VStack(spacing: 12) {
                        listeningSummaryCard(verticalPadding: 6, fillsHeight: true, tint: annualPurchaseTint(encounterColor),
                                             decoration: AnyView(annualPurchaseWatermark("sparkles", color: encounterColor))) {
                            annualPurchaseMetric("日夜里相遇", value: report.month.daily.count.formatted(),
                                                 unit: "个", color: encounterColor)
                        }
                        listeningSummaryCard(verticalPadding: 6, fillsHeight: true, tint: annualPurchaseTint(dialogueColor),
                                             decoration: AnyView(annualPurchaseWatermark("quote.bubble", color: dialogueColor))) {
                            annualPurchaseMetric("留给了对白", value: minutes, unit: "分钟", color: dialogueColor)
                        }
                    }
                }
            }

            LazyVGrid(columns: columns, spacing: 16) {
                annualListeningHighlight("年度作品", entry: report.workRanking.first,
                                         icon: "book.closed", color: .rose, exporting: exporting, isWork: true)
                annualListeningHighlight("年度CV", entry: report.voiceRanking.first,
                                         icon: "mic", color: .apricot, exporting: exporting)
                annualListeningHighlight("年度社团", entry: report.circleRanking.first,
                                         icon: "person.2", color: .leaf, exporting: exporting)
                annualListeningHighlight("年度角色", entry: report.characterRanking.first,
                                         icon: "person", color: .mistBlue, exporting: exporting)
            }
        }
        .foregroundStyle(theme == .day ? theme.palette.primaryText : purchaseSecondaryText)
    }

    private func annualListeningHighlight(
        _ title: LocalizedStringKey, entry: RankedItem?, icon: String, color: PurchaseCardColor,
        exporting: Bool, isWork: Bool = false
    ) -> some View {
        let nightPurple = Self.purchaseColor(0x60518D)
        return VStack(spacing: 11) {
            let folderScale: CGFloat = 0.95
            GeometryReader { geometry in
                let width = geometry.size.width * folderScale
                let height = geometry.size.height
                let frontHeight = width * 0.54
                let coverScale: CGFloat = 0.90 * 1.05
                let coverWidth = width * 0.81 * coverScale
                let coverHeight = height * 0.87 * coverScale
                let isDay = theme == .day
                let folderColors = isDay ? [color.day, color.day] : [Self.purchaseColor(0x8773B0), nightPurple]

                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [folderColors[0].opacity(isDay ? 0.83 : 0.60),
                                                      folderColors[1].opacity(isDay ? 0.57 : 0.41)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .background {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(isDay ? theme.palette.surface : folderColors[1])
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                        }
                        .frame(width: width * 0.91, height: height * 0.55)
                        .padding(.bottom, width * 0.05)

                    Group {
                        if let entry {
                            rankingArtwork(entry, icon: icon, width: coverWidth, height: coverHeight)
                        } else {
                            Image(systemName: icon)
                                .font(.title3).foregroundStyle(theme.palette.accent)
                                .frame(width: coverWidth, height: coverHeight)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .modifier(AnnualRotatedCover(angle: -8, width: coverWidth, height: coverHeight))
                    .offset(y: -4)
                    .shadow(color: theme.palette.primaryText.opacity(0.10), radius: 4, y: 2)
                    .frame(width: width, height: height)
                    .accessibilityHidden(true)

                    GlassFolderFrontPanel(
                        tint: LinearGradient(colors: [folderColors[0].opacity(0.38),
                                                     folderColors[1].opacity(0.46)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing),
                        exporting: exporting,
                        baseColor: isDay ? nil : nightPurple
                    )
                    .frame(width: width, height: frontHeight)

                    VStack(alignment: .leading, spacing: 1) {
                        Group {
                            if let entry {
                                if isWork { workLabel(entry) } else { Text(entry.name) }
                            } else {
                                Text("暂无记录")
                            }
                        }
                        .font(annualNameFont)
                        .foregroundStyle(annualNameInk)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(height: 20, alignment: .leading)

                        let duration = entry?.minutes ?? "—"
                        let suffix = " 分钟"
                        let hasUnit = duration.hasSuffix(suffix)
                        let value = hasUnit ? String(duration.dropLast(suffix.count)) : duration
                        (Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
                            .foregroundColor(purchaseNumberInk(color))
                         + annualUnitLabel(Text(hasUnit ? suffix : "")))
                            .lineLimit(1).minimumScaleFactor(0.72)
                            .frame(height: 22, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 18).padding(.trailing, 12).padding(.bottom, 10)
                }
                .frame(width: width, height: height)
                .frame(maxWidth: .infinity)
            }
            .aspectRatio(0.91 / folderScale, contentMode: .fit)

            annualHighlightTitle(title, showsCrown: true)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func annualHighlightTitle(_ title: LocalizedStringKey, showsCrown: Bool = false) -> some View {
        HStack(spacing: 5) {
            if showsCrown {
                Image(systemName: "crown.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme == .day ? Self.purchaseColor(0xFFD451) : Self.purchaseColor(0xFFE0A0))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme == .day ? Self.purchaseColor(0x672339) : .white)
        }
        .lineLimit(1)
        .padding(.horizontal, 13).padding(.vertical, 5)
        .background {
            Capsule().fill(theme == .day ? Self.purchaseColor(0xBC5D7A).opacity(0.22) : Self.purchaseColor(0x60518D))
        }
    }

    private func annualCover(
        _ entry: RankedItem?, icon: String, ratio: CGFloat, contentMode: ContentMode = .fill
    ) -> some View {
        Color.clear.aspectRatio(ratio, contentMode: .fit)
            .overlay {
                GeometryReader { space in
                    if let entry {
                        rankingArtwork(entry, icon: icon, width: space.size.width, height: space.size.height,
                                       contentMode: contentMode)
                    } else {
                        Image(systemName: icon)
                            .font(.title3).foregroundStyle(theme.palette.accent.opacity(0.44))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .background(theme.palette.accent.opacity(0.09))
            .clipped()
            .accessibilityHidden(true)
    }

    private func annualMonthGrid<Tile: View>(
        date: Date, entries: [String: RankedItem], spacing: CGFloat,
        @ViewBuilder tile: @escaping (Int, RankedItem?) -> Tile
    ) -> some View {
        let year = ListeningHistory.key(date).prefix(4)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: 3)
        return LazyVGrid(columns: columns, alignment: .center, spacing: spacing) {
            ForEach(Self.summaryMonths.indices, id: \.self) { index in
                let key = "\(year)-" + String(format: "%02d", index + 1)
                tile(index, entries[key])
            }
        }
    }

    private func annualMonthLabel(_ month: String) -> some View {
        Text(month.uppercased())
            .font(.system(size: 14, weight: .heavy, design: .rounded))
            .foregroundStyle(purchaseNumberInk(.rose))
    }

    private func annualWorkPhoto(_ month: String, index: Int, entry: RankedItem?) -> some View {
        let angles = [-5.0, 4.0, -3.5, 4.5]
        let angle = angles[index % angles.count]
        let edge = theme == .day ? Color.white : Self.purchaseColor(0xD8CCE9)
        return VStack(spacing: 3) {
            annualMonthLabel(month)
            annualCover(entry, icon: "book.closed", ratio: 1)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .padding(3)
                .background(edge, in: RoundedRectangle(cornerRadius: 5))
                .frame(maxWidth: 104)
        }
        .rotationEffect(.degrees(angle))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(entry == nil ? "暂无收听记录" : "当月收听最高的作品")
    }

    private func annualVoiceSeasons(_ title: String, entries: [String: RankedItem], date: Date, exporting: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            summaryExportMark(exporting: exporting)
            annualInlineHeading(title, date: date)
            annualMonthGrid(date: date, entries: entries, spacing: 11) { index, entry in
                monthCalendarTile(Self.summaryMonths[index], entry: entry)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func monthCalendarTile(_ month: String, entry: RankedItem?) -> some View {
        VStack(spacing: 3) {
            annualMonthLabel(month)
            annualCover(entry, icon: "mic", ratio: 1)
                .frame(maxWidth: 104)
                .clipShape(Circle())
            Text(entry?.name ?? "暂无记录")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(annualNameInk)
                .lineLimit(1).minimumScaleFactor(0.74)
            Text(entry?.minutes ?? "—")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(purchaseNumberInk(.rose))
                .lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func listeningPosterImage(
        _ content: some View, size: CGSize, scale: CGFloat, options: MonthlyExportOptions?,
        privacyMode: ArtworkPrivacyMode?, seed: UUID
    ) -> UIImage? {
        let renderer = ImageRenderer(content: content
            .frame(width: size.width)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: size.height, alignment: isAnnual ? .center : .top)
            .background { recordBackdrop(exporting: true) }
            .background { MonthlySummaryAtmosphere(exporting: true) }
            .environment(\.appTheme, theme)
            .environment(\.monthlyExportOptions, options)
            .environment(\.monthlyCoverPrivacyMode, privacyMode)
            .environment(\.monthlyStickerSeed, seed)
            .environment(\.dynamicTypeSize, typeSize))
        renderer.scale = scale
        return renderer.uiImage
    }
}

private extension EnvironmentValues {
    @Entry var monthlyCoverPrivacyMode: ArtworkPrivacyMode? = nil
    @Entry var monthlyStickerSeed: UUID? = nil
}

private struct MonthlyCoverPrivacy: ViewModifier {
    let id: String?
    @Environment(\.monthlyStickerSeed) private var seed
    @Environment(\.monthlyCoverPrivacyMode) private var mode
    @Environment(\.appTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if let id, let mode {
            switch mode {
            case .glass, .strongGlass:
                content
                    .blur(radius: mode == .strongGlass ? 32 : ArtworkPrivacy.backgroundBlurRadius)
                    .overlay { theme.palette.surface.opacity(0.28).allowsHitTesting(false) }
                    .clipped()
            case .mixed:
                content
                    .blur(radius: ArtworkPrivacy.backgroundBlurRadius)
                    .overlay {
                        if let seed {
                            ArtworkPrivacySticker(isDog: stickerIsDog(for: id, seed: seed))
                        }
                    }
            }
        } else {
            content
        }
    }

    private func stickerIsDog(for id: String, seed: UUID) -> Bool {
        var hasher = Hasher()
        hasher.combine(seed)
        hasher.combine(id)
        return hasher.finalize().isMultiple(of: 2)
    }
}

struct MonthlySummaryAtmosphere: View {
    let exporting: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if theme == .night {
                VioletNightBackground()
            } else {
                LinearGradient(colors: [Color(red: 1, green: 0.96, blue: 0.95),
                                        Color(red: 0.99, green: 0.88, blue: 0.93),
                                        Color(red: 0.92, green: 0.87, blue: 0.98)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [theme.palette.accent.opacity(0.15), .clear],
                               center: .init(x: 0.95, y: 0.85), startRadius: 15, endRadius: 330)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 14, paused: reduceMotion || exporting)) { timeline in
                Canvas(rendersAsynchronously: !exporting) { context, size in
                    let time = (reduceMotion || exporting) ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 630)
                    for index in 0..<28 {
                        let seed = Double(index)
                        let phase = (time / 18 + seed * 0.173).truncatingRemainder(dividingBy: 1)
                        let x = size.width * ((seed * 0.381).truncatingRemainder(dividingBy: 1))
                        let y = Double(size.height) * ((seed * 0.273).truncatingRemainder(dividingBy: 1))
                        if theme == .day {
                            var petal = context
                            petal.translateBy(x: x + sin(time * 0.7 + seed) * (reduceMotion ? 0 : 17), y: phase * Double(size.height))
                            petal.rotate(by: .radians(seed + time * 0.36))
                            petal.fill(Path(ellipseIn: CGRect(x: -6, y: -3, width: 12, height: 6)),
                                       with: .color(Color(red: 0.95, green: 0.58, blue: 0.70).opacity(0.54 * sin(phase * .pi))))
                        } else {
                            let pulse = 0.5 + 0.5 * sin(time * (1.35 + seed.truncatingRemainder(dividingBy: 4) * 0.31) + seed * 2.4)
                            let radius = (index.isMultiple(of: 4) ? 5.0 : 2.7) * (0.72 + pulse * 0.40)
                            let center = CGPoint(x: x + sin(time * 0.22 + seed) * 5, y: y)
                            let glow = Path(ellipseIn: CGRect(x: center.x - radius * 2, y: y - radius * 2, width: radius * 4, height: radius * 4))
                            context.fill(glow, with: .radialGradient(
                                Gradient(colors: [Color(red: 0.77, green: 0.70, blue: 1).opacity(pulse * 0.48), .clear]),
                                center: center, startRadius: 0, endRadius: radius * 2))
                            var star = Path()
                            for point in 0..<8 {
                                let angle = Double(point) * .pi / 4 - .pi / 2
                                let length = point.isMultiple(of: 2) ? radius : radius * 0.24
                                let tip = CGPoint(x: center.x + cos(angle) * length, y: y + sin(angle) * length)
                                if point == 0 { star.move(to: tip) } else { star.addLine(to: tip) }
                            }
                            star.closeSubpath()
                            context.fill(star, with: .color(Color(red: 0.93, green: 0.87, blue: 1).opacity(0.17 + pulse * 0.77)))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}


@available(iOS 18, *)
private struct MonthlyMarker: TextAttribute {}

@available(iOS 18, *)
private struct MonthlyMarkerRenderer: TextRenderer {
    let color: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let markerBounds = line.filter { $0[MonthlyMarker.self] != nil }
                .reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
            if !markerBounds.isNull {
                let ink = CGRect(x: markerBounds.minX - 3, y: markerBounds.minY,
                                 width: markerBounds.width + 3, height: markerBounds.height)
                context.fill(Path(roundedRect: ink, cornerRadius: 7), with: .color(color))
            }
            for run in line { context.draw(run) }
        }
    }
}

private struct MonthlyMarkerStyle: ViewModifier {
    let color: Color

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.textRenderer(MonthlyMarkerRenderer(color: color))
        } else {
            content
        }
    }
}

/// 月度总结与关注概览共用的圆头柱条。输入由各自统计事件准备。
struct SummaryDailyBars: View {
    let heights: [Double]
    let label: String
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(heights.indices, id: \.self) { index in
                let height = heights[index]
                Capsule().fill(theme.palette.accent.opacity(height > 4 ? 0.84 : 0.16))
                    .frame(maxWidth: .infinity).frame(height: height)
            }
        }
        .frame(height: 45, alignment: .bottom).accessibilityLabel(label)
    }
}
