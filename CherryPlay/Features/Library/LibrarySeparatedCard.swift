import SwiftUI

/// 作品及作者的网格卡片：圆角图片独立显示，文字直接放在页面背景上。
struct LibrarySeparatedCard: View {
    let cover: URL?
    let title: String
    let subtitle: String
    var titleIsWorkName = false
    var subtitleIsWorkName = false
    var pinned = false
    var compact = false
    var statistics: [String] = []
    var spendingLine: SingleLineNumber?
    var usesSingleLineTitle = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics

    private var wrappingTitle: String {
        guard titleIsWorkName, !usesSingleLineTitle else { return title }
        // 中文、日文标题后附的装饰符号可单独换行，避免把前面的字一起推到下一行。
        return title.replacingOccurrences(of: #"(?<=[\p{Han}\p{Hiragana}\p{Katakana}])(?=[!?！？☆★✦✧])"#,
                                          with: "\u{200B}", options: .regularExpression)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.visual(8)) {
            LocalArtwork(url: cover).aspectRatio(4.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: metrics.visual(18)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.visual(5)) {
                HStack(alignment: .top, spacing: metrics.visual(4)) {
                    if pinned {
                        Image(systemName: "pin.fill").font(.caption2)
                            .foregroundStyle(theme.palette.accent).accessibilityHidden(true)
                    }
                    Text(wrappingTitle).accessibilityLabel(title).workNamePrivacy(applies: titleIsWorkName).font(.system(compact || usesSingleLineTitle ? .caption : .subheadline, design: .serif).weight(metrics.prefersLighterInk ? .medium : .semibold))
                        .foregroundStyle(theme.palette.primaryText)
                        .lineLimit(usesSingleLineTitle ? 1 : 2).truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(subtitle).workNamePrivacy(applies: subtitleIsWorkName).font(.caption2)
                    .foregroundStyle(theme.palette.accent).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                spendingLine?.font(.caption2).foregroundStyle(theme.palette.secondaryText)
                ForEach(statistics, id: \.self) { text in
                    Text(text).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
