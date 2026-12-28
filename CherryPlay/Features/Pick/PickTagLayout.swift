import SwiftUI

struct PickTagBadge: View {
    enum Style { case standard, invitation }

    let tag: PickTag
    var usesLibraryColor = true
    var symbol: String? = nil
    var style: Style = .standard
    @Environment(\.pickTagLibrary) private var library
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    var body: some View {
        let tag = usesLibraryColor ? PickTagLibraryStore.resolved(self.tag, definitions: library) : self.tag
        let invitation = style == .invitation
        let sizing = invitation ? metrics : .reference
        let fill = (tag.color?.ink(for: theme) ?? theme.palette.accent).opacity(theme == .day ? 0.12 : 0.16)
        HStack(spacing: sizing.visual(6)) {
            Text(tag.name).fixedSize(horizontal: false, vertical: true)
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.semibold)) }
        }.font(.caption.weight(.medium))
            .padding(.horizontal, sizing.visual(invitation ? 12 : 10)).padding(.vertical, sizing.visual(invitation ? 8 : 6))
            .frame(maxWidth: invitation ? .infinity : nil, minHeight: invitation ? max(36, sizing.visual(38)) : nil)
            .foregroundStyle(tag.color?.ink(for: theme) ?? theme.palette.primaryText)
            .background {
                if invitation { RoundedRectangle(cornerRadius: sizing.visual(14)).fill(fill) }
                else { Capsule().fill(fill) }
            }
            .accessibilityLabel("\(categoryTexts.title(tag.category))：\(tag.name)，\(tag.color?.title ?? "主题色")")
    }
}

extension PickTagColor {
    func ink(for theme: AppTheme) -> Color {
        let components: (Double, Double, Double)
        switch (self, theme) {
        case (.rose, .day): components = (0.61, 0.20, 0.35)
        case (.rose, .night): components = (1, 0.70, 0.78)
        case (.lavender, .day): components = (0.45, 0.28, 0.65)
        case (.lavender, .night): components = (0.81, 0.73, 1)
        case (.blue, .day): components = (0.20, 0.39, 0.62)
        case (.blue, .night): components = (0.68, 0.82, 1)
        case (.mint, .day): components = (0.19, 0.43, 0.34)
        case (.mint, .night): components = (0.65, 0.88, 0.76)
        case (.gold, .day): components = (0.51, 0.35, 0.10)
        case (.gold, .night): components = (0.96, 0.82, 0.57)
        case (.gray, .day): components = (0.38, 0.38, 0.43)
        case (.gray, .night): components = (0.77, 0.79, 0.84)
        }
        return Color(red: components.0, green: components.1, blue: components.2)
    }
}

