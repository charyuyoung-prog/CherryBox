import SwiftUI

/// 沿用人物资料卡的标题胶囊、分隔线及内容间距。
struct WorkDetailCard<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    let title: String?
    var playerHeading: Color? = nil
    var playerFill: Color? = nil
    var contentSpacing: CGFloat = 12
    var inset: CGFloat = 16
    var onBuildRole: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme
    @Environment(\.usesPlayerPanelGlass) private var usesPlayerPanelGlass

    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(contentSpacing)) {
            if let title, let playerHeading {
                Text(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(playerHeading)
                    .accessibilityAddTraits(.isHeader)
                    .contextMenu {
                        if let onBuildRole {
                            Button("建人物", systemImage: "person.badge.plus", action: onBuildRole)
                        }
                    }
            } else if let title {
                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                    HStack {
                        Text(title).font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundStyle(theme.palette.accent)
                            .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(5))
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
        .padding(adaptive.visual(inset))
        .modifier(WorkDetailCardSurface(playerFill: playerFill, usesPlayerPanelGlass: usesPlayerPanelGlass, theme: theme))
    }
}


private struct WorkDetailCardSurface: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    let playerFill: Color?
    let usesPlayerPanelGlass: Bool
    let theme: AppTheme

    func body(content: Content) -> some View {
        if let playerFill {
            content.background(playerFill, in: RoundedRectangle(cornerRadius: adaptive.visual(22)))
        } else if usesPlayerPanelGlass {
            content.background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: adaptive.visual(22)))
        } else {
            content.appGlass(radius: adaptive.visual(22))
        }
    }
}

/// 文档清单与文件选择共用图标、文字和操作列的间距。
struct WorkDetailFileRow: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    var subtitle: String? = nil
    var icon = "doc.text"
    var thumbnail: URL? = nil
    var trailingIcon: String? = nil
    let titleSize: CGFloat
    var titleLines = 1
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(alignment: subtitle == nil ? .center : .top, spacing: adaptive.visual(4)) {
            Group {
                if let thumbnail {
                    LocalArtwork(url: thumbnail).frame(width: adaptive.visual(32), height: adaptive.visual(44))
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(6)))
                } else {
                    Image(systemName: icon).font(.system(size: 14))
                }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: adaptive.visual(6)) {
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

/// 故事题头按封面、标题、CV、社团的顺序布局。
struct WorkDetailExpandableHeader<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        DetailHeaderResizeControl(isExpanded: $isExpanded, subject: "故事") { dragOffset in
            WorkDetailHeaderLayout(expansion: isExpanded ? 1 : 0, dragOffset: dragOffset,
                                   inset: adaptive.visual(12), compactGap: adaptive.visual(5),
                                   expandedTagGap: adaptive.visual(6), coverGap: adaptive.visual(10),
                                   handleClearance: adaptive.visual(20)) {
                content
            }
        }
    }
}

/// 题头跟随右下角手柄伸缩，松手后停在两个自然高度之一。
struct DetailHeaderResizeControl<Content: View>: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var adaptive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isExpanded: Bool
    let subject: String
    @ViewBuilder let content: (CGFloat) -> Content
    @GestureState private var dragOffset: CGFloat = 0

    private var settleAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }

    var body: some View {
        content(dragOffset)
            .clipped()
            .overlay(alignment: .bottomTrailing) { handle }
            .animation(settleAnimation, value: isExpanded)
            .animation(dragOffset == 0 ? settleAnimation : nil, value: dragOffset == 0)
    }

    private var handle: some View {
        Button {
            isExpanded.toggle()
        } label: {
            Path { path in
                path.move(to: CGPoint(x: 20, y: 32))
                path.addQuadCurve(to: CGPoint(x: 32, y: 20), control: CGPoint(x: 31, y: 31))
            }
            .stroke(theme.palette.secondaryText.opacity(0.72), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isExpanded ? "收起" : "展开")\(subject)题头")
        .highPriorityGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .updating($dragOffset) { value, offset, _ in offset = value.translation.height }
                .onEnded { value in
                    let threshold = adaptive.visual(44)
                    let distance = value.predictedEndTranslation.height
                    if distance > threshold { isExpanded = true }
                    if distance < -threshold { isExpanded = false }
                }
        )
    }
}

