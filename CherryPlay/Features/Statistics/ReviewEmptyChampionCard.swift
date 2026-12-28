import SwiftUI

/// 收听与消费冠军卡片的空状态和封面状态采用同一固定高度。
enum ReviewChampionCardLayout {
    static func height(for typeSize: DynamicTypeSize) -> CGFloat {
        typeSize.isAccessibilitySize ? 300 : 208
    }
}

/// 两种回顾各自的空冠军模板；真实记录出现后由页面自动替换。
struct ReviewEmptyChampionCard: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let message: String
    let symbol: String
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(14)) {
            HStack {
                Image(systemName: symbol).font(.system(size: 38, weight: .light))
                    .foregroundStyle(theme.palette.accent.opacity(0.45))
                Spacer()
                Image(systemName: "crown").font(.title2)
                    .foregroundStyle(theme.palette.accent.opacity(0.6))
            }
            Spacer(minLength: 12)
            Text(title).font(.system(.title2, design: .serif).weight(.semibold))
            Text(message).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(adaptive.visual(22)).frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: ReviewChampionCardLayout.height(for: typeSize))
            .background {
                LinearGradient(colors: [theme.palette.accent.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .homeGlass(artwork: true).clipShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
            .accessibilityElement(children: .combine)
    }
}
