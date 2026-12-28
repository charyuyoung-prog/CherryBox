import SwiftUI
import Charts
import SwiftData

/// 金额与购买频率共用日期轴，金额汇总仍由 Decimal 完成。
enum PurchaseTrendMetric: String, CaseIterable, Identifiable {
    case spending = "花费", count = "部数"
    var id: Self { self }
}

struct PurchaseReviewChart: View {
    @Environment(\.appLayout) private var adaptive
    let dates: [Date]
    let totals: [String: PurchaseDaySummary]
    let monthly: Bool
    @Binding var selectedDate: Date
    @Binding var period: ReviewPeriod
    @Binding var metric: PurchaseTrendMetric
    @Binding var showingDate: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit

    private struct Point: Identifiable {
        let index: Int
        let date: Date
        let summary: PurchaseDaySummary
        var id: Date { date }
    }
    private var points: [Point] {
        let months = monthly ? PurchaseStatistics.monthlyTotals(totals) : [:]
        return dates.enumerated().map { index, date in
            Point(index: index, date: date, summary: monthly
                ? months[String(ListeningHistory.key(date).prefix(7)), default: PurchaseDaySummary()]
                : totals[ListeningHistory.key(date), default: PurchaseDaySummary()])
        }
    }
    private func value(_ summary: PurchaseDaySummary) -> Double {
        metric == .count ? Double(summary.count) : NSDecimalNumber(decimal: summary.spending).doubleValue
    }
    var body: some View {
        let points = points
        let peak = points.map { value($0.summary) }.max() ?? 0
        let missing = points.reduce(0) { $0 + $1.summary.missingPrices }
        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            ReviewTrendHeader(date: $selectedDate, period: $period, showingDate: $showingDate,
                              purchaseMetric: $metric)
            if period == .week {
                ReviewWeekDistribution(entries: points.map(weekEntry), selectedDate: selectedDate)
            } else {
                Chart(points) { point in
                    if point.date <= Date(), metric == .count || point.summary.amount != nil {
                        reviewTrendMarks(index: Double(point.index), value: value(point.summary), period: period,
                                         color: theme.palette.accent)
                            .accessibilityLabel(point.date.formatted(date: .complete, time: .omitted))
                            .accessibilityValue(metric == .count ? "\(point.summary.count) 部" : purchaseUnit.money(point.summary.amount))
                    }
                }
                .chartXScale(domain: -0.5...(Double(max(1, dates.count)) - 0.5),
                             range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartYScale(domain: 0...(peak > 0 ? max(1, peak * 1.15) : (metric == .count ? 1 : 1000)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: metric == .count ? .stride(by: max(1, ceil(peak / 3))) : .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(theme.palette.secondaryText.opacity(0.12))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(metric == .count ? "\(ReviewNumber.compact(Decimal(number), fractionDigits: 0))部"
                                     : ReviewNumber.compact(Decimal(number), startingAt: 1_000).lowercased() + purchaseUnit.code)
                                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    reviewDateAxis(dates: dates, monthly: monthly, color: theme.palette.secondaryText)
                }.frame(height: adaptive.visual(170))
            }
            if missing > 0 {
                Text("\(missing) 部未填购入价")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
        .padding([.horizontal, .bottom], adaptive.visual(HomeSectionMetrics.spacing))
        .padding(.top, adaptive.visual(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeGlass(showsFlowers: false)
    }

    private func weekEntry(_ point: Point) -> ReviewWeekDistribution.Entry {
        let summary = point.summary
        if point.date > Date() {
            return .init(date: point.date, value: 0, label: "—", accessibilityValue: "未来日期")
        }
        if summary.count == 0 {
            return .init(date: point.date, value: 0, label: "—", accessibilityValue: "无购入记录")
        }
        if metric == .count {
            return .init(date: point.date, value: Double(summary.count), label: "\(summary.count)部", accessibilityValue: "\(summary.count) 部")
        }
        return .init(date: point.date, value: value(summary), label: purchaseUnit.compactMoney(summary.amount),
                     accessibilityValue: purchaseUnit.money(summary.amount))
    }

}

/// 购买日历和热力图使用同一固定金额色阶，跨月可直接比较。
private func purchaseHeatColor(_ summary: PurchaseDaySummary, theme: AppTheme) -> Color {
    let level = PurchaseStatistics.heatLevel(summary)
    return level == 0 ? theme.palette.secondaryText.opacity(0.08)
        : theme.palette.accent.opacity([0, 0.16, 0.30, 0.48, 0.70, 0.95][level])
}

private struct PurchaseHeatLegend: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    var body: some View {
        let labels = ["无", "有购买"] + ["<1k", "1k+", "3k+", "5k+"].map { purchaseUnit.label($0) }
        HStack(spacing: adaptive.visual(6)) {
            ForEach(0..<6) { level in
                VStack(spacing: adaptive.visual(5)) {
                    RoundedRectangle(cornerRadius: adaptive.visual(3))
                        .fill(purchaseHeatColor(PurchaseDaySummary(count: level == 0 ? 0 : 1, pricedCount: level == 0 ? 0 : 1,
                            spending: [0, 0, 1, 1000, 3000, 5000][level]), theme: theme)).frame(height: 8)
                    Text(labels[level])
                        .font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(maxWidth: .infinity)
            }
        }.foregroundStyle(theme.palette.secondaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("单位为\(purchaseUnit.code)。无购买、有购买但金额为零或未填价、少于一千、一千起、三千起、五千起，颜色逐渐加深")
    }
}

private struct PurchaseDayCaption: View {
    @Environment(\.appLayout) private var adaptive
    let date: Date
    let summary: PurchaseDaySummary
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            HStack {
                Text(reviewNumericDate(date, includesYear: true))
                Spacer(minLength: 8)
                purchaseUnit.amountLine(summary.amount, suffix: " · \(summary.count) 部")
                    .monospacedDigit()
            }.font(.caption)
            if summary.missingPrices > 0 {
                Text("\(summary.missingPrices) 部未填购入价").font(.caption2)
            }
        }.foregroundStyle(theme.palette.secondaryText).accessibilityElement(children: .combine)
    }
}

struct PurchaseReviewHeatmap: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var startingAt: Date
    @Binding var endingAt: Date
    let totals: [String: PurchaseDaySummary]
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @State private var selectedDay: Date
    @State private var gridRevision = 0

    init(startingAt: Binding<Date>, endingAt: Binding<Date>, totals: [String: PurchaseDaySummary]) {
        _startingAt = startingAt
        _endingAt = endingAt
        self.totals = totals
        _selectedDay = State(initialValue: endingAt.wrappedValue)
    }

    private func dateLabel(_ date: Date) -> String {
        reviewNumericDate(date, includesYear: true)
    }
    var body: some View {
        let end = ListeningHistory.calendar.startOfDay(for: min(endingAt, Date()))
        let start = ListeningHistory.calendar.startOfDay(for: startingAt)
        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            ReviewHeatmapDateHeader(start: $startingAt, end: $endingAt) {
                selectedDay = Date()
                gridRevision += 1
            }
            ReviewHeatmapGrid(start: start, end: end) { date, cell in
                let summary = totals[ListeningHistory.key(date), default: PurchaseDaySummary()]
                Button { selectedDay = date } label: {
                    RoundedRectangle(cornerRadius: adaptive.visual(2))
                        .fill(purchaseHeatColor(summary, theme: theme))
                        .overlay {
                            RoundedRectangle(cornerRadius: adaptive.visual(2)).strokeBorder(
                                ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDay)
                                    ? theme.palette.primaryText.opacity(0.7) : .clear,
                                lineWidth: adaptive.stroke(1))
                        }
                        .frame(width: cell, height: cell)
                }.buttonStyle(.plain)
                    .accessibilityLabel(dateLabel(date))
                    .accessibilityValue("\(summary.count) 部，" + purchaseUnit.money(summary.amount))
            }
            .id("\(ListeningHistory.key(start))_\(ListeningHistory.key(end))_\(gridRevision)")
            PurchaseDayCaption(date: selectedDay, summary: totals[ListeningHistory.key(selectedDay), default: PurchaseDaySummary()])
            PurchaseHeatLegend()
            let range = DateInterval(start: start, end: ListeningHistory.calendar.date(byAdding: .day, value: 1, to: end) ?? end)
            let summary = PurchaseStatistics.total(totals, during: range)
            purchaseUnit.amountLine(summary.amount, prefix: "范围内 \(summary.count) 部 · ")
                .font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }
        .padding([.horizontal, .bottom], adaptive.visual(HomeSectionMetrics.spacing))
        .padding(.top, adaptive.visual(6))
        .homeGlass(showsFlowers: false)
        .onChange(of: ListeningHistory.key(startingAt) + ListeningHistory.key(endingAt)) { _, _ in selectedDay = endingAt }
    }
}


/// 与收听日历复用同一个月历和记录视图，只替换金额、部数及消费色阶。
struct PurchaseReviewCalendar: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    let selection: ListeningCalendarSelection
    let totals: [String: PurchaseDaySummary]
    private let recordsByDay: [String: [PurchaseRecord]]
    private let workByID: [UUID: Work]
    @Environment(\.purchaseUnit) private var purchaseUnit

