import SwiftUI

/// 主页面只显示当前人数和一行工具，完整筛选放在底部面板。
struct PickRosterControls: View {
    @Environment(\.appLayout) private var layout
    let entries: [PickEntry]
    @Binding var selections: [PickTagCategory: Set<String>]
    @Binding var sort: PickRosterSort
    @Binding var descending: Bool
    @Binding var randomSeed: UInt64
    let count: Int?
    let favoritesOnly: Bool
    var toggleFavorites: (() -> Void)? = nil
    let query: String
    var audioFilter: LibraryAudioFilter = .all
    var dateRange = RosterDateRange()
    var onDateFilter: (() -> Void)? = nil
    @State private var showingFilters = false
    @State private var showingSort = false
    @Environment(\.appTheme) private var theme

    private var selectedCount: Int { selections.values.reduce(0) { $0 + $1.count } }

    private var summary: some View {
        HStack(spacing: layout.visual(4)) {
            Text(count.map { "共 \($0) 位" } ?? "正在整理…")
            Text("·").accessibilityHidden(true)
            Text(sort.title)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.caption).foregroundStyle(theme.palette.secondaryText)
        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        .modifier(RosterSummaryFrame(enlarged: true))
    }

    private var tools: some View {
        HStack(spacing: layout.visual(4)) {
            if sort == .random {
                Button { randomSeed = UInt64.random(in: UInt64.min...UInt64.max) } label: {
                    RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }.accessibilityLabel("随机换一批")
            }
            if sort == .listening || sort == .price, let onDateFilter {
                Button(action: onDateFilter) {
                    RosterToolIcon(symbol: "calendar", active: dateRange.isActive, subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }.accessibilityLabel("日期筛选").accessibilityValue(dateRange.title)
            }
            if let toggleFavorites {
                Button(action: toggleFavorites) {
                    RosterToolIcon(symbol: favoritesOnly ? "heart.fill" : "heart", active: favoritesOnly, subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
                }
                .accessibilityLabel("最爱角色筛选")
                .accessibilityValue(favoritesOnly ? "已开启" : "已关闭")
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
            }
            Button { showingFilters = true } label: {
                RosterToolIcon(symbol: "line.3.horizontal.decrease", active: selectedCount > 0, badge: selectedCount, subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
            }.accessibilityLabel("标签筛选").accessibilityValue("已选 \(selectedCount) 个标签")
            Button { descending.toggle() } label: {
                RosterToolIcon(symbol: descending ? "arrow.down" : "arrow.up", subdued: true, enlarged: true, hitWidth: layout.browserToolHitWidth)
            }
            .disabled(sort == .random)
            .opacity(sort == .random ? 0.4 : 1)
            .accessibilityLabel("切换排序方向")
            .accessibilityValue(sort == .random ? "随机排序不适用" : (descending ? "降序" : "升序"))

        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var sortingPanel: some View {
        CompactOptionPopover(rowCount: PickRosterSort.allCases.count, dividerCount: 1) {
            sortingOption(.random)
            ForEach(PickRosterSort.allCases.filter { $0 != .random && $0 != .listening && $0 != .price }) { option in
                sortingOption(option)
            }
            CompactOptionDivider()
            sortingOption(.listening)
            sortingOption(.price)
        }
    }

    private func sortingOption(_ option: PickRosterSort) -> some View {
        CompactOptionRow(title: option.title, selected: sort == option) {
            sort = option
            showingSort = false
        }
    }

    var body: some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            Button { showingSort.toggle() } label: { summary }
                .popover(isPresented: $showingSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                    sortingPanel
                }
                .accessibilityLabel("选择排序方式")
                .accessibilityValue(sort.title)
        } tools: {
            tools
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingFilters) {
            PickRosterFilterSheet(entries: entries, selections: $selections, query: query, favoritesOnly: favoritesOnly,
                                  audioFilter: audioFilter)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// 主操作使用玻璃圆框；筛选行可放大为40点圆框与52点点击范围，其他入口保留原尺寸。
extension EnvironmentValues {
    @Entry var compactRosterHeadingTools = false
}

struct RosterToolIcon: View {
    let symbol: String
    var active = false
    var badge = 0
    var subdued = false
    var enlarged = false
    var pageAction = false
    var hitWidth: CGFloat? = nil
    var filled = false
    var symbolColor: Color?
    var outlineColor: Color?
    var letter: String?
    var fillColor: Color? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.compactRosterHeadingTools) private var compactHeadingTools

    private var headingDiameter: CGFloat { layout.visual(compactHeadingTools ? 36 : AppLayout.interactionHeight) }

    private var toolDiameter: CGFloat { enlarged ? layout.browserToolDiameter : layout.visual(AppLayout.compactToolDiameter) }

    var body: some View {
        Group {
            if subdued {
                symbolImage
                    .frame(width: toolDiameter, height: toolDiameter)
                    .background(filled ? (fillColor ?? theme.palette.accent) : (usesNeutralPlayerControls ? DaytimePlayerColors.coverToolFill : theme.palette.surface.opacity(active ? 0.25 : 0.1)), in: Circle())
                    .overlay {
                        Circle().strokeBorder((outlineColor ?? (active ? theme.palette.accent : theme.palette.secondaryText))
                            .opacity(filled ? 0 : (active ? 0.45 : 0.2)), lineWidth: 0.5)
                    }
                    .frame(width: layout.controlWidth(hitWidth ?? (enlarged ? layout.browserToolHitSize : AppLayout.interactionHeight)),
                           height: enlarged ? layout.browserToolHitSize : AppLayout.interactionHeight)
                    .contentShape(Rectangle())
            } else {
                symbolImage
                    .frame(width: headingDiameter, height: headingDiameter)
                    .homeGlass(radius: headingDiameter / 2, showsFlowers: false)
                    .overlay {
                        Circle().strokeBorder(theme.palette.accent.opacity(active ? 0.55 : 0.15), lineWidth: 0.5)
                    }
                    .frame(minWidth: AppLayout.interactionHeight, minHeight: AppLayout.interactionHeight)
                    .contentShape(Rectangle())
            }
        }
        .foregroundStyle(symbolColor ?? (filled ? (theme == .day ? Color.white : theme.palette.backgroundBottom)
                         : (active ? theme.palette.accent : theme.palette.secondaryText)))
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text(badge > 99 ? "99+" : String(badge))
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(theme.palette.surface)
                        .minimumScaleFactor(0.7).lineLimit(1)
                        .frame(width: 20, height: 20)
                        .background(theme.palette.accent, in: Circle())
                        .accessibilityHidden(true)
                        .offset(x: subdued ? -2 : 2, y: subdued ? 2 : -2)
                }
            }
    }
    @ViewBuilder private var symbolImage: some View {
        if let letter {
            Text(verbatim: letter)
                .font(.system(size: layout.symbol(16), weight: layout.prefersLighterInk ? .regular : .medium))
        } else if pageAction {
            PageActionSymbol(symbol: symbol)
        } else {
            Image(systemName: symbol)
                .font(.system(size: layout.symbol(subdued ? (enlarged ? 16 : 14) : (compactHeadingTools ? 14 : 16)),
                              weight: subdued || layout.prefersLighterInk ? .regular : .medium))
        }
    }

}

/// 人物与资料库共用的辅助统计框，视觉与右侧次级工具一致。
struct RosterSummaryFrame: ViewModifier {
    var enlarged = false
    var active = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout

    func body(content: Content) -> some View {
        content
        .padding(.horizontal, layout.visual(8))
        .frame(minHeight: enlarged ? layout.browserToolDiameter : layout.visual(AppLayout.compactToolDiameter))
        .background(active ? theme.palette.accent.opacity(0.12) : theme.palette.surface.opacity(0.1), in: Capsule())
        .overlay {
            Capsule().strokeBorder(active ? theme.palette.accent.opacity(0.45) : theme.palette.secondaryText.opacity(0.2), lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RosterSearchField: View {
    let prompt: String
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    @Environment(\.appLayout) private var layout

    var body: some View {
        HStack {
            TextField(prompt, text: $query)
                .focused(focus).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focus.wrappedValue = false }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("清除搜索")
            }
        }
        .padding(layout.visual(14)).homeGlass(radius: layout.visual(18), showsFlowers: false)
    }
}

/// 共用统计工具栏；花名册要求单行，其余页面沿用原有窄屏换行方式。
struct RosterControlsRow<Summary: View, Tools: View>: View {
    var enlarged = false
    var keepsSingleLine = false
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let tools: () -> Tools
    @Environment(\.appLayout) private var layout

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !keepsSingleLine {
                HStack(spacing: layout.visual(enlarged ? 8 : 4)) {
                    summary().fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    tools().fixedSize(horizontal: true, vertical: false)
                }
            }
            if keepsSingleLine {
                // 窄屏仅让统计说明横向浏览，工具仍保持原尺寸和一行。
                HStack(spacing: layout.visual(enlarged ? 8 : 4)) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        summary().fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(minWidth: 44)
                    .frame(height: enlarged ? layout.browserToolHitSize : AppLayout.interactionHeight)
                    tools().fixedSize(horizontal: true, vertical: false)
                }
                // 极窄屏或额外管理按钮放不下时，整行横向浏览，始终不换行。
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: layout.visual(enlarged ? 8 : 4)) {
                        summary().fixedSize(horizontal: true, vertical: false)
                        tools().fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(height: enlarged ? layout.browserToolHitSize : AppLayout.interactionHeight)
            } else {
                VStack(alignment: .leading, spacing: layout.visual(enlarged ? 6 : 2)) {
                    summary()
                    tools().frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: enlarged ? layout.browserToolHitSize : AppLayout.interactionHeight)
        .background {
            if enlarged {
                // 透明底层只接住工具行空白处，按钮仍由上层各自52点区域响应。
                Color.clear.contentShape(Rectangle()).onTapGesture { }
                    .accessibilityHidden(true)
            }
        }
        .zIndex(1)
    }
}

struct RosterPageTitle: View {
    let title: String
    var ink: Color? = nil
    var compact = true
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .largeTitle) private var dynamicScale: CGFloat = 1

    var body: some View {
        Group {
            if compact {
                Text(title)
                    .font(.system(size: layout.text(32, minimum: 27, dynamicScale: dynamicScale), weight: .bold))
                    .frame(minHeight: AppLayout.interactionHeight)
            } else {
                Text(title)
                    .font(.system(size: layout.text(36, minimum: 30, dynamicScale: dynamicScale), weight: .regular, design: .rounded))
                    .tracking(layout.visual(3))
                    .padding(.vertical, layout.visual(8))
                    .shadow(color: (ink ?? theme.palette.primaryText).opacity(0.9), radius: 0, x: layout.stroke(0.6))
                    .shadow(color: (ink ?? theme.palette.primaryText).opacity(0.9), radius: 0, x: -layout.stroke(0.6))
            }
        }
        .foregroundStyle(ink ?? theme.palette.primaryText)
        .accessibilityAddTraits(.isHeader)
    }
}

struct RosterPageHeading<Title: View, Tools: View>: View {
    var compactTools = true
    var toolSpacing: CGFloat? = nil
    @ViewBuilder let title: () -> Title
    @ViewBuilder let tools: () -> Tools
    @Environment(\.appLayout) private var layout

    var body: some View {
        HStack(alignment: .center, spacing: layout.visual(8)) {
            title()
            Spacer(minLength: toolSpacing == nil ? nil : 0)
            HStack(spacing: layout.visual(toolSpacing ?? 8)) {
                tools()
            }
            .environment(\.compactRosterHeadingTools, compactTools)
        }
    }
}
