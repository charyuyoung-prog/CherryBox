import SwiftUI

/// 关注页专用双列卡片：铺满封面、要素标签、价格对照；详情按需展开。
struct DLsiteWatchCard: View {
    let work: DLsiteWatchView.WorkItem
    var expanded = true
    var minimal = false
    @Environment(\.appTheme) private var theme
    @Environment(LibraryNavigation.self) private var navigation
    @ScaledMetric(relativeTo: .subheadline) private var titleFontSize = 14.0
    @ScaledMetric(relativeTo: .footnote) private var minimalLanguageSize = 13.0
    @ScaledMetric(relativeTo: .footnote) private var minimalLanguageHeight = 36.0

    var body: some View {
        if minimal { minimalCard }
        else { cardContent }
    }

    private var minimalCard: some View {
        Button { navigation.path.append(.dlsiteWatchWork(work.id)) } label: {
            VStack(spacing: 0) {
                LocalArtwork(url: work.cover)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .bottom) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(work.price.map { "¥\($0)" } ?? "待查询")
                                .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 2)
                            Text(work.discount.flatMap { $0 > 0 ? "\($0)% OFF" : nil } ?? "无折扣").font(.caption2).lineLimit(1).fixedSize()
                        }.foregroundStyle(theme.palette.primaryText).padding(.horizontal, 8).padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background {
                                Rectangle().fill(.ultraThinMaterial).opacity(0.12)
                                Rectangle().fill(theme.palette.backgroundBottom.opacity(theme == .day ? 0.34 : 0.50))
                            }
                    }
                HStack(spacing: 4) {
                Text(compactLanguage).font(.system(size: minimalLanguageSize)).lineLimit(1).minimumScaleFactor(0.5).layoutPriority(-1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: minimalLanguageHeight, alignment: .leading)
                lowAndGoalRow.fixedSize()
                }.padding(.horizontal, 8).padding(.bottom, 8)
            }.foregroundStyle(theme.palette.primaryText)
        }.buttonStyle(.plain).contentShape(RoundedRectangle(cornerRadius: 18))
            .homeGlass(radius: 18, showsFlowers: false)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityHint("查看作品详情")
    }
    private var compactLanguage: String {
        (work.language ?? "语言待查").replacingOccurrences(of: "繁体中文", with: "繁中")
            .replacingOccurrences(of: "简体中文", with: "简中")
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { navigation.path.append(.dlsiteWatchWork(work.id)) } label: {
                LocalArtwork(url: work.cover)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .fixedSize(horizontal: false, vertical: true)
            }.buttonStyle(.plain).contentShape(Rectangle()).accessibilityLabel("查看 " + work.id + " 的作品详情")

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    if expanded {
                    Button { navigation.path.append(.dlsiteWatchWork(work.id)) } label: { Text(work.title).workNamePrivacy()
                        .font(.system(size: titleFontSize, weight: .semibold, design: .serif))
                        .lineLimit(2, reservesSpace: true)
                    }.buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 4) {
                            Text([work.creators.isEmpty ? nil : work.creators, work.circle].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                            Text(work.id).font(.caption2.monospaced()).foregroundStyle(theme.palette.secondaryText)
                            if let language = work.language { badge(language) }
                        }
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            currentPrice.fixedSize(horizontal: true, vertical: false)
                            originalPrice.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            currentPrice
                            originalPrice
                        }
                    }
                    .accessibilityElement(children: .combine)

                    Group {
                        if let discount = work.discount, discount > 0 {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    badge("\(discount)% OFF", accented: true).fixedSize()
                                    discountDeadline.fixedSize(horizontal: true, vertical: false)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    badge("\(discount)% OFF", accented: true)
                                    discountDeadline.lineLimit(2)
                                }
                            }
                        } else { Text("无折扣").font(.caption2).foregroundStyle(theme.palette.secondaryText).padding(.vertical, 4) }
                        lowAndGoalRow
                        VStack(spacing: 6) {
                            priceRow("收录史低", symbol: "chart.line.downtrend.xyaxis", value: work.historicalLow)
                            priceRow("追踪最低", symbol: "iphone", value: work.lowestObserved)
                        }
                        .padding(8)
                        .background(theme.palette.surface.opacity(theme == .day ? 0.30 : 0.18),
                                    in: RoundedRectangle(cornerRadius: 12))
                        if let days = work.cardStatus?.joinedDays {
                            Text("已加入 \(days) 天").font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, work.productURL == nil ? 0 : 32)
                                .overlay(alignment: .trailing) {
                                    if let url = work.productURL {
                                        Link(destination: url) {
                                            Image(systemName: "safari").font(.caption)
                                                .foregroundStyle(theme.palette.secondaryText)
                                                .frame(width: 32, height: 32, alignment: .trailing).contentShape(Rectangle())
                                        }.buttonStyle(.plain).accessibilityLabel("浏览器打开作品网页")
                                    }
                                }
                        }
                    }
                }
                .padding(.bottom, 4)

            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.palette.primaryText)
        .homeGlass(radius: 18, showsFlowers: false)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var currentPrice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(work.price.map { "¥\($0)" } ?? "价格待查询")
                .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(theme.palette.accent)
                .lineLimit(1)
            Image(systemName: work.priceChange.map { $0 > 0 ? "arrow.up" : ($0 < 0 ? "arrow.down" : "equal") } ?? "circle.dotted")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(work.priceChange == nil || work.priceChange == 0 ? theme.palette.secondaryText : theme.palette.accent)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((work.price.map { "现价 \($0) 日元，" } ?? "价格待查询，") + priceChangeDescription)
    }

    private var priceChangeDescription: String {
        guard let change = work.priceChange else { return "暂无可比较的上次有效价格" }
        return change == 0 ? "较上次有效采集持平" : "较上次有效采集" + (change > 0 ? "上涨 " : "下降 ") + "\(abs(change)) 日元"
    }

    @ViewBuilder private var originalPrice: some View {
        if let original = work.originalPrice, let price = work.price, original > price {
            Text("¥\(original)").strikethrough().font(.system(.caption, design: .rounded)).monospacedDigit()
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("原价 \(original) 日元")
        }
    }

    private var lowAndGoalRow: some View {
        HStack(spacing: 6) {
            if let low = work.cardStatus?.lowLabel {
                Image(systemName: "chart.line.downtrend.xyaxis").font(.caption2).foregroundStyle(PickTagColor.gold.ink(for: theme))
                    .frame(width: 28, height: 24).background(PickTagColor.gold.ink(for: theme).opacity(0.12), in: Capsule()).accessibilityLabel(low)
            } else {
                Image(systemName: "chart.line.downtrend.xyaxis").font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    .frame(width: 28, height: 24).background(theme.palette.secondaryText.opacity(0.08), in: Capsule())
                    .accessibilityLabel(work.historicalLow == nil ? "史低未收录" : "未达收录史低")
            }
            targetBadge
        }
    }

    @ViewBuilder private var targetBadge: some View {
        if let status = work.cardStatus, let target = status.targetText {
            let color = status.reachedTarget ? Color.red : theme.palette.secondaryText
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                DLsiteGoalHeart(reached: status.reachedTarget).frame(width: 14, height: 14)
            }.font(.caption2).foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 4)
                .background(color.opacity(0.12), in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel((status.reachedTarget ? "已达到心理目标 " : (work.price == nil ? "价格待比较，心理目标 " : "未达到心理目标 ")) + target)
        }
    }

    private var discountDeadline: some View {
        Text(work.discountDeadlineText ?? "截止未提供").font(.caption2).foregroundStyle(theme.palette.secondaryText)
    }

    private func stateBadge(_ title: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) { Image(systemName: symbol).frame(width: 14); Text(title) }.font(.caption2)
            .foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private func badge(_ title: String, accented: Bool = false) -> some View {
        Text(title)
            .font(.caption2)
            .foregroundStyle(accented ? theme.palette.accent : theme.palette.primaryText)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(theme.palette.accent.opacity(accented ? 0.16 : 0.07),
                        in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }

    private func priceRow(_ title: String, symbol: String, value: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: symbol).frame(width: 14, alignment: .center)
                Text(title)
            }
            .foregroundStyle(theme.palette.secondaryText)
            Spacer(minLength: 0)
            Text(value.map { "¥\($0)" } ?? "—").monospacedDigit()
                .fontWeight(.medium).layoutPriority(1)
        }
        .font(.caption2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + (value.map { " \($0) 日元" } ?? "暂不可用"))
    }

}

/// 使用同一系统心形；未达标时以透明折线切口显示破心。
struct DLsiteGoalHeart: View {
    let reached: Bool
    var body: some View {
        Image(systemName: "heart.fill")
            .resizable().scaledToFit()
            .mask {
                if reached { Rectangle() }
                else { DLsiteBrokenHeartMask().fill(style: FillStyle(eoFill: true)) }
            }.accessibilityHidden(true)
    }
}

private struct DLsiteBrokenHeartMask: Shape {
    func path(in rect: CGRect) -> Path {
        var result = Path(rect)
        let points: [(CGFloat, CGFloat)] = [(0.50,-0.1),(0.40,0.28),(0.56,0.48),(0.42,0.70),(0.52,1.1),
                                            (0.65,1.1),(0.55,0.71),(0.69,0.48),(0.53,0.26),(0.63,-0.1)]
        var cut = Path()
        for (index, point) in points.enumerated() {
            let position = CGPoint(x: rect.minX + rect.width * point.0, y: rect.minY + rect.height * point.1)
            if index == 0 { cut.move(to: position) } else { cut.addLine(to: position) }
        }
        cut.closeSubpath(); result.addPath(cut)
        return result
    }
}