    init(selection: ListeningCalendarSelection, totals: [String: PurchaseDaySummary], records: [PurchaseRecord], works: [Work]) {
        self.selection = selection
        self.totals = totals
        recordsByDay = PurchaseStatistics.records(records, during: nil).reduce(into: [:]) { days, record in
            guard let date = record.date else { return }
            days[ListeningHistory.key(date), default: []].append(record)
        }
        workByID = works.reduce(into: [:]) { $0[$1.id] = $1 }
    }

    var body: some View {
        let date = selection.date
        let day = ListeningHistory.key(date)
        let summary = totals[day, default: PurchaseDaySummary()]
        let purchases = (recordsByDay[day] ?? []).filter {
            guard let work = workByID[$0.id] else { return false }
            return !work.isDeleted && !work.isHidden && work.trashedAt == nil
        }.sorted { left, right in
            switch (left.price, right.price) {
            case let (leftPrice?, rightPrice?) where leftPrice != rightPrice: return leftPrice > rightPrice
            case (.some, nil): return true
            case (nil, .some): return false
            default: return left.id.uuidString < right.id.uuidString
            }
        }
        let records = purchases.compactMap { record -> ReviewCalendarPodium.Entry? in
            guard let work = workByID[record.id] else { return nil }
            return .init(name: work.presentedTitle(showCode: showWorkCodes),
                         subtitle: record.info.actors.isEmpty ? "未填写CV" : record.info.actors,
                         value: amountText(record.price), cover: record.info.cover, workID: record.id,
                         compactValue: amountText(record.price, compact: true))
        }
        let monthDays = ListeningHistory.calendarDays(in: date).compactMap { $0 }
            .map { totals[ListeningHistory.key($0), default: PurchaseDaySummary()] }
        let monthSummary = monthDays.reduce(into: PurchaseDaySummary()) { total, value in
            total.count += value.count
            total.pricedCount += value.pricedCount
            total.spending += value.spending
        }

        VStack(alignment: .leading, spacing: adaptive.visual(24)) {
            ReviewCalendarMonthCard(selection: selection,
                                    monthlyValue: summaryAmount(monthSummary),
                                    monthlyWorks: "\(monthSummary.count) 部") { date in
                let value = totals[ListeningHistory.key(date), default: PurchaseDaySummary()]
                return ReviewCalendarDayValue(text: amountText(value.amount),
                                              compactText: amountText(value.amount, compact: true),
                                              accessibilityValue: "\(summaryAmount(value))，\(value.count) 部",
                                              heatOpacity: [0, 0.16, 0.30, 0.48, 0.70, 0.95][PurchaseStatistics.heatLevel(value)])
            }
            ReviewCalendarDailyRecords(date: date, records: records,
                                       summary: "\(summaryAmount(summary)) · \(records.count) 部",
                                       emptyMessage: "当天没有消费记录",
                                       podiumCount: min(3, purchases.filter { $0.price != nil }.count))
        }
    }

    private func amountText(_ amount: Decimal?, compact: Bool = false) -> String {
        guard let amount else { return "未填价" }
        let number = compact ? ReviewNumber.compact(amount, startingAt: 1_000)
            : amount.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "zh_CN")))
        return number + purchaseUnit.code
    }

    private func summaryAmount(_ summary: PurchaseDaySummary) -> String {
        let amount = amountText(summary.amount)
        return summary.missingPrices > 0 && summary.pricedCount > 0 ? "已填" + amount : amount
    }
}
