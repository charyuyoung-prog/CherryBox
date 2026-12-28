import SwiftUI

private struct FileModuleRow: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    let gap: CGFloat
    func body(content: Content) -> some View {
        content.padding(.horizontal, adaptive.pageInset).padding(.bottom, gap)
            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

extension View {
    func fileModuleRow(gap: CGFloat = AppLayout.browserRowSpacing) -> some View { modifier(FileModuleRow(gap: gap)) }
}

/// 本地文件管理与在线目录共用行内容；选择和进入目录由各自流程负责。
struct WorkMediaFileRowContent: View {
    @Environment(\.appLayout) private var adaptive
    let name: String
    let symbol: String
    let detail: String
    var selected: Bool? = nil
    var mixed = false
    var canEnter = false
    var nameFont = WorkMediaFileTypography.file
    @Environment(\.appTheme) private var theme
    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Image(systemName: symbol).resizable().scaledToFit()
                .foregroundStyle(theme.palette.secondaryText).frame(width: adaptive.visual(22), height: adaptive.visual(26))
                .frame(width: adaptive.visual(28), height: adaptive.visual(33)).padding(.trailing, adaptive.visual(10))
            VStack(alignment: .leading, spacing: adaptive.visual(2)) {
                Text(name).font(nameFont).lineLimit(1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(WorkMediaFileTypography.auxiliary).foregroundStyle(theme.palette.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let selected {
                WorkMediaFileSelectionMark(selected: selected, mixed: mixed).padding(.leading, adaptive.visual(8))
            } else if canEnter {
                Image(systemName: "chevron.right").font(.system(size: adaptive.symbol(16)))
                    .foregroundStyle(theme.palette.secondaryText).frame(width: adaptive.visual(20), height: adaptive.visual(20)).padding(.leading, adaptive.visual(8))
            } else { Color.clear.frame(width: adaptive.visual(20), height: adaptive.visual(20)).padding(.leading, adaptive.visual(8)) }
        }.frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
    }
}
struct WorkMediaFileSelectionMark: View {
    @Environment(\.appLayout) private var adaptive
    let selected: Bool
    var mixed = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : mixed ? "minus.circle.fill" : "circle")
            .font(.system(size: adaptive.symbol(16), weight: .regular))
            .foregroundStyle(selected || mixed ? theme.palette.accent : theme.palette.secondaryText.opacity(0.5))
            .frame(width: adaptive.visual(20), height: adaptive.visual(20))
    }
}
