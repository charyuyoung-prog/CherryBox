import SwiftUI

/// 作品关联角色与人物关联作品共用的数量入口；详情列表继续复用各自现有卡片。
struct RelatedItemsSummaryCard: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let countText: String
    let hint: String
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(10)) {
            Text(title).font(.subheadline.weight(.medium))
                .foregroundStyle(theme.palette.secondaryText)
            Text(countText)
                .font(.system(.title2, design: .rounded).weight(.medium))
                .foregroundStyle(theme.palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: adaptive.visual(72), alignment: .leading).padding(adaptive.visual(16))
            .background {
                Color.clear.appGlass()
                    .overlay {
                        GeometryReader { geometry in
                            Image(theme == .day ? "RelatedCharactersTexture" : "RelatedCharactersNightTexture")
                                .resizable().scaledToFill()
                                .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                                .saturation(0)
                                .mask {
                                    LinearGradient(stops: [
                                        .init(color: .clear, location: 0),
                                        .init(color: .clear, location: 0.45),
                                        .init(color: .white, location: 0.82),
                                        .init(color: .white, location: 1)
                                    ], startPoint: .leading, endPoint: .trailing)
                                }
                                .opacity(theme == .day ? 0.30 : 0.28)
                                .blendMode(.luminosity)
                        }
                    }.allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
            .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
            .accessibilityElement(children: .combine)
            .accessibilityHint(hint)
    }
}
