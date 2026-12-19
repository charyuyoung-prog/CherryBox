import SwiftUI
import SwiftData
import Charts
import UIKit

struct DLsiteWatchDetailView: View {
    let code: String
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @State private var showingPreferences = false
    @State private var preferenceSection: DLsiteWatchPreferencesSheet.Section = .all
    @State private var preparedRevision = -1
    @State private var work: DLsiteWatchView.WorkItem?
    @State private var samples: [DLsiteWatchPriceSample] = []
    @State private var trendPoints: [DLsiteWatchPriceSample] = []
    @State private var message: String?
    @State private var loaded = false
    @State private var copiedLink = false
    @State private var copiedHistoryLink = false
    @State private var priceLogMessage: String?
    @State private var joinedDays = 1
    @State private var yRange: ClosedRange<Double> = 0...1

    var body: some View {
        ZStack {
            HomeAtmosphere()
            ScrollView {
                if let work {
                    VStack(alignment: .leading, spacing: 16) {
                        introduction(work)
                        VStack(alignment: .leading, spacing: 8) {
                            priceSection(work)
                            Text("收录史低与上次折扣来自 DLwatcher；追踪最低取自成功刷新记录。")
                                .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                                .padding(.horizontal, HomeSectionMetrics.spacing)
                        }
                        preferencesSection(work)
                        if !samples.isEmpty { priceHistory }
                        else if let priceLogMessage { Text(priceLogMessage).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
                        linksSection(work)
                        historyLinksSection(work)
                        if let issue = work.collectionIssue, !issue.isEmpty { Text("资料刷新：" + issue).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
                        if let issue = work.historyIssue, !issue.isEmpty { Text("历史价格：" + issue).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
                    }
                    .padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity).playbackContentPadding()
                } else if loaded {
                    ContentUnavailableView("关注记录暂不可用", systemImage: "doc.text.magnifyingglass", description: Text(message ?? "这部作品可能已移出关注清单。"))
                } else { ProgressView().padding(24) }
            }
        }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .styledNavigationTitle("作品详情")
        .toolbar(.visible, for: .navigationBar).toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button { preferenceSection = .all; showingPreferences = true } label: { PageActionSymbol(symbol: "ellipsis") }.accessibilityLabel("整理标签与心理价位").disabled(work == nil) }
        }
        .sheet(isPresented: $showingPreferences, onDismiss: { if preparedRevision != DLsiteWatchEditing.revision { load() } }) { DLsiteWatchPreferencesSheet(code: code, section: preferenceSection) }
        .task(id: code) { load() }
    }

