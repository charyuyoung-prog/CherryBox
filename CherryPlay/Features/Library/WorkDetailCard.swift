import SwiftUI

/// 沿用人物资料卡的标题胶囊、分隔线及内容间距。
struct WorkDetailCard<Content: View>: View {
    let title: String?
    var contentSpacing: CGFloat = 12
    var inset: CGFloat = 16
    var onBuildRole: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme
    @Environment(\.usesPlayerPanelGlass) private var usesPlayerPanelGlass

    var body: some View {
        VStack(alignment: .leading, spacing: contentSpacing) {
            if let title {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title).font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundStyle(theme.palette.accent)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background {
                                Capsule().fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.12 : 0.16), theme.palette.accent.opacity(theme == .day ? 0.035 : 0.06)], startPoint: .leading, endPoint: .trailing))
                            }.accessibilityAddTraits(.isHeader)
                            .contextMenu {
                                if let onBuildRole {
                                    Button("建人物", systemImage: "person.badge.plus", action: onBuildRole)
                                }
                            }
                        Spacer(minLength: 0)
                    }.frame(minHeight: 36)
                    Rectangle().fill(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.24)).frame(height: 1)
                        .accessibilityHidden(true)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(inset)
        .modifier(WorkDetailCardSurface(usesPlayerPanelGlass: usesPlayerPanelGlass, theme: theme))
    }
}


private struct WorkDetailCardSurface: ViewModifier {
    let usesPlayerPanelGlass: Bool
    let theme: AppTheme

    func body(content: Content) -> some View {
        if usesPlayerPanelGlass {
            content.background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: 22))
        } else {
            content.appGlass()
        }
    }
}

/// 文档清单与文件选择共用图标、文字和操作列的间距。
struct WorkDetailFileRow: View {
    let title: String
    var subtitle: String? = nil
    var icon = "doc.text"
    var thumbnail: URL? = nil
    var trailingIcon: String? = nil
    let titleSize: CGFloat
    var titleLines = 1
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(alignment: subtitle == nil ? .center : .top, spacing: 4) {
            Group {
                if let thumbnail {
                    LocalArtwork(url: thumbnail).frame(width: 32, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: icon).font(.system(size: 14))
                }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: titleSize, weight: .medium))
                    .lineLimit(titleLines).truncationMode(.tail)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, subtitle == nil ? 6 : 10)
            if let trailingIcon {
                Image(systemName: trailingIcon).font(.caption2)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
