import SwiftUI
import Foundation

/// 只汇总当前范围的不同作品；缺价与真实0区分。
nonisolated struct FolderValueSummary: Equatable {
    var total = Decimal.zero
    var pricedCount = 0
    var count = 0
    var missingCount: Int { count - pricedCount }
    var amount: Decimal? { pricedCount > 0 || count == 0 ? total : nil }
    init(prices: [Decimal?]) {
        count = prices.count
        for price in prices { if let price { total += price; pricedCount += 1 } }
    }
}

/// 仅DLsite关注文件夹使用；收集进度当前仅为UI占位，后续由用户定义业务规则。
struct FolderOverviewHeader: View {
    @Environment(\.appLayout) private var adaptive
    let summary: FolderValueSummary?
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var unit
    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            HStack(spacing: adaptive.visual(12)) {
                VStack(spacing: adaptive.visual(4)) {
                    Text(summary?.amount.map { unit.money($0) } ?? "—")
                        .font(.system(.title3, design: .rounded).weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text("作品总价值").font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }.frame(maxWidth: .infinity).frame(minHeight: adaptive.visual(64)).padding(adaptive.visual(16)).homeGlass(showsFlowers: false)
                VStack(spacing: adaptive.visual(4)) {
                    ZStack {
                        Circle().strokeBorder(theme.palette.accent.opacity(0.14), lineWidth: 6)
                        Text("—%").font(.caption.weight(.medium)).foregroundStyle(theme.palette.secondaryText)
                    }.frame(width: 44, height: 44)
                    Text("收集进度").font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }.frame(maxWidth: .infinity).frame(minHeight: adaptive.visual(64)).padding(adaptive.visual(16)).homeGlass(showsFlowers: false)
                    .accessibilityElement(children: .ignore).accessibilityLabel("收集进度，尚未配置")
            }
            if let summary, summary.missingCount > 0 {
                Text("\(summary.missingCount) 部未填金额").font(.caption2).foregroundStyle(theme.palette.secondaryText)
            }
        }.foregroundStyle(theme.palette.primaryText)
    }
}