/// 随可用宽度换行；只测量当前文字，不生成或保存图片。
struct PickTagLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat? = nil
    var alignment: HorizontalAlignment = .leading
    var fillsRows = false
    var maxRows: Int? = nil
    var fitsProposedHeight = false
    // 开启时最后一个子视图是省略号，不参与常规换行。
    var overflowChipPadding: CGFloat? = nil

    struct Row {
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    struct Cache {
        var idealSizes: [CGSize]
        var width: CGFloat?
        var spacing: CGFloat?
        var rows: [Row] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(idealSizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        // 标签文字、颜色、字体或成员变化后重新测量；缓存只属于当前布局。
        cache = makeCache(subviews: subviews)
    }

    private func rows(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Row] {
        if cache.width == width && cache.spacing == spacing { return cache.rows }
        var rows: [Row] = [], row = Row()
        let chips = subviews.dropLast(overflowChipPadding == nil ? 0 : 1)
        for (index, view) in chips.enumerated() {
            let ideal = cache.idealSizes[index]
            let size = view.sizeThatFits(ProposedViewSize(width: min(ideal.width, width), height: nil))
            let gap = row.sizes.isEmpty ? 0 : spacing
            if !row.sizes.isEmpty && row.width + gap + size.width > width {
                rows.append(row); row = Row()
            }
            row.width += (row.sizes.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.sizes.append(size)
        }
        if !row.sizes.isEmpty { rows.append(row) }
        cache.width = width
        cache.spacing = spacing
        cache.rows = rows
        return rows
    }

    private func visibleRows(_ rows: [Row], height: CGFloat?) -> ArraySlice<Row> {
        let limited = rows.prefix(maxRows ?? Int.max)
        guard fitsProposedHeight, let height, let first = limited.first else { return limited }
        var used = first.height
        var count = 1
        for row in limited.dropFirst() {
            used += (rowSpacing ?? spacing) + row.height
            guard used <= height + 0.5 else { break }
            count += 1
        }
        return limited.prefix(count)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let chipSizes = cache.idealSizes.dropLast(overflowChipPadding == nil ? 0 : 1)
        let idealWidth = chipSizes.reduce(CGFloat.zero) { $0 + $1.width }
            + CGFloat(max(0, chipSizes.count - 1)) * spacing
        let width = max(0, proposal.width ?? idealWidth)
        let rows = visibleRows(rows(width: width, subviews: subviews, cache: &cache), height: proposal.height)
        let height = rows.reduce(CGFloat.zero) { $0 + $1.height }
            + CGFloat(max(0, rows.count - 1)) * (rowSpacing ?? spacing)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var index = 0, y: CGFloat = 0
        let visible = visibleRows(rows(width: bounds.width, subviews: subviews, cache: &cache), height: proposal.height)
        let markerIndex = subviews.count - 1
        var placedMarker = false
        for (rowIndex, original) in visible.enumerated() {
            var row = original
            var markerSize: CGSize?
            if let padding = overflowChipPadding, rowIndex == visible.count - 1,
               index + row.sizes.count < markerIndex {
                let marker = cache.idealSizes[markerIndex]
                let remaining = bounds.width - row.width - spacing
                // 还有空间时，让下一个标签用剩余宽度显示并在标签内截断。
                if remaining > marker.width + padding,
                   remaining < cache.idealSizes[index + row.sizes.count].width {
                    row.sizes.append(CGSize(width: remaining, height: row.height))
                    row.width += spacing + remaining
                } else if let last = row.sizes.last,
                          last.width < cache.idealSizes[index + row.sizes.count - 1].width {
                    // 最后一个标签已经自带省略号。
                } else if remaining < marker.width, let last = row.sizes.last,
                          last.width - 1 > marker.width + padding {
                    // 末尾连省略号也放不下时，就让已放入的最后一个标签截断。
                    row.sizes[row.sizes.count - 1].width -= 1
                    row.width -= 1
                } else {
                    while let last = row.sizes.last, row.width + spacing + marker.width > bounds.width {
                        row.sizes.removeLast()
                        row.width -= last.width + (row.sizes.isEmpty ? 0 : spacing)
                    }
                    markerSize = marker
                    row.width += (row.sizes.isEmpty ? 0 : spacing) + marker.width
                }
            }
            var x: CGFloat = alignment == .center ? max(0, (bounds.width - row.width) / 2)
                : (alignment == .trailing ? max(0, bounds.width - row.width) : 0)
            let extra = fillsRows && !row.sizes.isEmpty ? max(0, bounds.width - row.width) / CGFloat(row.sizes.count) : 0
            if fillsRows { x = 0 }
            for size in row.sizes {
                let width = size.width + extra
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                                      anchor: .topLeading,
                                      proposal: ProposedViewSize(width: width, height: size.height))
                index += 1; x += width + spacing
            }
            if let markerSize {
                subviews[markerIndex].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + (row.height - markerSize.height) / 2 + y),
                                            anchor: .topLeading, proposal: ProposedViewSize(markerSize))
                placedMarker = true
            }
            y += row.height + (rowSpacing ?? spacing)
        }
        let hiddenEnd = placedMarker ? markerIndex : subviews.count
        for hidden in subviews[index..<hiddenEnd] {
            hidden.place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .topLeading, proposal: .zero)
        }
    }
}
