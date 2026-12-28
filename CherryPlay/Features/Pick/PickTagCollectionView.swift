import SwiftUI

/// 复用本地名册索引，按分类及规范化名称精确筛选，不复制人物或媒体。
struct PickTagCollectionView: View {
    @Environment(\.appLayout) private var adaptive
    let tag: PickTag
    var preparedCatalog: PreparedPickCatalog? = nil
    @Environment(\.appTheme) private var theme
    @State private var characterCount: Int?
    var body: some View {
        ScrollView {
            VStack(spacing: adaptive.visual(12)) {
                if let characterCount {
                    Text("合计 \(characterCount) 位")
                        .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                }
                PickCatalogView(preparedCatalog: preparedCatalog, tag: tag, onCountChange: { characterCount = $0 })
            }
            .padding(adaptive.visual(20)).frame(maxWidth: 700).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle(tag.name)
        .toolbar(.visible, for: .navigationBar)
    }
}
