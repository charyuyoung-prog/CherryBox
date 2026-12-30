import SwiftUI
import Charts
import SwiftData

enum ReviewSection: String, CaseIterable, Identifiable {
    case calendar = "日历", statistics = "统计", overview = "总览", purchaseListening = "More"
    var id: Self { self }
}

struct ReviewScrollView<Content: View>: View {
    let section: ReviewSection
    @ViewBuilder let content: (ScrollViewProxy) -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content(proxy).id("reviewTop")
            }
            .onChange(of: section) { previous, _ in
                guard previous == .purchaseListening else { return }
                withTransaction(reviewCalendarSelectionTransaction()) {
                    proxy.scrollTo("reviewTop", anchor: .top)
                }
            }
        }
    }
}

struct ReviewSectionControls<Option: Hashable & RawRepresentable>: View where Option.RawValue == String {
    @Environment(\.appLayout) private var adaptive
    let options: [Option]
    let section: Option
    var centered = false
    var selectedInk: Color? = nil
    var unselectedInk: Color? = nil
    var selectionFill: Color? = nil
    var underline: Color? = nil
    var compact = false
    let select: (Option) -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(4)) {
            if centered { Spacer(minLength: 0) }
            ForEach(options, id: \.self) { option in
                Button { select(option) } label: {
                    VStack(spacing: adaptive.visual(6)) {
                        Text(option.rawValue)
                            .font(.system(size: compact ? 14 : 18, weight: .semibold))
                            .foregroundStyle(section == option ? (selectedInk ?? theme.palette.primaryText) : (unselectedInk ?? theme.palette.secondaryText))
                            .background {
                                if section == option {
                                    Capsule().fill(selectionFill ?? theme.palette.secondaryText.opacity(0.12))
                                        .padding(.horizontal, adaptive.visual(compact ? -6 : -10)).padding(.vertical, adaptive.visual(-3))
                                }
                            }
                        Capsule().fill(section == option ? (underline ?? theme.palette.accent.opacity(0.45)) : Color.clear)
                            .frame(height: 3)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 44)
                    .padding(.horizontal, adaptive.visual(compact ? 7 : 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == option ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, centered ? 0 : -10)
    }
}

/// 总览的创作者排行以已汇总的前十名为输入，矩形面积与数值成比例。
struct ReviewContributorTreemap: View {
    @Environment(\.appLayout) private var adaptive
    struct Entry: Identifiable {
        let id: String
        let name: String
        let cover: URL?
        let value: Double
        let valueLabel: String
    }

    private struct Tile: Identifiable {
        let entry: Entry
        let rect: CGRect
        var id: String { entry.id }
    }

    let entries: [Entry]
    let kind: DLsiteTimelineTag.Kind
    let metric: String
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedID: String?
    @State private var showsDetails = false

    var body: some View {
        let visible = entries.filter { $0.value.isFinite && $0.value > 0 }
        VStack(alignment: .leading, spacing: adaptive.visual(10)) {
            if visible.isEmpty {
                Text("暂无" + metric + "记录")
                    .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                    .frame(maxWidth: .infinity).padding(.vertical, adaptive.visual(24))
            } else {
                if !typeSize.isAccessibilitySize {
                    GeometryReader { geometry in
                        let bounds = CGRect(origin: .zero, size: geometry.size)
                        ForEach(tiles(visible[...], in: bounds)) { tile in
                            tileButton(tile)
                        }
                    }
                    .frame(height: adaptive.visual(260))

                    if let selected = visible.first(where: { $0.id == selectedID }) {
                        HStack(spacing: adaptive.visual(8)) {
                            Circle().fill(ink(selected)).frame(width: 8, height: 8)
                            Text(selected.name).font(.subheadline.weight(.medium))
                            Spacer(minLength: 8)
                            Text(selected.valueLabel).font(.subheadline.monospacedDigit())
                        }
                        .foregroundStyle(theme.palette.primaryText)
                    }

                    Button {
                        showsDetails.toggle()
                    } label: {
                        HStack(spacing: adaptive.visual(6)) {
                            Text(showsDetails ? "收起详细排行" : "详细排行")
                            Image(systemName: showsDetails ? "chevron.up" : "chevron.down")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if showsDetails || typeSize.isAccessibilitySize {
                    detailRows(visible)
                }
            }
        }
    }

    private func ink(_ entry: Entry) -> Color {
        DLsiteTimelineTag(kind: kind, value: entry.name).ink(for: theme)
    }

    private func tileButton(_ tile: Tile) -> some View {
        let entry = tile.entry
        let gap = min(3, tile.rect.width / 8, tile.rect.height / 8)
        let rect = tile.rect.insetBy(dx: gap, dy: gap)
        let padding: CGFloat = 8
        let artworkSize = min(48, rect.width - padding * 2, rect.height - padding * 2)
        let showsName = rect.width >= 56 && rect.height >= 34
        let showsArtwork = artworkSize >= 28 && (!showsName || rect.height >= artworkSize + 38)
        let color = ink(entry)
        return Button {
            selectedID = selectedID == entry.id ? nil : entry.id
        } label: {
            VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                if showsArtwork {
                    LocalArtwork(url: entry.cover, maximumPixels: 144)
                        .frame(width: artworkSize, height: artworkSize)
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                }
                if showsName {
                    Text(entry.name).font(.caption.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if rect.height >= (showsArtwork ? artworkSize + 56 : 52) {
                        Text(entry.valueLabel).font(.caption2.monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
            .padding(padding)
            .frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .foregroundStyle(theme.palette.primaryText)
            .background(color.opacity(theme == .day ? 0.24 : 0.32), in: RoundedRectangle(cornerRadius: adaptive.visual(12)))
            .overlay {
                if selectedID == entry.id {
                    RoundedRectangle(cornerRadius: adaptive.visual(12)).strokeBorder(color, lineWidth: adaptive.stroke(2))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
            .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.name)
        .accessibilityValue(entry.valueLabel)
        .accessibilityAddTraits(selectedID == entry.id ? .isSelected : [])
        .position(x: rect.midX, y: rect.midY)
    }

    private func detailRows(_ entries: [Entry]) -> some View {
        let peak = entries.map(\.value).max() ?? 1
        return VStack(spacing: adaptive.visual(12)) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let color = ink(entry)
                HStack(spacing: adaptive.visual(10)) {
                    HomeRankNumber(position: index + 1)
                    LocalArtwork(url: entry.cover, maximumPixels: 144)
                        .frame(width: adaptive.visual(48), height: adaptive.visual(48))
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                    VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.name).font(.subheadline.weight(.medium))
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            Spacer(minLength: 4)
                            Text(entry.valueLabel).font(.caption.monospacedDigit())
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                        GeometryReader { geometry in
                            Capsule().fill(color.opacity(0.12))
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(color.opacity(0.7))
                                        .frame(width: geometry.size.width * (entry.value / peak))
                                }
                                .clipShape(Capsule())
                        }
                        .frame(height: typeSize.isAccessibilitySize ? 24 : nil)
                    }
                    .frame(height: typeSize.isAccessibilitySize ? nil : 48)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // 按累计数值尽量均衡分组，再沿较长的一边切分，保留每个矩形的实际面积比例。
    private func tiles(_ entries: ArraySlice<Entry>, in rect: CGRect) -> [Tile] {
        guard let first = entries.first else { return [] }
        guard entries.count > 1 else { return [Tile(entry: first, rect: rect)] }

        let peak = first.value
        let total = entries.reduce(0.0) { $0 + $1.value / peak }
        var leadingWeight = 0.0
        var split = entries.startIndex
        var closest = Double.infinity
        var running = 0.0
        for index in entries.indices.dropLast() {
            running += entries[index].value / peak
            let difference = abs(total / 2 - running)
            if difference < closest {
                closest = difference
                leadingWeight = running
                split = entries.index(after: index)
            }
        }
        let fraction = min(1, max(0, leadingWeight / total))
        let leading: CGRect
        let trailing: CGRect
        if rect.width >= rect.height {
            let width = rect.width * fraction
            leading = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
            trailing = CGRect(x: rect.minX + width, y: rect.minY, width: rect.width - width, height: rect.height)
        } else {
            let height = rect.height * fraction
            leading = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height)
            trailing = CGRect(x: rect.minX, y: rect.minY + height, width: rect.width, height: rect.height - height)
        }
        return tiles(entries[..<split], in: leading) + tiles(entries[split...], in: trailing)
    }
}

struct ReviewHeatmapDateHeader: View {
    @Binding var start: Date
    @Binding var end: Date
    let goToToday: () -> Void
    @Environment(\.appTheme) private var theme
    @State private var showingRange = false

    private var title: String {
        let calendar = ListeningHistory.calendar
        let sameYear = calendar.isDate(start, equalTo: end, toGranularity: .year)
        return reviewNumericDate(start, includesYear: true) + " — "
            + reviewNumericDate(end, includesYear: !sameYear)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { showingRange = true } label: {
                HStack(spacing: 5) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("选择热力图日期范围，\(title)")
            Spacer(minLength: 0)
            Button {
                let calendar = ListeningHistory.calendar
                let today = Date()
                end = today
                start = calendar.date(byAdding: .month, value: -6, to: today) ?? today
                goToToday()
            } label: {
                Text("当前").font(.caption.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(theme.palette.accent.opacity(0.12), in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingRange) {
            LibraryNavigationStack {
                Form {
                    DatePicker("开始日期", selection: $start, in: ...end, displayedComponents: .date)
                    DatePicker("结束日期", selection: $end, in: start...Date(), displayedComponents: .date)
                }
                .environment(\.calendar, ListeningHistory.calendar)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .scrollContentBackground(.hidden).background { HomeAtmosphere() }
                .styledNavigationTitle("热力图范围")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("近半年") {
                            end = Date()
                            start = ListeningHistory.calendar.date(byAdding: .month, value: -6, to: end) ?? end
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { showingRange = false } }
                }
            }.presentationDetents([.medium, .large])
        }
    }
}

func reviewNumericDate(_ date: Date, includesYear: Bool = false) -> String {
    let calendar = ListeningHistory.calendar
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    let monthDay = "\(parts.month ?? 0).\(parts.day ?? 0)"
    return includesYear ? "\(parts.year ?? 0)." + monthDay : monthDay
}

/// 刻度和柱子共用日期下标，月视图只标首尾及四个中间日期。
func reviewDateAxis(dates: [Date], monthly: Bool, color: Color) -> some AxisContent {
    let positions = dates.count > 7 && !monthly
        ? (0..<6).map { (Double($0) * Double(dates.count - 1) / 5).rounded() }
        : dates.indices.map { Double($0) }
    return AxisMarks(preset: .aligned, values: positions) { value in
        AxisValueLabel(centered: false, anchor: .center, collisionResolution: .greedy, offsetsMarks: false) {
            if let position = value.as(Double.self), dates.indices.contains(Int(position)) {
                let number = ListeningHistory.calendar.component(monthly ? .month : .day, from: dates[Int(position)])
                Text(String(number)).font(.caption2).foregroundStyle(color)
            }
        }
    }
}

/// 统计图使用所选自然周、自然月或全年，保留未来日期的位置但不绘制数据。
func reviewTrendDates(_ period: ReviewPeriod, at date: Date) -> [Date] {
    let calendar = ListeningHistory.calendar
    guard let interval = ListeningHistory.interval(period, at: date) else { return [] }
    let component: Calendar.Component = period == .year ? .month : .day
    let count = period == .year ? 12 : (calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0)
    return (0..<count).compactMap { calendar.date(byAdding: component, value: $0, to: interval.start) }
}

/// 日期、周期快切与回到当前，收听和消费统计完全共用。
struct ReviewTrendHeader: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var date: Date
    @Binding var period: ReviewPeriod
    @Binding var showingDate: Bool
    var purchaseMetric: Binding<PurchaseTrendMetric>? = nil
    @Environment(\.appTheme) private var theme

    private var title: String {
        let calendar = ListeningHistory.calendar
        switch period {
        case .year: return "\(calendar.component(.year, from: date))年"
        case .month: return "\(calendar.component(.year, from: date))年\(calendar.component(.month, from: date))月"
        default: return "\(calendar.component(.yearForWeekOfYear, from: date))年第\(calendar.component(.weekOfYear, from: date))周"
        }
    }

    var body: some View {
        HStack(spacing: adaptive.visual(8)) {
            Button { showingDate = true } label: {
                HStack(spacing: adaptive.visual(5)) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(theme.palette.primaryText)
                .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择统计日期，\(title)")
            Spacer(minLength: 0)
            Button {
                period = period == .week ? .month : period == .month ? .year : .week
            } label: { actionLabel(period.title) }
                .accessibilityLabel("切换统计周期，当前\(period.title)")
            if let purchaseMetric {
                Button {
                    purchaseMetric.wrappedValue = purchaseMetric.wrappedValue == .spending ? .count : .spending
                } label: { actionLabel(purchaseMetric.wrappedValue.rawValue) }
                    .accessibilityLabel("切换消费统计依据，当前\(purchaseMetric.wrappedValue.rawValue)")
            }
            Button { date = Date() } label: { actionLabel("当前") }
                .accessibilityLabel("回到当前\(period.title)")
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium))
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, adaptive.visual(12)).padding(.vertical, adaptive.visual(6))
            .background(theme.palette.accent.opacity(0.12), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// 与月度及年度总结共用居中弹窗；选定后才应用到图表。
struct ReviewTrendDatePicker: View {
    @Binding var date: Date
    let period: ReviewPeriod
    let dismiss: () -> Void
    @State private var draft: Date
    @Environment(\.appTheme) private var theme
    private var calendar: Calendar { ListeningHistory.calendar }
    private var currentYear: Int { calendar.component(.year, from: Date()) }
    private var year: Int { calendar.component(.year, from: draft) }
    private var month: Int { calendar.component(.month, from: draft) }

    init(date: Binding<Date>, period: ReviewPeriod, dismiss: @escaping () -> Void) {
        _date = date
        self.period = period
        self.dismiss = dismiss
        _draft = State(initialValue: min(date.wrappedValue, Date()))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(theme == .day ? 0.20 : 0.42)
                .ignoresSafeArea().onTapGesture(perform: dismiss).accessibilityHidden(true)
            SummaryDatePickerPanel(title: "选择统计日期", dismissLabel: "取消日期选择", applyLabel: "应用日期",
                                   dismiss: dismiss, apply: { date = draft; dismiss() }) {
                Group {
                    if period == .week {
                        DatePicker("选择一周中的日期", selection: $draft, in: ...Date(), displayedComponents: .date)
                            .datePickerStyle(.wheel).labelsHidden()
                    } else {
                        HStack(spacing: 0) {
                            Picker("年份", selection: Binding(get: { year }, set: { change(year: $0, month: month) })) {
                                ForEach(min(1900, year)...currentYear, id: \.self) { Text(String($0) + " 年").tag($0) }
                            }
                            if period == .month {
                                Picker("月份", selection: Binding(get: { month }, set: { change(year: year, month: $0) })) {
                                    ForEach(1...(year == currentYear ? calendar.component(.month, from: Date()) : 12), id: \.self) { Text("\($0) 月").tag($0) }
                                }
                            }
                        }.pickerStyle(.wheel)
                    }
                }
                .environment(\.calendar, calendar)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .frame(height: 135).clipped()
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, dismiss)
        }
    }

    private func change(year: Int, month: Int) {
        let month = min(month, year == currentYear ? calendar.component(.month, from: Date()) : 12)
        draft = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? draft
    }
}

/// 周图的七个等宽轨道使用本周最大值作为统一比例，填充从底部增长。
struct ReviewWeekDistribution: View {
    @Environment(\.appLayout) private var adaptive
    struct Entry: Identifiable {
        let date: Date
        let value: Double
        let label: String
        let accessibilityValue: String
        var id: Date { date }
    }

    let entries: [Entry]
    let selectedDate: Date
    @Environment(\.appTheme) private var theme

    var body: some View {
        let peak = entries.map(\.value).max() ?? 0
        HStack(spacing: adaptive.visual(6)) {
            ForEach(entries) { entry in
                let selected = ListeningHistory.calendar.isDate(entry.date, inSameDayAs: selectedDate)
                let hasValue = entry.value > 0 && peak > 0
                let fraction = hasValue ? min(1, entry.value / peak) : 0
                VStack(spacing: adaptive.visual(8)) {
                    Text(entry.label)
                        .font(.caption2.weight(selected ? .semibold : .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .foregroundStyle(selected && hasValue ? theme.palette.accent : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity)
                    GeometryReader { geometry in
                        let fillHeight = min(geometry.size.height, max(4, geometry.size.height * fraction))
                        Capsule()
                            .fill(theme.palette.accent.opacity(0.10))
                            .overlay(alignment: .bottom) {
                                if hasValue {
                                    Rectangle()
                                        .fill(selected ? theme.palette.accent : theme.palette.accent.opacity(0.45))
                                        .frame(height: fillHeight)
                                }
                            }
                            .clipShape(Capsule())
                    }.frame(height: adaptive.visual(122))
                    Text(weekday(entry.date))
                        .font(.caption.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? theme.palette.primaryText : theme.palette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entry.date.formatted(date: .complete, time: .omitted))
                .accessibilityValue(entry.accessibilityValue)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func weekday(_ date: Date) -> String {
        let day = ListeningHistory.calendar.component(.weekday, from: date)
        return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][day - 1]
    }
}

/// 月趋势面积、全年十二个月的圆头渐变柱。
@ChartContentBuilder
func reviewTrendMarks(index: Double, value: Double, period: ReviewPeriod, color: Color) -> some ChartContent {
    if period == .month {
        AreaMark(x: .value("日期", index), y: .value("数值", value))
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.06)], startPoint: .top, endPoint: .bottom))
        LineMark(x: .value("日期", index), y: .value("数值", value))
            .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
    } else if period == .year, value > 0 {
        RectangleMark(xStart: .value("日期", index - 0.38), xEnd: .value("日期", index + 0.38),
                      yStart: .value("数值", 0.0), yEnd: .value("数值", value))
            .foregroundStyle(LinearGradient(colors: [color, color.opacity(0.45)], startPoint: .top, endPoint: .bottom))
            .cornerRadius(8)
    }
}

struct ListeningReviewChart: View {
    @Environment(\.appLayout) private var adaptive
    let dates: [Date]
    let totals: [String: Double]
    let monthly: Bool
    @Binding var selectedDate: Date
    @Binding var selectedPeriod: ReviewPeriod
    @Binding var showingDate: Bool
    @Environment(\.appTheme) private var theme

    private struct Point: Identifiable {
        let index: Int
        let date: Date
        let seconds: Double
        var id: Date { date }
    }
    private var points: [Point] {
        let months = monthly ? ListeningStatistics.monthlyTotals(totals) : [:]
        return dates.enumerated().map { index, date in
            Point(index: index, date: date, seconds: monthly
                ? months[String(ListeningHistory.key(date).prefix(7)), default: 0]
                : totals[ListeningHistory.key(date), default: 0])
        }
    }
    var body: some View {
        let points = points
        let peak = points.map(\.seconds).max() ?? 0
        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            ReviewTrendHeader(date: $selectedDate, period: $selectedPeriod, showingDate: $showingDate)
            if selectedPeriod == .week {
                ReviewWeekDistribution(entries: points.map { point in
                    let future = point.date > Date()
                    let seconds = future ? 0 : point.seconds
                    let label = seconds > 0 ? ListeningHistory.reviewDuration(seconds, compact: true) : "—"
                    return .init(date: point.date, value: seconds, label: label,
                                 accessibilityValue: future ? "未来日期" : ListeningHistory.reviewDuration(seconds))
                }, selectedDate: selectedDate)
            } else {
                Chart(points) { point in
                    if point.date <= Date() {
                        reviewTrendMarks(index: Double(point.index), value: point.seconds / 3600,
                                         period: selectedPeriod, color: theme.palette.accent)
                            .accessibilityLabel(point.date.formatted(.dateTime.year().month().day()))
                            .accessibilityValue(ListeningHistory.reviewDuration(point.seconds))
                    }
                }
                .chartXScale(domain: -0.5...(Double(max(1, dates.count)) - 0.5),
                             range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartYScale(domain: 0...(peak > 0 ? max(1.0 / 60, peak / 3600 * 1.15) : 1))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(theme.palette.secondaryText.opacity(0.12))
                        AxisValueLabel {
                            if let hours = value.as(Double.self) {
                                Text(hours < 1 && hours > 0 ? "\((hours * 60).formatted(.number.precision(.fractionLength(0...1))))min" : "\(ReviewNumber.compact(Decimal(hours), fractionDigits: 1))h")
                                    .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    reviewDateAxis(dates: dates, monthly: monthly, color: theme.palette.secondaryText)
                }
                .frame(height: adaptive.visual(170))
            }
        }
        .padding([.horizontal, .bottom], adaptive.visual(HomeSectionMetrics.spacing))
        .padding(.top, adaptive.visual(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeGlass(showsFlowers: false)
    }
}

struct ReviewHeatmapGrid<DayCell: View>: View {
    let start: Date
    let end: Date
    @ViewBuilder let dayCell: (Date, CGFloat) -> DayCell
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 22
    @State private var width: CGFloat = 280
    private let spacing: CGFloat = 3

    private func cellSize(width: CGFloat, columns: Int) -> CGFloat {
        let visibleColumns = CGFloat(max(1, min(28, columns)))
        let fitting = min(18, max(1, (width - (visibleColumns - 1) * spacing) / visibleColumns))
        return columns <= 28 ? fitting : max(9, fitting)
    }

    var body: some View {
        let weeks = ListeningHistory.heatmapWeeks(from: start, through: end)
        GeometryReader { geometry in
            let cell = cellSize(width: geometry.size.width, columns: weeks.count)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    monthAxis(weeks: weeks, columnStride: cell + spacing)
                        .frame(width: max(geometry.size.width, CGFloat(weeks.count) * (cell + spacing) - spacing),
                               height: labelHeight)
                    LazyHStack(alignment: .top, spacing: spacing) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: spacing) {
                                ForEach(week, id: \.self) { date in
                                    if date >= start && date <= end {
                                        dayCell(date, cell)
                                    } else {
                                        Color.clear.frame(width: cell, height: cell).accessibilityHidden(true)
                                    }
                                }
                            }
                            .frame(width: cell)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)
        }
        .frame(height: labelHeight + cellSize(width: width, columns: weeks.count) * 7 + spacing * 6)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func monthAxis(weeks: [[Date]], columnStride: CGFloat) -> some View {
        let calendar = ListeningHistory.calendar
        return Canvas { context, size in
            var nextLabelX = size.width + spacing
            // 从右向左摆放，避免范围开头的残月标签盖住下一个月的月初。
            for (column, week) in weeks.enumerated().reversed() {
                let monthStart = week.first {
                    $0 >= start && $0 <= end && calendar.component(.day, from: $0) == 1
                }
                guard let date = monthStart ?? (column == 0 ? start : nil) else { continue }
                let label = context.resolve(
                    Text("\(calendar.component(.month, from: date))月")
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                )
                let labelWidth = label.measure(in: size).width
                let x = max(0, min(CGFloat(column) * columnStride, size.width - labelWidth))
                guard x + labelWidth + spacing <= nextLabelX else { continue }
                context.draw(label, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                nextLabelX = x
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 按所选日期范围展示每日收听；长范围可横滑，与月历共用固定时长色阶。
struct ListeningReviewHeatmap: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var startingAt: Date
    @Binding var endingAt: Date
    let totals: [String: Double]
    @Environment(\.appTheme) private var theme
    @State private var selectedDay: Date
    @State private var gridRevision = 0

    init(startingAt: Binding<Date>, endingAt: Binding<Date>, totals: [String: Double]) {
        _startingAt = startingAt
        _endingAt = endingAt
        self.totals = totals
        _selectedDay = State(initialValue: endingAt.wrappedValue)
    }

    private func dateLabel(_ date: Date) -> String {
        reviewNumericDate(date, includesYear: true)
    }
    private func heatColor(_ seconds: Double) -> Color {
        let level = ListeningHistory.heatLevel(seconds)
        return level == 0 ? theme.palette.secondaryText.opacity(0.09)
            : theme.palette.accent.opacity([0, 0.16, 0.34, 0.68, 0.95][level])
    }

    var body: some View {
        let end = ListeningHistory.calendar.startOfDay(for: min(endingAt, Date()))
        let start = ListeningHistory.calendar.startOfDay(for: startingAt)
        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            ReviewHeatmapDateHeader(start: $startingAt, end: $endingAt, goToToday: goToToday)
            ReviewHeatmapGrid(start: start, end: end) { date, cell in
                Button { selectedDay = date } label: {
                    RoundedRectangle(cornerRadius: adaptive.visual(2))
                        .fill(heatColor(totals[ListeningHistory.key(date), default: 0]))
                        .overlay {
                            RoundedRectangle(cornerRadius: adaptive.visual(2)).strokeBorder(
                                ListeningHistory.calendar.isDate(date, inSameDayAs: selectedDay)
                                    ? theme.palette.primaryText.opacity(0.7) : .clear,
                                lineWidth: adaptive.stroke(1))
                        }
                        .frame(width: cell, height: cell)
                }.buttonStyle(.plain)
                    .accessibilityLabel(dateLabel(date))
                    .accessibilityValue(ListeningHistory.reviewDuration(totals[ListeningHistory.key(date), default: 0]))
            }
            .id("\(ListeningHistory.key(start))_\(ListeningHistory.key(end))_\(gridRevision)")
            HStack(spacing: adaptive.visual(8)) {
                Text(dateLabel(selectedDay)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Text(ListeningHistory.reviewDuration(totals[ListeningHistory.key(selectedDay), default: 0]))
                    .monospacedDigit()
            }.font(.caption).foregroundStyle(theme.palette.secondaryText)
            HStack(spacing: adaptive.visual(8)) {
                ForEach(0..<5) { level in
                    VStack(spacing: adaptive.visual(5)) {
                        RoundedRectangle(cornerRadius: adaptive.visual(3))
                            .fill(heatColor([0, 1, 1800, 3600, 7200][level])).frame(height: 8)
                        Text(["0min", "<30min", "30min+", "1h+", "2h+"][level])
                            .font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                    }.frame(maxWidth: .infinity)
                }
            }.foregroundStyle(theme.palette.secondaryText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("每格一天，从上至下周一到周日；零、少于30min、30min起、1h起、2h以上，颜色逐渐加深")
        }
        .padding([.horizontal, .bottom], adaptive.visual(HomeSectionMetrics.spacing))
        .padding(.top, adaptive.visual(6))
        .homeGlass(showsFlowers: false)
        .onChange(of: ListeningHistory.key(startingAt) + ListeningHistory.key(endingAt)) { _, _ in selectedDay = endingAt }
    }

    private func goToToday() {
        selectedDay = Date()
        gridRevision += 1
    }
}

func reviewSectionTransitionTransaction() -> Transaction {
    var transaction = Transaction(animation: .easeInOut(duration: 0.22))
    if #available(iOS 18.0, *) {
        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
    }
    return transaction
}

func reviewCalendarSelectionTransaction() -> Transaction {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    if #available(iOS 18.0, *) {
        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
    }
    return transaction
}

/// 点击时才读取对应作品并准备播放队列；收听与消费日历共用已有快速播放流程。
struct ReviewCalendarPlayback<Content: View>: View {
    @ViewBuilder let content: (@escaping (UUID) -> Void) -> Content
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @State private var quickPlayback = RosterQuickPlayback()

    var body: some View {
        content(play)
            .alert("无法播放", isPresented: Binding(
                get: { quickPlayback.error != nil },
                set: { if !$0 { quickPlayback.error = nil } }
            )) {
                Button("好", role: .cancel) { quickPlayback.error = nil }
            } message: {
                Text(quickPlayback.error ?? "")
            }
            .onDisappear { quickPlayback.cancelQuickPlayback() }
    }

    private func play(_ id: UUID) {
        if player.currentTrack?.workID == id && player.isPlaying {
            quickPlayback.cancelQuickPlayback()
            player.togglePlayback()
        } else {
            quickPlayback.startQuickPlayback(id, resumesPlayback: resumesPlayback, player: player, context: context)
        }
    }
}

struct ReviewCalendarWorkRow<Value: View>: View {
    @Environment(\.appLayout) private var adaptive
    let workID: UUID
    let name: String
    let subtitle: String
    let cover: URL?
    let play: (UUID) -> Void
    @ViewBuilder let value: () -> Value
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(12)) {
            NavigationLink(value: LibraryRoute.work(workID)) {
                HStack(spacing: adaptive.visual(12)) {
                    LocalArtwork(url: cover, maximumPixels: 192, hidesPlaceholderWhileLoading: true)
                        .frame(width: adaptive.visual(64), height: adaptive.visual(56))
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                    VStack(alignment: .leading, spacing: adaptive.visual(3)) {
                        Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(theme.palette.primaryText)
                        Text(subtitle).font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                        value().font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            ReviewCalendarPlayButton(workID: workID, name: name, play: play)
        }
    }
}

private struct ReviewCalendarPlayButton: View {
    let workID: UUID
    let name: String
    let play: (UUID) -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme

    var body: some View {
        let playing = player.currentTrack?.workID == workID && player.isPlaying
        Button { play(workID) } label: {
            PlaybackQueueRowActionLabel(symbol: playing ? "pause.fill" : "play.fill", tint: theme.palette.accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暂停收听 \(name)" : "播放 \(name)")
    }
}

struct ReviewCalendarPodium: View {
    @Environment(\.appLayout) private var adaptive
    struct Entry {
        let name: String
        let subtitle: String
        let value: String
        let cover: URL?
        let workID: UUID
        var compactValue: String? = nil
    }

    let entries: [Entry]
    let play: (UUID) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(LibraryNavigation.self) private var navigation
    @Environment(PlaybackStore.self) private var player

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: adaptive.visual(10)), count: 3), spacing: 0) {
            ForEach([2, 1, 3], id: \.self) { position in
                let entry = entries.indices.contains(position - 1) ? entries[position - 1] : nil
                slot(entry, position: position)
            }
        }
    }

    private func slot(_ entry: Entry?, position: Int) -> some View {
        VStack(spacing: adaptive.visual(6)) {
            Group {
                if position == 1 {
                    let gold = theme == .night ? Color(red: 1, green: 0.86, blue: 0.55)
                        : Color(red: 0.94, green: 0.68, blue: 0.09)
                    Image(systemName: "crown.fill").font(.subheadline)
                        .foregroundStyle(gold)
                        .frame(width: 32, height: 24)
                        .background(gold.opacity(0.16), in: Capsule())
                } else {
                    HomeRankNumber(position: position)
                }
            }
            .frame(height: 24)
            Group {
                if let entry {
                    LocalArtwork(url: entry.cover, maximumPixels: 320, hidesPlaceholderWhileLoading: true)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(alignment: .bottom) {
                            SingleLineNumber(full: entry.value, compact: entry.compactValue ?? entry.value,
                                             minimumScale: 1)
                                .font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(theme.palette.primaryText)
                                .padding(.horizontal, adaptive.visual(4)).padding(.vertical, adaptive.visual(5))
                                .frame(maxWidth: .infinity)
                                .background(theme.palette.accent.opacity(0.24))
                                .background(theme.palette.surface.opacity(0.74))
                                .allowsHitTesting(false)
                        }
                        .clipShape(.rect(cornerRadius: adaptive.visual(8)))
                        .collectionWorkPress(open: { navigation.path.append(.work(entry.workID)) },
                                             options: { startPlayback(entry.workID) })
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
            }
            .padding(position == 1 ? 0 : 12)
        }
        .opacity(entry == nil ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(entry == nil)
        .accessibilityLabel(entry.map { "第\(position)名，\($0.name)，\($0.value)" } ?? "")
        .accessibilityHint("轻点查看作品，长按播放")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let entry { navigation.path.append(.work(entry.workID)) } }
        .accessibilityAction(named: "快速播放") { if let entry { startPlayback(entry.workID) } }
        .accessibilitySortPriority(Double(4 - position))
    }

    private func startPlayback(_ id: UUID) {
        guard player.currentTrack?.workID != id || !player.isPlaying else { return }
        play(id)
    }
}

@MainActor @Observable final class ListeningCalendarSelection {
    private(set) var date = Date()
    private(set) var minimumContentHeight: CGFloat = 0
    @ObservationIgnored var viewportHeight: CGFloat = 0
    @ObservationIgnored private var scrollOffset: CGFloat = 0

    func recordScrollOffset(_ offset: CGFloat) {
        scrollOffset = max(0, offset)
        if scrollOffset <= 1, minimumContentHeight > 0 {
            minimumContentHeight = 0
        }
    }

    func select(_ nextDate: Date) {
        guard !ListeningHistory.calendar.isDate(date, inSameDayAs: nextDate) else { return }
        withTransaction(reviewCalendarSelectionTransaction()) {
            // 保证记录变少时仍有足够内容高度容纳当前滚动位置。
            minimumContentHeight = viewportHeight + scrollOffset
            date = nextDate
        }
    }

    func prepareForSectionChange(from section: ReviewSection) {
        if section == .purchaseListening {
            recordScrollOffset(0)
        } else {
            minimumContentHeight = viewportHeight + scrollOffset
        }
    }

}

/// 两种回顾共用月历卡片，只提供每天的数值和色阶。
nonisolated struct ReviewCalendarDayValue: Equatable, Sendable {
    let text: String
    var compactText: String? = nil
    let accessibilityValue: String
    let heatOpacity: Double

    static func listening(_ seconds: Double) -> Self {
        let text: String
        if !seconds.isFinite || seconds <= 0 { text = "0min" }
        else if seconds < 60 { text = "<1min" }
        else if seconds < 3600 { text = "\(Int(seconds / 60))min" }
        else { text = "\((seconds / 3600).formatted(.number.precision(.fractionLength(0...1))))h" }
        return .init(text: text, accessibilityValue: ListeningHistory.reviewDuration(seconds),
                     heatOpacity: [0, 0.16, 0.34, 0.68, 0.95][ListeningHistory.heatLevel(seconds)])
    }
}

struct ReviewCalendarMonthCard: View {
    @Environment(\.appLayout) private var adaptive
    let selection: ListeningCalendarSelection
    let monthlyValue: String
    let monthlyWorks: String?
    var lastListeningDay: Date? = nil
    let value: (Date) -> ReviewCalendarDayValue
    @Environment(\.appTheme) private var theme

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
    private var calendar: Calendar { ListeningHistory.calendar }
    private var month: Date { calendar.dateInterval(of: .month, for: selection.date)?.start ?? selection.date }
    private var monthTitle: String {
        let parts = calendar.dateComponents([.year, .month], from: month)
        return "\(parts.year ?? 0).\(parts.month ?? 0)"
    }
    private var canMoveForward: Bool {
        ListeningHistory.shifted(month, period: .month, by: 1) <= Date()
    }

    var body: some View {
        let today = calendar.startOfDay(for: Date())
        let selectedDay = calendar.startOfDay(for: selection.date)
        let days = ListeningHistory.calendarDays(in: month, calendar: calendar)
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    monthNavigation
                    Spacer(minLength: 8)
                    dateShortcuts
                }
                VStack(alignment: .leading, spacing: 0) {
                    monthNavigation
                    dateShortcuts
                }
            }
            .buttonStyle(.plain)
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                    Text(day).font(.caption).foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).padding(.bottom, 5)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date {
                        DayCell(date: date, value: value(date), selected: date == selectedDay,
                                future: date > today, choose: selection.select).equatable()
                    } else {
                        Color.clear.frame(minHeight: 50).accessibilityHidden(true)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { footerCapsules }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 8) { footerCapsules }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
        }.padding(14).homeGlass(showsFlowers: false)
    }

    private var monthNavigation: some View {
        HStack(spacing: 0) {
            Button { shiftMonth(-1) } label: {
                Image(systemName: "chevron.left").frame(width: adaptive.controlWidth(36), height: AppLayout.interactionHeight).contentShape(Rectangle())
            }.accessibilityLabel("上个月")
            Text(monthTitle).font(.headline).monospacedDigit().fixedSize()
            Button { shiftMonth(1) } label: {
                Image(systemName: "chevron.right").frame(width: adaptive.controlWidth(36), height: AppLayout.interactionHeight).contentShape(Rectangle())
            }.accessibilityLabel("下个月").disabled(!canMoveForward)
        }
    }

    private var dateShortcuts: some View {
        HStack(spacing: adaptive.visual(6)) {
            if let lastListeningDay {
                dateShortcut("最后收听", date: lastListeningDay)
                    .accessibilityHint(lastListeningDay.formatted(date: .complete, time: .omitted))
            }
            dateShortcut("今天", date: .now)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func dateShortcut(_ title: String, date: Date) -> some View {
        Button { selection.select(date) } label: {
            Text(title).font(.caption.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(theme.palette.accent.opacity(0.12), in: Capsule())
                .frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var footerCapsules: some View {
        footerCapsule(monthlyValue)
        if let monthlyWorks { footerCapsule(monthlyWorks) }
    }

    private func footerCapsule(_ text: String) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(theme.palette.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(theme.palette.accent.opacity(0.12), in: Capsule())
    }

    private func shiftMonth(_ offset: Int) {
        selection.select(min(Date(), ListeningHistory.shifted(selection.date, period: .month, by: offset)))
    }

    private struct DayCell: View, Equatable {
        let date: Date
        let value: ReviewCalendarDayValue
        let selected: Bool
        let future: Bool
        let choose: (Date) -> Void
        @Environment(\.appTheme) private var theme

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.date == rhs.date && lhs.selected == rhs.selected && lhs.future == rhs.future
                && lhs.value == rhs.value
        }

        var body: some View {
            let fill = value.heatOpacity == 0 ? theme.palette.secondaryText.opacity(0.07)
                : theme.palette.accent.opacity(value.heatOpacity)
            Button {
                guard !selected else { return }
                choose(date)
            } label: {
                VStack(spacing: 5) {
                    Text("\(ListeningHistory.calendar.component(.day, from: date))")
                        .font(.system(.caption, design: .rounded).weight(selected ? .bold : .medium))
                    SingleLineNumber(full: future ? "—" : value.text,
                                     compact: future ? "—" : (value.compactText ?? value.text), minimumScale: 0.6)
                        .font(.system(size: 9)).monospacedDigit()
                }
                .foregroundStyle(value.heatOpacity >= 0.68 ? (theme == .night ? theme.palette.backgroundBottom : Color.white) : theme.palette.primaryText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(future ? Color.clear : fill, in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? .white.opacity(0.85) : .clear, lineWidth: 2)
                }
                .opacity(future ? 0.3 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).disabled(future)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityValue(future ? "未来日期" : value.accessibilityValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

/// 日历下方的题头、领奖台、播放记录和展开操作保持同一布局。
struct ReviewCalendarDailyRecords: View {
    @Environment(\.appLayout) private var adaptive
    let date: Date
    let records: [ReviewCalendarPodium.Entry]?
    let summary: String
    let emptyMessage: String
    var podiumCount = 3
    @Environment(\.appTheme) private var theme
    @State private var expandedDay: String?

    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            HStack(alignment: .firstTextBaseline, spacing: adaptive.visual(8)) {
                Text("\(ListeningHistory.calendar.component(.month, from: date))月\(ListeningHistory.calendar.component(.day, from: date))日")
                    .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if records != nil {
                    Text(summary).font(.caption).foregroundStyle(theme.palette.secondaryText)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ReviewCalendarPlayback { play in
                VStack(spacing: adaptive.visual(12)) {
                    if let records, !records.isEmpty {
                        let day = ListeningHistory.key(date)
                        let visible = expandedDay == day ? records[...] : records.prefix(10)
                        let topCount = min(podiumCount, visible.count)
                        if topCount > 0 {
                            ReviewCalendarPodium(entries: Array(visible.prefix(topCount)), play: play)
                        }
                        ForEach(Array(visible.dropFirst(topCount).enumerated()), id: \.element.workID) { index, entry in
                            if topCount > 0 || index > 0 { Divider().opacity(0.4) }
                            ReviewCalendarWorkRow(workID: entry.workID, name: entry.name, subtitle: entry.subtitle,
                                                  cover: entry.cover, play: play) {
                                SingleLineNumber(full: entry.value, compact: entry.compactValue ?? entry.value,
                                                 minimumScale: 1)
                            }
                        }
                        if visible.count < records.count {
                            Button {
                                withTransaction(reviewCalendarSelectionTransaction()) { expandedDay = day }
                            } label: {
                                Text("显示全部 \(records.count) 部")
                                    .font(.caption.weight(.medium)).foregroundStyle(theme.palette.accent)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    } else {
                        Text(records == nil ? "汇总收听记录…" : emptyMessage)
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).padding(.vertical, adaptive.visual(16))
                    }
                }
                .padding(adaptive.visual(14)).frame(maxWidth: .infinity).homeGlass(showsFlowers: false)
            }
        }
    }
}

/// 月历直接展示每天的强弱与时长，记录使用已经缓存的每日排行。
struct ListeningReviewCalendar: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    let selection: ListeningCalendarSelection
    let review: ListeningReviewData?
    let calendarRanks: [String: [ListeningReviewData.CalendarRank]]?
    let information: [UUID: LibraryWorkInfo]
    private let workByID: [UUID: Work]

    init(selection: ListeningCalendarSelection, review: ListeningReviewData?,
         calendarRanks: [String: [ListeningReviewData.CalendarRank]]?, works: [Work], information: [UUID: LibraryWorkInfo]) {
        self.selection = selection
        self.review = review
        self.calendarRanks = calendarRanks
        self.information = information
        workByID = works.reduce(into: [:]) { $0[$1.id] = $1 }
    }

    private var totals: [String: Double] { review?.dailyTotals ?? [:] }

    var body: some View {
        let date = selection.date
        let day = ListeningHistory.key(date)
        let total = totals[day, default: 0]
        let records = calendarRanks.map { ranks in
            ranks[day, default: []].compactMap { rank -> ReviewCalendarPodium.Entry? in
                guard let work = workByID[rank.workID] else { return nil }
                let subtitle = information[rank.workID].map { $0.actors.isEmpty ? "未填写CV" : $0.actors } ?? "—"
                return .init(name: work.presentedTitle(showCode: showWorkCodes),
                             subtitle: subtitle,
                             value: ListeningHistory.reviewDuration(rank.seconds),
                             cover: information[rank.workID]?.cover, workID: rank.workID)
            }
        }
        let monthKeys = ListeningHistory.calendarDays(in: date).compactMap { $0 }
            .map { ListeningHistory.key($0) }
        let monthTotals = monthKeys.map { totals[$0, default: 0] }
        let monthlyWorkCount = calendarRanks.map { ranks in
            Set(monthKeys.flatMap { ranks[$0, default: []].map(\.workID) }).count
        }
        let monthlySeconds = monthTotals.reduce(0, +)

        VStack(alignment: .leading, spacing: adaptive.visual(24)) {
            ReviewCalendarMonthCard(selection: selection,
                monthlyValue: review == nil ? "汇总收听记录…" : ListeningHistory.reviewDuration(monthlySeconds),
                monthlyWorks: review == nil ? nil : monthlyWorkCount.map { "\($0) 部" }) { date in
                let seconds = totals[ListeningHistory.key(date), default: 0]
                return ReviewCalendarDayValue.listening(seconds)
            }
            ReviewCalendarDailyRecords(date: date, records: records,
                                       summary: "\(ListeningHistory.reviewDuration(total)) · \(records?.count ?? 0) 部",
                                       emptyMessage: "当天没有收听记录")
        }
    }


}
