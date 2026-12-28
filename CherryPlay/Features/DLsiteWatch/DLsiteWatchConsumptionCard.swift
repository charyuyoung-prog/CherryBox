import SwiftUI
import SwiftData
import UIKit

/// 题头价值来自已筛选关注展示值；月度支出独立读取购入档案。
struct DLsiteWatchConsumptionCard: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var period: DLsiteWatchView.Period
    @Binding var mode: DLsiteWatchView.OverviewMode
    var totalValue = 0
    var totalCount = 0
    var missingPrices = 0
    var totalChange: Int?
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var unit
    @State private var showingSettings = false
    var body: some View {
        VStack(spacing: adaptive.visual(12)) {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                Text("总价值").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                    .padding(.trailing, 44)
                HStack(alignment: .firstTextBaseline, spacing: adaptive.visual(8)) {
                    Text(totalValue.formatted()).font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.palette.accent).lineLimit(1).minimumScaleFactor(0.6)
                    Text(unit.code).font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    Spacer(minLength: 0)
                    Text("\(totalCount) 部").font(.subheadline)
                }
                if let totalChange {
                    Text(totalChange == 0 ? "＝ 较上次刷新持平" : (totalChange > 0 ? "↑ 上升 ¥" : "↓ 下降 ¥") + "\(abs(totalChange)) · 较上次刷新")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
                if missingPrices > 0 { Text("\(missingPrices) 部暂无价格").font(.caption2).foregroundStyle(theme.palette.secondaryText) }
            }.padding(.horizontal, adaptive.visual(20)).padding(.vertical, adaptive.visual(16)).homeGlass(showsFlowers: false)
                .overlay(alignment: .topTrailing) {
                    Button { showingSettings = true } label: { RosterToolIcon(symbol: "gearshape", subdued: true) }
                        .buttonStyle(.plain).accessibilityLabel("题头与预算设置")
                        .padding(.trailing, adaptive.visual(8)).padding(.top, adaptive.visual(4))
                }
            DLsiteMonthlyBudgetRow(showingSettings: $showingSettings)
        }
    }
}