/// 按拖动距离插值同一组子视图的尺寸和位置，题头高度与手柄同步移动。
private struct WorkDetailHeaderLayout: Layout {
    var expansion: CGFloat
    var dragOffset: CGFloat
    let inset: CGFloat
    let compactGap: CGFloat
    let expandedTagGap: CGFloat
    let coverGap: CGFloat
    let handleClearance: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(expansion, dragOffset) }
        set { expansion = newValue.first; dragOffset = newValue.second }
    }

    private struct Arrangement {
        var frames: [CGRect]
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: arrangement(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement(width: bounds.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> Arrangement {
        guard subviews.count >= 4 else { return Arrangement(frames: [], height: 0) }
        let innerWidth = max(1, width - 2 * inset)
        let compact = endpoint(innerWidth: innerWidth, subviews: subviews, compact: true)
        let expanded = endpoint(innerWidth: innerWidth, subviews: subviews, compact: false)
        guard !compact.frames.isEmpty, !expanded.frames.isEmpty else { return compact }
        let travel = max(1, expanded.height - compact.height)
        let progress = min(1, max(0, expansion + dragOffset / travel))

        func interpolate(_ start: CGFloat, _ end: CGFloat, at fraction: CGFloat = progress) -> CGFloat {
            start + (end - start) * fraction
        }

        // 封面先给文字留出旁边的通道，文字逐行越过底边后才向左铺开。
        let coverProgress = progress * progress
        let cover = CGRect(x: inset, y: inset,
                           width: interpolate(compact.frames[0].width, expanded.frames[0].width, at: coverProgress),
                           height: interpolate(compact.frames[0].height, expanded.frames[0].height, at: coverProgress))
        var frames = [cover]
        for index in compact.frames.indices.dropFirst() {
            let start = compact.frames[index]
            let end = expanded.frames[index]
            let y = interpolate(start.minY, end.minY)
            let height = interpolate(start.height, end.height)
            guard index <= 3 else {
                frames.append(CGRect(x: inset, y: y, width: innerWidth, height: height))
                continue
            }

            let clearance = max(0, y - cover.maxY)
            let finalClearance = max(1, end.minY - expanded.frames[0].maxY)
            let slide = min(1, clearance / finalClearance)
            let easedSlide = slide * slide * (3 - 2 * slide)
            let rightEdge = interpolate(start.maxX, end.maxX)
            let sideX = cover.maxX + coverGap
            let x = interpolate(sideX, inset, at: easedSlide)
            frames.append(CGRect(x: x, y: y, width: max(1, rightEdge - x), height: height))
        }
        return Arrangement(frames: frames, height: interpolate(compact.height, expanded.height))
    }

    private func endpoint(innerWidth: CGFloat, subviews: Subviews, compact: Bool) -> Arrangement {
        let metadataProposal = ProposedViewSize(width: innerWidth, height: compact ? 0 : nil)
        let titleHeight = subviews[1].sizeThatFits(metadataProposal).height
        let cvHeight = subviews[2].sizeThatFits(metadataProposal).height
        let circleHeight = subviews[3].sizeThatFits(metadataProposal).height
        let coverHeight = compact ? titleHeight + cvHeight + circleHeight + (titleHeight > 0 ? 2 : 1) * compactGap : innerWidth * 0.75
        // 较大的辅助字体下也留出右侧文字宽度，封面仍与右侧等高。
        let coverWidth = compact ? min(coverHeight / 0.75, innerWidth * 0.54) : innerWidth
        let textX = compact ? inset + coverWidth + coverGap : inset
        let textWidth = compact ? max(1, innerWidth - coverWidth - coverGap - handleClearance) : innerWidth
        let titleY = compact ? inset : inset + coverHeight + inset
        let cvY = titleY + titleHeight + (titleHeight > 0 ? (compact ? compactGap : inset) : 0)
        let circleY = cvY + cvHeight + (compact ? compactGap : expandedTagGap)
        var height = (compact ? inset + coverHeight : circleY + circleHeight) + inset
        var frames = [
            CGRect(x: inset, y: inset, width: coverWidth, height: coverHeight),
            CGRect(x: textX, y: titleY, width: textWidth, height: titleHeight),
            CGRect(x: textX, y: cvY, width: textWidth, height: cvHeight),
            CGRect(x: textX, y: circleY, width: textWidth, height: circleHeight)
        ]
        if subviews.count > 4 {
            let warningSize = subviews[4].sizeThatFits(ProposedViewSize(width: innerWidth, height: nil))
            frames.append(CGRect(x: inset, y: height, width: innerWidth, height: warningSize.height))
            if !compact { height += warningSize.height + inset }
        }
        return Arrangement(frames: frames, height: height)
    }
}
