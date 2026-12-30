import SwiftUI
import SwiftData

/// 两个回顾入口共用的作品账本，按稳定作品身份合并本地记录。
struct PurchaseListeningView: View {
    static let cardsTop = "purchaseListening.cardsTop"
    static let visibilityKey = "purchaseListening.showsPage"

    let works: [Work]
    var isEditingGoals = false
    var showsSearch = false
    @Binding var sort: PurchaseListeningSort
    @Binding var collapsed: Bool
    @Binding var showsSettings: Bool
    let scrollToCards: () -> Void
    var receivesPreparedPurchases = false
    var preparedPurchases: PreparedPurchaseRecords?
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.purchaseUnit) private var unit
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @AppStorage(ListeningThresholds.workMinutesKey) private var workListeningMinutes = ListeningThresholds.defaultWorkMinutes
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @State private var localPurchases: PreparedPurchaseRecords?
    @State private var titles = ObservedPreparation([UUID: String]())
    @State private var playback = ObservedPreparation([UUID: WorkListeningHistory]())
    @State private var status: PurchaseListeningStatus = .all
    @State private var goal: PurchaseListeningGoalFilter = .all
    @State private var showsGoalFilter = false
    @AppStorage("purchaseListening.showsCompletion") private var showsCompletion = true
    @AppStorage("purchaseListening.showsAverage") private var showsAverage = true
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @State private var currentPage = 1
    @State private var showsSort = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var searchIndex = ObservedPreparation([UUID: String]())
    @State private var goalEdit: PurchaseListeningGoalEdit?
    @State private var queueError: String?

    private var thresholds: ListeningThresholds { ListeningThresholds(workMinutes: workListeningMinutes) }

    var body: some View {
        let works = works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }
        let snapshots = HomeGreetingCatalog.Snapshot.unique(works)
        let prepared = [preparedPurchases, localPurchases].compactMap { $0 }.first { $0.sources == snapshots }
        let excluded = ReviewExclusions.decode(hiddenPurchases).union(ReviewExclusions.decode(hiddenListening))
        let purchases = (prepared?.records ?? []).filter { $0.price != nil && !excluded.contains($0.id) }
        let purchasedIDs = Set(purchases.map(\.id))
        let purchasedWorks = works.filter { purchasedIDs.contains($0.id) }
        let purchasedWorkIDs = purchasedWorks.map(\.id)
        let failedCount = prepared?.failedIDs.subtracting(excluded).count ?? 0
        VStack(alignment: .leading, spacing: layout.visual(10)) {
            if prepared != nil, purchasedIDs.isSubset(of: playback.value.keys) {
                let entries = purchases.compactMap { purchase -> PurchaseListeningEntry? in
                    guard let summary = playback.value[purchase.id] else { return nil }
                    return PurchaseListeningEntry(purchase: purchase, title: titles.value[purchase.id] ?? "未命名作品",
                                                  seconds: summary.seconds,
                                                  lastListened: summary.lastListened, thresholds: thresholds)
                }
                ReviewCalendarPlayback { play in
                    ledger(entries, play: play)
                }
                if failedCount > 0 {
                    Text("\(failedCount) 部作品的本地购入资料读取失败。")
                        .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }
            } else {
                ProgressView("正在汇总预算…").frame(maxWidth: .infinity)
            }
        }
        .task(id: snapshots) {
            guard !receivesPreparedPurchases else { return }
            guard let loaded = await PreparedPurchaseRecords.load(snapshots), !Task.isCancelled else { return }
            localPurchases = loaded
        }
        .alert("播放队列", isPresented: Binding(get: { queueError != nil }, set: { if !$0 { queueError = nil } })) {
            Button("好", role: .cancel) { queueError = nil }
        } message: { Text(queueError ?? "") }
        .sheet(item: $goalEdit) { edit in
            PurchaseListeningGoalEditor(edit: edit, works: works)
                .presentationDetents([.height(640), .large]).presentationDragIndicator(.visible)
        }
        .prepareObserved(titles, input: TitleInput(ids: purchasedWorkIDs, showCodes: showWorkCodes)) { [purchasedWorks, showWorkCodes] in
            purchasedWorks.reduce(into: [UUID: String]()) { result, work in
                let title = work.presentedTitle(showCode: showWorkCodes)
                result[work.id] = title.isEmpty ? "未命名作品" : title
            }
        }
        .onChange(of: showsSearch, initial: true) { _, active in
            searchFocused = active
            if !active { query = "" }
        }
        .onChange(of: query) { currentPage = 1 }
        .onChange(of: itemsPerPage) { currentPage = 1 }
        .prepareObserved(searchIndex, input: showsSearch ? purchasedWorkIDs : []) { [purchasedWorks, showsSearch] in
            guard showsSearch else { return [:] }
            var index = CollectionSearch.index(works: purchasedWorks)
            for work in purchasedWorks {
                let code = WorkSalesIdentityStore.identity(for: work)?.code ?? ""
                index[work.id] = LibraryWorkInfo.searchText((index[work.id] ?? "") + "\n" + code)
            }
            return index
        }
        .prepareObserved(playback, input: purchasedWorkIDs) { [purchasedWorks] in
            purchasedWorks.reduce(into: [UUID: WorkListeningHistory]()) { result, work in
                let tracks = WorkVisibility.visibleTracks(in: work)
                result[work.id] = WorkListeningStore.history(work, tracks: tracks, includesDays: false)
            }
        }
    }

    private struct TitleInput: Equatable {
        let ids: [UUID]
        let showCodes: Bool
    }

    @ViewBuilder private func ledger(_ entries: [PurchaseListeningEntry], play: @escaping (UUID) -> Void) -> some View {
        let goalMatches = entries.filter { goal.matches($0, in: unit) }
        let category = goalMatches.filter { status.matches($0) }
        let needle = LibraryWorkInfo.searchText(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let visible = needle.isEmpty ? category : category.filter { entry in
            LibraryWorkInfo.searchText(entry.title).contains(needle)
                || entry.purchase.info.searchableFields.contains(needle)
                || searchIndex.value[entry.id]?.contains(needle) == true
        }
        let page = BrowsePage(sort.ordered(visible), page: currentPage, size: itemsPerPage)
        summary(entries)
        DLsiteMonthlyBudgetRow(showingSettings: $showsSettings, showsAverage: $showsAverage, showsCompletion: $showsCompletion, combinesMetrics: true)
        if showsSearch {
            RosterSearchField(prompt: "搜索作品资料、角色", query: $query, focus: $searchFocused)
        }
        filterRow(selectedCount: visible.count)
            .id(Self.cardsTop)
            .onChange(of: page.count) { currentPage = min(currentPage, page.count) }
        if visible.isEmpty && !needle.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if visible.isEmpty {
            ContentUnavailableView(entries.isEmpty ? "暂无购入记录" : "没有符合筛选的作品",
                                   systemImage: entries.isEmpty ? "bag" : "line.3.horizontal.decrease")
        } else {
            let items = page.items
            let columns = typeSize.isAccessibilitySize ? 1 : 2
            // Measure expanded cards in full so the scroll view includes the final row.
            VStack(spacing: layout.visual(12)) {
                ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                    let end = min(start + columns, items.count)
                    HStack(alignment: .top, spacing: layout.visual(12)) {
                        ForEach(items[start..<end]) { entry in
                            Group {
                                if isEditingGoals {
                                    Button {
                                        goalEdit = PurchaseListeningGoalEdit(entry: entry, category: status.rawValue,
                                                                             visibleIDs: Set(visible.map(\.id)),
                                                                             categoryIDs: Set(category.map(\.id)), allIDs: Set(entries.map(\.id)))
                                    } label: {
                                        PurchaseListeningCard(entry: entry, isEditing: true, collapsed: collapsed, showsAverage: showsAverage)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("编辑这部作品的收听目标")
                                } else {
                                    PurchaseListeningCard(entry: entry, isEditing: false, collapsed: collapsed, showsAverage: showsAverage,
                                                         play: { play(entry.id) },
                                                         enqueue: {
                                                             if let work = works.first(where: { $0.id == entry.id }) {
                                                                 queueError = player.enqueueWork(work)
                                                             }
                                                         })
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity)
                        }
                        if end - start < columns {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 0)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            BrowsePager(page: Binding(get: { page.number }, set: {
                currentPage = $0
                scrollToCards()
            }), count: page.count)
        }
    }

    private func summary(_ entries: [PurchaseListeningEntry]) -> some View {
        var paid = Decimal.zero
        var seconds = 0.0
        var achieved = 0
        var total = 0
        for entry in entries {
            paid += entry.price
            seconds += entry.seconds
            if showsCompletion, let progress = entry.goalProgress(in: unit) {
                total += 1
                if progress.isAchieved { achieved += 1 }
            }
        }
        let metrics = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: layout.visual(10)))
            : AnyLayout(HStackLayout(alignment: .center, spacing: layout.visual(14)))
        return VStack(alignment: .leading, spacing: layout.visual(12)) {
            metrics {
                summaryMetric("总价值", value: unit.money(paid))
                if !typeSize.isAccessibilitySize {
                    Rectangle().fill(theme.palette.secondaryText.opacity(0.23))
                        .frame(width: 1, height: layout.visual(39)).accessibilityHidden(true)
                }
                summaryMetric("累计收听", value: ListeningHistory.reviewDuration(seconds))
            }
            if showsCompletion {
                completionRow(achieved: achieved, total: total)
                    .padding(.top, layout.visual(8))
            }
        }
        .padding(.horizontal, layout.visual(20))
        .padding(.vertical, layout.visual(16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeGlass(showsFlowers: false)
    }

    private func completionRow(achieved: Int, total: Int) -> some View {
        let fraction = total > 0 ? Double(achieved) / Double(total) : 0
        let percentage = total > 0 ? "\(achieved * 100 / total)%" : "—"
        let accent = theme.palette.accent
        return VStack(spacing: layout.visual(6)) {
            HStack(spacing: layout.visual(10)) {
                Text(percentage)
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(accent)
                    .fixedSize()
                Capsule()
                    .fill(accent.opacity(0.12))
                    .frame(height: layout.visual(12))
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(LinearGradient(colors: [accent.opacity(0.55), accent],
                                                          startPoint: .leading, endPoint: .trailing))
                                .frame(width: geometry.size.width * fraction)
                        }
                    }
            }
            HStack(alignment: .firstTextBaseline, spacing: layout.visual(8)) {
                Text("目标完成率")
                Spacer(minLength: 0)
                if total > 0 {
                    Text("\(achieved)/\(total) 部").monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(theme.palette.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("目标完成率")
        .accessibilityValue(total > 0 ? "\(total) 部中有 \(achieved) 部达标，\(percentage)" : "暂无可计算的目标")
    }

    private func summaryMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: layout.visual(4)) {
            Text(title).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(theme.palette.accent)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func filterRow(selectedCount: Int) -> some View {
        RosterControlsRow(keepsSingleLine: true) {
            HStack(spacing: layout.visual(6)) {
                ForEach(PurchaseListeningStatus.allCases) { option in
                    statusButton(option, count: selectedCount)
                }
            }
        } tools: {
            HStack(spacing: 0) {
                Button { collapsed.toggle() } label: {
                    RosterToolIcon(symbol: collapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                                   subdued: true, hitWidth: AppLayout.interactionHeight)
                }
                .accessibilityLabel(collapsed ? "展开卡片" : "收缩卡片")
                .buttonStyle(.plain)
                sortButton
                Button { showsGoalFilter = true } label: {
                    RosterToolIcon(symbol: "line.3.horizontal.decrease", active: goal != .all,
                                   subdued: true, hitWidth: AppLayout.interactionHeight)
                }
                .accessibilityLabel("目标筛选")
                .accessibilityValue(goal.rawValue)
                .compactOptionPopoverAnchor(isPresented: $showsGoalFilter) {
                    CompactOptionPopover(rowCount: PurchaseListeningGoalFilter.allCases.count) {
                        ForEach(PurchaseListeningGoalFilter.allCases) { option in
                            CompactOptionRow(title: option.rawValue, selected: goal == option) {
                                goal = option
                                currentPage = 1
                                showsGoalFilter = false
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var sortButton: some View {
        Button { showsSort.toggle() } label: {
            RosterToolIcon(symbol: "arrow.up.arrow.down", active: sort.metric != .imported || sort.ascending,
                           subdued: true, hitWidth: AppLayout.interactionHeight)
        }
        .accessibilityLabel("作品排序")
        .accessibilityValue(sort.metric.rawValue + (sort.ascending ? "升序" : "降序"))
        .compactOptionPopoverAnchor(isPresented: $showsSort) {
            CompactOptionPopover(rowCount: PurchaseListeningSort.Metric.allCases.count + 2, dividerCount: 1) {
                ForEach(PurchaseListeningSort.Metric.allCases, id: \.self) { metric in
                    CompactOptionRow(title: metric.rawValue, selected: sort.metric == metric) {
                        if sort.metric != metric { sort.ascending = metric == .title }
                        sort.metric = metric
                        currentPage = 1
                        showsSort = false
                    }
                }
                CompactOptionDivider()
                ForEach([true, false], id: \.self) { ascending in
                    CompactOptionRow(title: ascending ? "升序" : "降序", selected: sort.ascending == ascending) {
                        sort.ascending = ascending
                        currentPage = 1
                        showsSort = false
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func statusButton(_ option: PurchaseListeningStatus, count: Int) -> some View {
        let selected = status == option
        let ink = selected ? theme.palette.accent : theme.palette.secondaryText
        return Button {
            status = option
            currentPage = 1
        } label: {
            HStack(spacing: layout.visual(4)) {
                Text(option.rawValue).font(.caption.weight(selected ? .semibold : .medium))
                if selected {
                    Text(count.formatted()).font(.caption2.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, layout.visual(4)).background(ink.opacity(0.10), in: Capsule())
                }
            }
            .foregroundStyle(ink)
            .lineLimit(1)
            .modifier(RosterSummaryFrame(active: selected))
            .frame(minHeight: AppLayout.interactionHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.rawValue)
        .accessibilityValue(selected ? "\(count) 部作品" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PurchaseListeningTools: View {
    @Binding var isEditing: Bool
    @Binding var showsSearch: Bool
    @Binding var showsSettings: Bool
    @Environment(\.appLayout) private var layout

    var body: some View {
        HStack(spacing: layout.visual(2)) {
            tools
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var tools: some View {
        Button { showsSearch.toggle() } label: {
            RosterToolIcon(symbol: showsSearch ? "xmark" : "magnifyingglass", active: showsSearch)
        }
        .accessibilityLabel(showsSearch ? "关闭搜索" : "搜索作品资料、角色")

        Button { isEditing.toggle() } label: {
            RosterToolIcon(symbol: isEditing ? "checkmark" : "pencil", active: isEditing)
        }
        .accessibilityLabel(isEditing ? "完成编辑" : "编辑收听目标")

        Button { showsSettings = true } label: {
            RosterToolIcon(symbol: "gearshape")
        }
        .accessibilityLabel("预算设置")
    }
}

private struct PurchaseListeningGoalEdit: Identifiable {
    let entry: PurchaseListeningEntry
    let category: String
    let visibleIDs: Set<UUID>
    let categoryIDs: Set<UUID>
    let allIDs: Set<UUID>
    var id: UUID { entry.id }
}

private struct PurchaseListeningGoalEditor: View {
    let edit: PurchaseListeningGoalEdit
    let works: [Work]
    @Environment(\.purchaseUnit) private var unit
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @State private var scope: Scope?
    @State private var selectedKind: PurchaseListeningGoal.Kind?

    private var kind: PurchaseListeningGoal.Kind {
        selectedKind ?? edit.entry.purchase.listeningGoal?.targetKind ?? .cost
    }

    private enum Scope { case visible, category, global }

    var body: some View {
        let saved = edit.entry.purchase.listeningGoal
        let matchingGoal = saved.flatMap { $0.targetKind == kind ? $0 : nil }
        let goalUnit = kind == .cost ? matchingGoal.map { PurchaseUnit(code: $0.unit) } ?? unit : unit
        let initial = matchingGoal.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? ""
        DLsiteWatchAmountPad(title: "收听目标", unit: kind == .cost ? "\(goalUnit.code)/h" : "分钟", initial: initial,
                             emptyHint: "清空后保存可移除所选范围内的目标。") {
            VStack(alignment: .leading, spacing: layout.visual(12)) {
                Text(edit.entry.title).workNamePrivacy().font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Picker("目标类型", selection: Binding(get: { kind }, set: { selectedKind = $0 })) {
                    ForEach(PurchaseListeningGoal.Kind.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(.bottom, layout.visual(8))
        } supplement: {
            VStack(alignment: .leading, spacing: layout.visual(10)) {
                VStack(spacing: 0) {
                    scopeRow(.visible, title: "应用当前筛选结果", detail: "\(edit.visibleIDs.count) 部")
                    Divider()
                    scopeRow(.category, title: "应用当前类别", detail: "\(edit.category) · \(edit.categoryIDs.count) 部")
                    Divider()
                    scopeRow(.global, title: "应用全局", detail: "\(edit.allIDs.count) 部")
                }
                .padding(.horizontal, layout.visual(6))
                .background { HomeSettingsCardSurface(radius: layout.visual(14)) }
                if scope == nil {
                    Text("仅应用当前作品").font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, layout.visual(8))
        } onSave: { value in
            let ids: Set<UUID> = switch scope {
            case .visible: edit.visibleIDs
            case .category: edit.categoryIDs
            case .global: edit.allIDs
            case nil: [edit.entry.id]
            }
            let targets = works.filter { ids.contains($0.id) }
            guard targets.count == ids.count else { throw WorkInfoEditing.EditError.changed }
            try PurchaseListeningGoal.save(value, kind: kind, unit: goalUnit, for: targets, in: context)
        }
        .id(kind)
    }

    private func scopeRow(_ option: Scope, title: String, detail: String) -> some View {
        let selected = scope == option
        return Button { scope = selected ? nil : option } label: {
            HStack(spacing: layout.visual(8)) {
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Text(detail).font(.caption).foregroundStyle(theme.palette.secondaryText)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? theme.palette.accent : theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, layout.visual(8))
            .frame(minHeight: AppLayout.interactionHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PurchaseListeningCard: View {
    let entry: PurchaseListeningEntry
    let isEditing: Bool
    let collapsed: Bool
    let showsAverage: Bool
    var play: (() -> Void)?
    var enqueue: (() -> Void)?
    @State private var showsCoverActions = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.purchaseUnit) private var unit
    @Environment(LibraryNavigation.self) private var navigation

    @ScaledMetric(relativeTo: .subheadline) private var titleSize = 14.0
    @ScaledMetric(relativeTo: .title3) private var costScale: CGFloat = 1

    var body: some View {
        let radius = layout.visual(18)
        VStack(alignment: .leading, spacing: 0) {
            if isEditing {
                cover
            } else {
                cover
                    .workPlaybackCardGesture(open: openWork, showActions: { showsCoverActions = true })
                    .compactOptionPopoverAnchor(isPresented: $showsCoverActions) {
                        CompactOptionPopover(rowCount: 2, width: 210) {
                            CompactOptionRow(title: "快速播放", symbol: "play.fill") {
                                showsCoverActions = false
                                play?()
                            }
                            CompactOptionRow(title: "加入播放队列", symbol: "text.badge.plus") {
                                showsCoverActions = false
                                enqueue?()
                            }
                        }
                    }
            }
            if isEditing {
                details
            } else {
                Button(action: openWork) { details.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .foregroundStyle(theme.palette.primaryText)
        .homeGlass(radius: radius, showsFlowers: false)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: radius)
                    .fill(.ultraThinMaterial)
                    .opacity(theme == .day ? 0.30 : 0.36)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius).strokeBorder(theme.palette.accent, lineWidth: 2)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isEditing {
                Image(systemName: "pencil")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText)
                    .padding(layout.visual(7))
                    .background(theme.palette.surface, in: Circle())
                    .padding(layout.visual(8))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func openWork() {
        navigation.path.append(LibraryRoute.work(entry.id))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: layout.visual(8)) {
            if !collapsed {
                VStack(spacing: layout.visual(6)) {
                    metric("实付", symbol: "creditcard", value: unit.money(entry.price))
                    metric("收听", symbol: "headphones", value: ListeningHistory.reviewDuration(entry.seconds))
                }
                .padding(layout.visual(8))
                .background(theme.palette.surface.opacity(theme == .day ? 0.30 : 0.18),
                            in: RoundedRectangle(cornerRadius: layout.visual(12)))
                if showsAverage { hourlyCostRow }
                Divider()
            }
            if let goal = entry.purchase.listeningGoal {
                goalRow(goal)
            } else {
                Text(isEditing ? "设置目标" : "未设目标")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isEditing ? theme.palette.accent : theme.palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, layout.visual(12))
        .padding(.vertical, layout.visual(8))
    }

    private var cover: some View {
        LocalArtwork(url: entry.purchase.info.cover)
            .aspectRatio(4 / 3, contentMode: .fit)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .bottom) {
                Text(entry.title)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                .workNamePrivacy()
                .font(.system(size: layout.text(titleSize, minimum: 13),
                              weight: layout.prefersLighterInk ? .medium : .semibold, design: .serif))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, layout.visual(8))
                .padding(.vertical, layout.visual(5))
                .background(theme.palette.accent.opacity(0.24))
                .background(theme.palette.surface.opacity(0.74))
                .allowsHitTesting(false)
            }
    }

    private var hourlyCostRow: some View {
        let value = PurchaseStatistics.roundedAverage(entry.hourlyCost).map { unit.money($0) + "/h" }
        return HStack(alignment: .firstTextBaseline) {
            Text("小时均价").font(.caption).foregroundStyle(theme.palette.secondaryText)
            Spacer(minLength: layout.visual(4))
            Text(value ?? "-")
                .font(.system(size: layout.text(18, minimum: 16, dynamicScale: costScale),
                              weight: layout.prefersLighterInk ? .medium : .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(theme.palette.accent)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("小时均价 " + (value ?? "暂无"))
    }

    private func goalRow(_ goal: PurchaseListeningGoal) -> some View {
        let progress = entry.goalProgress(in: unit)
        let message: String
        if let progress {
            if progress.isAchieved { message = "已达标" }
            else if progress.remainingSeconds == 0 { message = "待首次收听" }
            else {
                let duration = ListeningHistory.reviewDuration(ceil(progress.remainingSeconds / 60) * 60)
                message = entry.seconds > 0 ? "再听 " + duration : "听满 " + duration
            }
        } else {
            message = goal.targetKind == .cost && goal.unit != unit.code ? "目标单位不同" : "目标暂不可用"
        }
        return VStack(alignment: .leading, spacing: layout.visual(3)) {
            Text(message).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text("目标 " + goal.targetLabel)
                .font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(layout.visual(8))
        .background {
            let shape = RoundedRectangle(cornerRadius: layout.visual(12))
            ZStack {
                shape.fill(theme.palette.surface.opacity(theme == .day ? 0.30 : 0.18))
                if let progress {
                    goalBackground(fraction: progress.fraction)
                }
            }
            .clipShape(shape)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(progress.map { "\(Int(($0.fraction * 100).rounded(.down)))%" } ?? "")
    }

    private func goalBackground(fraction: Double) -> some View {
        let accent = theme.palette.accent
        return GeometryReader { geometry in
            LinearGradient(colors: [accent.opacity(0.14), accent.opacity(theme == .day ? 0.34 : 0.28)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geometry.size.width * fraction)
        }
    }

    private func metric(_ title: String, symbol: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: layout.visual(4)) {
            Image(systemName: symbol).frame(width: 14).accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().fontWeight(.medium)
                .foregroundStyle(theme.palette.primaryText)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(theme.palette.secondaryText)
        .accessibilityElement(children: .combine)
    }
}