/// The wishlist and purchase ledger share the same monthly budget and spending.
struct DLsiteMonthlyBudgetRow: View {
    @Binding var showingSettings: Bool
    var showsAverage: Binding<Bool>?
    var showsCompletion: Binding<Bool>?
    var combinesMetrics = false
    @Environment(\.appLayout) private var adaptive
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt) private var works: [Work]
    @AppStorage(ReviewExclusions.purchaseKey) private var excluded = ""
    @AppStorage("dlsiteWatch.showsBudget") private var showsMonthly = true
    @AppStorage("dlsiteWatch.budgetEnabled") private var budgetEnabled = true
    @AppStorage("dlsiteWatch.budgetCarrySince") private var carrySince = 0.0
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var unit
    @Environment(\.scenePhase) private var scene
    @State private var clock = Date()
    @State private var summaries = [PurchaseDaySummary(), PurchaseDaySummary(), PurchaseDaySummary()]
    @State private var offset = 0
    @State private var loaded = false
    @State private var undated = 0
    @State private var failures = 0
    @State private var budget: Decimal?
    @State private var carriedBudget: Decimal = 0
    @State private var monthlySpending: [String: PurchaseDaySummary] = [:]
    @State private var manualSpending: Decimal?
    @State private var showingMonths = false
    @State private var error: String?
    private struct Inputs: Hashable {
        let sources: [HomeGreetingCatalog.Snapshot]
        let excluded: String
        let monthKey: String
    }
    @ScaledMetric(relativeTo: .subheadline) private var budgetRowHeight = 64.0
    @ScaledMetric(relativeTo: .caption) private var budgetLabelSize = 13.0
    @ScaledMetric(relativeTo: .subheadline) private var budgetValueSize = 20.0
    private var selectedDate: Date { ListeningHistory.calendar.date(byAdding: .month, value: -offset, to: clock) ?? clock }
    private var budgetKey: String { DLsiteWatchBudgetValues.key(yearly: false, at: selectedDate, unit: unit.code) }
    private var spending: Decimal? { manualSpending ?? (loaded ? summaries[offset].amount : nil) }
    private var monthTitle: String { selectedDate.formatted(.dateTime.month().locale(Locale(identifier: "zh_CN"))) }
    private var usage: DLsiteWatchBudgetValues.Usage? { DLsiteWatchBudgetValues.usage(spending: spending, budget: budget) }
    var body: some View {
        VStack {
            if showsMonthly {
                VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                    HStack(alignment: .center, spacing: combinesMetrics ? 0 : adaptive.visual(12)) {
                        if let budget, budgetEnabled {
                            Button { showingMonths.toggle() } label: {
                                VStack(spacing: 0) {
                                    ZStack {
                                        Circle().strokeBorder(theme.palette.accent.opacity(0.12), lineWidth: 8)
                                        Circle().trim(from: 0, to: usage?.fraction ?? 0)
                                            .stroke(theme.palette.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                            .rotationEffect(.degrees(-90)).padding(adaptive.visual(4))
                                        VStack(spacing: adaptive.visual(2)) {
                                            Text(monthTitle).font(.system(size: budgetLabelSize)).foregroundStyle(theme.palette.secondaryText)
                                            Text(usage.map { _ in
                                            budget == 0 ? (spending == 0 ? "0%" : "超额") : (NSDecimalNumber(decimal: (spending ?? 0) / budget).doubleValue).formatted(.percent.precision(.fractionLength(0)))
                                            } ?? "—").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                                        }
                                    }.frame(width: budgetRowHeight, height: budgetRowHeight)
                                }.frame(maxWidth: .infinity).padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(16))
                            }.buttonStyle(.plain)
                                .background { if !combinesMetrics { Color.clear.homeGlass(showsFlowers: false) } }
                                .compactOptionPopoverAnchor(isPresented: $showingMonths) { monthOptions }
                                .accessibilityLabel(monthTitle + "预算使用比例，点击切换月份")
                            if combinesMetrics { metricDivider }
                            metric("支出", value: spending)
                                .background { if !combinesMetrics { Color.clear.homeGlass(showsFlowers: false) } }
                            if combinesMetrics { metricDivider }
                            metric((usage?.remaining ?? 0) < 0 ? "超出额度" : "剩余", value: usage.map { abs($0.remaining) }, accent: true)
                                .background { if !combinesMetrics { Color.clear.homeGlass(showsFlowers: false) } }
                        } else {
                            Button { showingMonths.toggle() } label: { metric(monthTitle + "支出", value: spending) }.buttonStyle(.plain).homeGlass(showsFlowers: false)
                                .compactOptionPopoverAnchor(isPresented: $showingMonths) { monthOptions }
                        }
                    }
                    .background {
                        if combinesMetrics, budgetEnabled, budget != nil {
                            Color.clear.homeGlass(showsFlowers: false)
                        }
                    }
                    if budgetEnabled && carriedBudget > 0 {
                        Text("上月结转 " + unit.money(carriedBudget)).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    }
                    if manualSpending != nil { Text("已采用手动支出").font(.caption2).foregroundStyle(theme.palette.secondaryText) }
                    if loaded && (summaries[offset].missingPrices > 0 || undated > 0 || failures > 0) {
                        Text("自动统计：\(summaries[offset].missingPrices) 部缺金额 · \(undated) 部无购入日期 · \(failures) 部读取失败")
                            .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    }
                }
            }
        }
        .task(id: Inputs(sources: works.map(HomeGreetingCatalog.Snapshot.init), excluded: excluded,
                         monthKey: DLsiteWatchBudgetValues.key(yearly: false, at: clock, unit: unit.code))) {
            await prepare(sources: works.map(HomeGreetingCatalog.Snapshot.init), exclusions: excluded)
        }
        .task(id: budgetKey) { readBudget() }
        .onChange(of: carrySince) { readBudget() }
        .onChange(of: scene) { if scene == .active { clock = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in clock = Date() }
        .sheet(isPresented: $showingSettings, onDismiss: { readBudget() }) {
            DLsiteWatchBudgetSettings(showsMonthly: $showsMonthly, showsBudget: $budgetEnabled, carrySince: $carrySince, date: selectedDate, currentDate: clock, unit: unit.code, showsAverage: showsAverage, showsCompletion: showsCompletion)
        }
        .alert("预算读取失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
    }
    private var monthOptions: some View {
        CompactOptionPopover(rowCount: 3) {
            ForEach(0...2, id: \.self) { value in
                CompactOptionRow(title: value == 0 ? "本月" : "前\(value)个月", selected: offset == value) {
                    offset = value; showingMonths = false
                }
            }
        }
    }
    private var metricDivider: some View {
        Rectangle()
            .fill(theme.palette.secondaryText.opacity(0.23))
            .frame(width: 1, height: budgetRowHeight)
            .accessibilityHidden(true)
    }

    private func metric(_ title: String, value: Decimal?, accent: Bool = false) -> some View {
        VStack(spacing: adaptive.visual(4)) {
            Text(value.map { unit.money($0) } ?? "—").font(.system(size: budgetValueSize, weight: .medium, design: .rounded))
                .foregroundStyle(accent ? theme.palette.accent : theme.palette.primaryText)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Text(title).font(.system(size: budgetLabelSize)).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
        }.frame(maxWidth: .infinity).frame(height: budgetRowHeight).padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(16))
    }
    @MainActor private func readBudget() {
        do {
            let isolated = ModelContext(context.container)
            let records = try isolated.fetch(FetchDescriptor<DLsiteWatchBudget>())
            let values = Dictionary(uniqueKeysWithValues: records.map { ($0.key, $0.amount) })
            let start = carrySince > 0 && loaded ? Date(timeIntervalSince1970: carrySince) : nil
            let allocation = DLsiteWatchBudgetValues.allocation(at: selectedDate, enabledSince: start, unit: unit.code,
                                                               values: values, spending: monthlySpending)
            budget = allocation.total
            carriedBudget = allocation.carried
            manualSpending = values["spending|" + budgetKey].flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        } catch { self.error = error.localizedDescription }
    }
    @MainActor private func prepare(sources: [HomeGreetingCatalog.Snapshot], exclusions: String) async {
        let hidden = ReviewExclusions.decode(exclusions)
        let inputs = sources.filter { !hidden.contains($0.id) }
        let result = await HomeGreetingCatalog.shared.load(inputs, includingPeople: false, includingInformation: true)
        let now = clock
        let unitCode = unit.code
        let worker = Task.detached { () -> ([PurchaseDaySummary], Int, [String: PurchaseDaySummary]) in
            let values = result.sources.map {
                PurchaseRecord(id: $0.id, overview: $0.overview, source: $0, preparedInformation: result.information[$0.id])
            }
            let totals = PurchaseStatistics.dailyTotals(values)
            let summaries = (0...2).map { offset in
                let date = ListeningHistory.calendar.date(byAdding: .month, value: -offset, to: now) ?? now
                return PurchaseStatistics.total(totals, during: ListeningHistory.interval(.month, at: date))
            }
            var months: [String: PurchaseDaySummary] = [:]
            for (key, value) in totals {
                guard let day = ListeningHistory.date(key) else { continue }
                let month = DLsiteWatchBudgetValues.key(yearly: false, at: day, unit: unitCode)
                months[month, default: PurchaseDaySummary()].count += value.count
                months[month, default: PurchaseDaySummary()].pricedCount += value.pricedCount
                months[month, default: PurchaseDaySummary()].spending += value.spending
            }
            return (summaries, values.filter { $0.hasPurchase && $0.date == nil }.count, months)
        }
        let values = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        summaries = values.0; undated = values.1; monthlySpending = values.2
        failures = result.unreadableIDs.count; loaded = true
        readBudget()
    }
}
