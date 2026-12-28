import SwiftUI

/// 沿用作品排序弹窗：窄面板、选项靠左、勾选靠右；横屏与大字号可滚动。
struct CompactOptionPopover<Content: View>: View {
    let rowCount: Int
    var dividerCount = 0
    var width: CGFloat = 160
    var minimumHeight: CGFloat = 0
    var font: Font = .subheadline
    var fitsHost = false
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44

    var body: some View {
        ScrollView {
            VStack(spacing: 0) { content() }.padding(layout.visual(6))
        }
        .frame(width: fitsHost ? nil : layout.popoverWidth(width, accessibility: typeSize.isAccessibilitySize),
               height: fitsHost ? nil : layout.popoverHeight(contentHeight, compactHeight: verticalSizeClass == .compact))
        .font(font)
        .foregroundStyle(usesNeutralPlayerControls ? DaytimePlayerColors.coverPrimaryInk : theme.palette.primaryText)
        .buttonStyle(.plain)
        .presentationCompactAdaptation(.popover)
    }

    private var contentHeight: CGFloat {
        max(minimumHeight, CGFloat(rowCount) * max(AppLayout.interactionHeight, rowHeight)
            + CGFloat(dividerCount) * (2 * layout.visual(5) + 1) + 2 * layout.visual(6))
    }
}

struct CompactOptionRow: View {
    let title: String
    var symbol: String? = nil
    var selected = false
    var leadingCheck = false
    var singleLine = false
    let action: () -> Void
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44

    var body: some View {
        Button(action: action) {
            HStack(spacing: layout.visual(8)) {
                if leadingCheck { Image(systemName: "checkmark").opacity(selected ? 1 : 0).frame(width: layout.visual(20)).accessibilityHidden(true) }
                if let symbol { Image(systemName: symbol).frame(width: layout.visual(20)).accessibilityHidden(true) }
                Text(title).lineLimit(singleLine ? 1 : nil).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Spacer(minLength: layout.visual(4))
                if selected && !leadingCheck { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(.horizontal, layout.visual(8))
            .frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, rowHeight), alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CompactOptionDivider: View {
    @Environment(\.appLayout) private var layout
    var body: some View { Divider().padding(.vertical, layout.visual(5)) }
}

extension View {
    /// 让弹窗过渡附着于透明锚点，工具栏图标由自己的按钮绘制。
    func compactOptionPopoverAnchor<Content: View>(isPresented: Binding<Bool>,
                                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        background {
            Color.clear
                .allowsHitTesting(false)
                .popover(isPresented: isPresented, attachmentAnchor: .point(.bottom), arrowEdge: .top, content: content)
        }
    }
}