    private func introduction(_ work: DLsiteWatchView.WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LocalArtwork(url: work.cover).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
            WorkDetailTitle(text: work.title, fontSize: 18).workNamePrivacy()
                .frame(maxWidth: .infinity, alignment: .leading)
            DLsiteWatchMetadataText(creators: work.creators, circle: work.circle, code: work.id, language: work.language)
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                Text("已加入 \(joinedDays) 天").foregroundStyle(theme.palette.accent)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("创建日期").foregroundStyle(theme.palette.secondaryText)
                    Spacer(minLength: 8)
                    Text(work.addedAt.map { date($0) } ?? "未记录")
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("刷新日期").foregroundStyle(theme.palette.secondaryText)
                    Spacer(minLength: 8)
                    Text(work.refreshedAt.map { dateTime($0) } ?? "尚未刷新")
                }
            }.font(.system(size: 14)).monospacedDigit()
        }.padding(HomeSectionMetrics.spacing).appGlass()
    }

    private func priceSection(_ work: DLsiteWatchView.WorkItem) -> some View {
        HomeSection(title: "价格", showsFlowers: false, titleStyle: .headline, accessory: { EmptyView() }) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { currentPrice(work); originalPrice(work) }
                    discountBadge(work.discount, end: work.discountEndsAt)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(changeDescription(work.priceChange)).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                Divider()
                historicalPrices(work)
            }
        }
    }

    private func preferencesSection(_ work: DLsiteWatchView.WorkItem) -> some View {
        let reached = DLsiteWatchCardStatus.reached(price: work.price, originalPrice: work.originalPrice, discount: work.discount, target: work.targetPrice, targetDiscount: work.targetDiscount) ?? false
        return VStack(spacing: 16) {
            HomeSection(title: "价格目标", showsFlowers: false, titleStyle: .headline, accessory: { editButton(.price) }) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(work.targetDiscount == nil ? "心理价位" : "心理折扣").foregroundStyle(theme.palette.secondaryText)
                    Spacer(minLength: 8)
                    Text(work.targetDiscount.map { "\($0)% OFF" } ?? work.targetPrice.map { "¥\($0)" } ?? "未设置")
                        .foregroundStyle(reached ? PickTagColor.mint.ink(for: theme) : theme.palette.secondaryText)
                }.font(.system(size: 14)).monospacedDigit()
            }
            HomeSection(title: "往期活动", showsFlowers: false, titleStyle: .headline, accessory: { editButton(.activity) }) {
                if work.activityTags.isEmpty {
                    Text("尚未添加").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                } else {
                    PickTagLayout(spacing: 6) {
                        ForEach(work.activityTags, id: \.self) { tag in
                            PickTagBadge(tag: PickTag(category: .other, name: tag), usesLibraryColor: false)
                        }
                    }
                }
            }
        }
    }

    private func editButton(_ section: DLsiteWatchPreferencesSheet.Section) -> some View {
        Button { preferenceSection = section; showingPreferences = true } label: {
            RosterToolIcon(symbol: "pencil", subdued: true)
        }.buttonStyle(.plain).frame(height: 20)
            .accessibilityLabel(section == .price ? "编辑价格目标" : "编辑往期活动")
    }

    private func currentPrice(_ work: DLsiteWatchView.WorkItem) -> some View {
        Text(work.price.map { "¥\($0)" } ?? "价格待查询")
            .font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(theme.palette.accent)
            .fixedSize(horizontal: true, vertical: false)
    }
    @ViewBuilder private func originalPrice(_ work: DLsiteWatchView.WorkItem) -> some View {
        if let original = work.originalPrice, let price = work.price, original > price {
            Text("¥\(original)").strikethrough().font(.system(size: 14)).foregroundStyle(theme.palette.secondaryText)
        }
    }
    @ViewBuilder private func discountBadge(_ discount: Int?, end: Date?) -> some View {
        if let discount {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(discount)% OFF").font(.system(size: 14)).foregroundStyle(theme.palette.accent)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(theme.palette.accent.opacity(0.14), in: Capsule()).fixedSize()
                Text(end.map { dateTime($0) + " 截止" } ?? "截止未提供")
                    .font(.system(size: 14)).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }
    private func historicalPrices(_ work: DLsiteWatchView.WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 16) {
                historicalPriceRow("收录史低", price: work.historicalLow, original: work.historicalOriginalPrice)
                historicalPriceRow("追踪最低", price: work.lowestObserved, original: work.lowestObservedOriginalPrice)
                Divider().gridCellColumns(3).gridCellUnsizedAxes(.horizontal)
                historicalPriceRow("上次折扣", price: work.latestDiscountPrice, original: work.latestDiscountOriginalPrice)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("折扣期间").foregroundStyle(theme.palette.secondaryText).fixedSize()
                Spacer(minLength: 8)
                Text(work.latestDiscountStart.map { date($0) + (work.latestDiscountEnd.map { " – " + date($0) } ?? " · 结束日期未提供") } ?? "暂无数据")
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.trailing)
            }
        }.font(.system(size: 14)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
    }
    private func historicalPriceRow(_ title: String, price: Int?, original: Int?) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(theme.palette.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
            Text(price.map { "¥\($0)" } ?? "暂无数据").fontWeight(.medium).gridColumnAlignment(.trailing)
            Text(price.map { discountText(price: $0, original: original) } ?? "—")
                .foregroundStyle(theme.palette.accent).gridColumnAlignment(.trailing)
        }
    }
    private func discountText(price: Int, original: Int?) -> String {
        guard let original else { return "折扣未知" }
        if price == 0 && original == 0 { return "免费" }
        guard original > 0, price <= original else { return "折扣未知" }
        return "\(DLsiteWatchValues.discount(price: price, original: original) ?? 0)% OFF"
    }

    private var priceHistory: some View {
        let years = Set(trendPoints.map { Calendar.current.component(.year, from: $0.date) }).sorted()
        return HomeSection(title: "价格趋势", showsFlowers: false, titleStyle: .headline, accessory: {
            Text("\(samples.count) 天记录").foregroundStyle(theme.palette.secondaryText)
        }) {
            VStack(alignment: .leading, spacing: 8) {
                if years.count > 1 {
                    PickTagLayout(spacing: 12) {
                        ForEach(years, id: \.self) { year in
                            HStack(spacing: 4) {
                                Path { path in
                                    path.move(to: CGPoint(x: 0, y: 5))
                                    path.addLine(to: CGPoint(x: 20, y: 5))
                                }.stroke(theme.palette.accent, style: yearStroke(year, in: years))
                                    .frame(width: 20, height: 10)
                                    .accessibilityHidden(true)
                                Text(String(year)).font(.caption)
                            }
                        }
                    }
                }
                Chart(trendPoints, id: \.date) { point in
                    let year = Calendar.current.component(.year, from: point.date)
                    LineMark(x: .value("日期", point.date), y: .value("日元", point.price),
                             series: .value("年份", year))
                        .interpolationMethod(.stepEnd)
                        .lineStyle(yearStroke(year, in: years))
                        .foregroundStyle(theme.palette.accent)
                    PointMark(x: .value("日期", point.date), y: .value("日元", point.price))
                        .foregroundStyle(theme.palette.accent).symbolSize(24)
                }
                .chartXAxis {
                    AxisMarks(values: chartTicks) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)
                                    .locale(Locale(identifier: "zh_CN")))).font(.caption)
                            }
                        }
                    }
                }
                .chartXScale(range: .plotDimension(padding: 16))
                .chartYScale(domain: yRange)
                .padding(.horizontal, 8).frame(height: 190)
                .accessibilityLabel("按日记录的日元价格趋势")
            }
        }
    }

    private var chartTicks: [Date] {
        let dates = trendPoints.map(\.date)
        guard dates.count > 4 else { return dates }
        let last = dates.count - 1
        return [dates[0], dates[last / 3], dates[last * 2 / 3], dates[last]]
    }

    private func yearStroke(_ year: Int, in years: [Int]) -> StrokeStyle {
        let styles: [[CGFloat]] = [[], [6, 3], [2, 3], [8, 3, 2, 3]]
        let index = years.firstIndex(of: year) ?? 0
        return StrokeStyle(lineWidth: 2, dash: styles[index % styles.count])
    }

    private func linksSection(_ work: DLsiteWatchView.WorkItem) -> some View {
        HomeSection(title: "作品链接", showsFlowers: false, titleStyle: .headline, accessory: { EmptyView() }) {
            if let url = work.productURL {
                VStack(alignment: .leading, spacing: 8) {
                    Text(url.absoluteString).font(.system(size: 14)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    HStack(spacing: 12) {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                RosterToolIcon(symbol: "safari", subdued: true, enlarged: true, hitWidth: 48)
                                Text("浏览器打开")
                            }.frame(maxWidth: .infinity)
                        }
                        Button {
                            UIPasteboard.general.string = url.absoluteString; copiedLink = true
                        } label: {
                            HStack(spacing: 4) {
                                RosterToolIcon(symbol: "doc.on.doc", subdued: true, enlarged: true, hitWidth: 48)
                                Text(copiedLink ? "已复制" : "复制链接")
                            }.frame(maxWidth: .infinity)
                        }
                    }.font(.system(size: 14)).buttonStyle(.plain)
                }
            } else { Text("刷新关注记录后获取链接").font(.system(size: 14)).foregroundStyle(theme.palette.secondaryText) }
        }
    }
    private func historyLinksSection(_ work: DLsiteWatchView.WorkItem) -> some View {
        HomeSection(title: "DLwatcher 链接", showsFlowers: false, titleStyle: .headline, accessory: { EmptyView() }) {
            if let url = DLsiteWatchHistory.productURL(code: work.historyCode ?? work.id) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(url.absoluteString).font(.system(size: 14)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let source = work.historyCode, source != work.id {
                        Text("历史价格采用译本主页面 " + source).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                    }
                    Divider()
                    HStack(spacing: 12) {
                        Link(destination: url) {
                            HStack(spacing: 4) { RosterToolIcon(symbol: "safari", subdued: true, enlarged: true, hitWidth: 48); Text("浏览器打开") }.frame(maxWidth: .infinity)
                        }
                        Button { UIPasteboard.general.string = url.absoluteString; copiedHistoryLink = true } label: {
                            HStack(spacing: 4) { RosterToolIcon(symbol: "doc.on.doc", subdued: true, enlarged: true, hitWidth: 48); Text(copiedHistoryLink ? "已复制" : "复制链接") }.frame(maxWidth: .infinity)
                        }
                    }.font(.system(size: 14)).buttonStyle(.plain)
                }
            }
        }
    }

    private func changeDescription(_ change: Int?) -> String {
        guard let change else { return "暂无可比较的上次有效价格" }
        return change == 0 ? "＝ 较上次刷新持平" : (change > 0 ? "↑ 上涨 " : "↓ 下降 ") + "¥\(abs(change)) · 较上次刷新"
    }
    private func date(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "zh_CN"))) }
    private func dateTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "zh_CN"))) }

    @MainActor private func load() {
        work = nil; samples = []; trendPoints = []; message = nil; priceLogMessage = nil; loaded = false; copiedLink = false; copiedHistoryLink = false
        let selectedCode = code
        let isolated = ModelContext(context.container)
        var request = FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { $0.code == selectedCode }); request.fetchLimit = 1
        do {
            if let record = try isolated.fetch(request).first {
                var item = DLsiteWatchPresentation.item(record)
                var points: [DLsiteWatchPriceSample] = []
                do { points = try record.priceSamples.map { try JSONDecoder().decode([DLsiteWatchPriceSample].self, from: $0) } ?? [] }
                catch { priceLogMessage = "价格记录暂不可读取，其他资料仍可查看。" }
                points = DLsiteWatchPriceSample.compacted(points.filter { $0.price >= 0 })
                if let lowest = item.lowestObserved, let paired = points.first(where: { $0.price == lowest && $0.originalPrice != nil }) { item.lowestObservedOriginalPrice = paired.originalPrice }
                guard !Task.isCancelled else { return }
                if let added = item.addedAt { joinedDays = max(1, (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: added), to: Calendar.current.startOfDay(for: .now)).day ?? 0) + 1) }
                if let low = points.map(\.price).min(), let high = points.map(\.price).max() {
                    let padding = max(1, high == low ? Double(high) * 0.05 : Double(high - low) * 0.1)
                    yRange = max(0, Double(low) - padding)...(Double(high) + padding)
                }
                work = item; samples = points
                trendPoints = DLsiteWatchPriceSample.trendPoints(points)
            }
        } catch { message = "读取记录失败，请返回后重试。" }
        preparedRevision = DLsiteWatchEditing.revision
        loaded = true
    }
}
