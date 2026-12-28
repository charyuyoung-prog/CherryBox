import SwiftUI
import SwiftData

struct LibraryIndexVisible: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// 分组和组内排序都使用名片或作品行实际显示的名称。
nonisolated struct LibraryIndexName: Comparable {
    let original: String
    let key: String
    let initial: String

    init(_ displayName: String) {
        original = displayName
        let text = String(displayName.drop(while: { !$0.isLetter && !$0.isNumber }))
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let folded = latin.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .uppercased()
        key = folded.filter { $0.isLetter || $0.isNumber }
        if let first = key.first, first.isASCII && first.isLetter {
            initial = String(first)
        } else {
            initial = "#"
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        let order = lhs.key.compare(rhs.key, options: [.numeric, .literal])
        return order == .orderedSame ? lhs.original < rhs.original : order == .orderedAscending
    }
}

struct LibraryIndexView: View {
    private enum Anchor: Hashable { case filters, group(String) }
    private enum Scope: String, CaseIterable { case works = "作品", characters = "角色" }
    private enum Grouping: String, CaseIterable { case name = "A-Z", cv = "CV", circle = "社团" }

    private struct WorkInput: Equatable {
        let snapshot: HomeGreetingCatalog.Snapshot
        let name: String
    }

    private struct Row: Identifiable {
        let id: TrashBatchItem.ID
        let name: String
        let image: URL?
        let actors: [String]
        let circles: [String]
    }

    private struct Group: Identifiable {
        let id: String
        let rows: [Row]
        var anchor: Anchor { .group(id) }
    }

    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(LibraryNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil },
           sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @AppStorage(WorkNamePrivacy.key) private var hidesWorkNames = false
    @State private var inputs = ObservedPreparation<[WorkInput]>([])
    @State private var people = PreparedPeople()
    @State private var catalog: HomeGreetingCatalog.Result?
    @State private var workRows: [Row] = []
    @State private var groups: [Group] = []
    @State private var matchingGroups: [Group] = []
    @State private var query = ""
    @State private var isVisible = false
    @State private var scrolledDown = false
    @FocusState private var searchFocused: Bool
    @State private var scope = Scope.works
    @State private var grouping = Grouping.name
    @State private var managing = false
    @State private var selected: Set<TrashBatchItem.ID> = []
    @State private var available: Set<TrashBatchItem.ID> = []
    @State private var pending: [Row] = []
    @State private var reviewing = false
    @State private var confirmsTrash = false
    @State private var result: String?

    var body: some View {
        let visibleWorks = works
        return ScrollViewReader { scroll in
            VStack(spacing: 0) {
                actions
                ScrollView {
                    VStack(alignment: .leading, spacing: adaptive.visual(grouping == .name ? 16 : 24)) {
                        VStack(spacing: adaptive.visual(12)) {
                            CollectionSearchField(prompt: "搜索名称、CV、社团", query: $query, focus: $searchFocused)
                            controls
                        }
                        .id(Anchor.filters)
                        .onGeometryChange(for: Bool.self) { geometry in
                            geometry.frame(in: .named("libraryIndexViewport")).minY < -1
                        } action: {
                            scrolledDown = $0
                        }
                        if catalog == nil || (scope == .characters && !people.ready) {
                            ProgressView("正在整理索引…")
                        } else if matchingGroups.isEmpty {
                            Text(query.isEmpty ? "暂无\(scope.rawValue)" : "没有匹配结果")
                                .foregroundStyle(theme.palette.secondaryText)
                        } else {
                            ForEach(matchingGroups, id: \.anchor) { group in
                                groupView(group).id(group.anchor)
                            }
                        }
                    }
                    .padding(.horizontal, adaptive.pageInset)
                    .padding(.vertical, adaptive.visual(12))
                }
                .coordinateSpace(name: "libraryIndexViewport")
                .scrollDismissesKeyboard(.interactively)
                .overlay(alignment: .trailing) {
                    if showsLetterIndex && !searchFocused {
                        LibraryLetterIndex(letters: matchingGroups.map(\.id)) { letter in
                            scroll.scrollTo(Anchor.group(letter), anchor: .top)
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if scrolledDown && !searchFocused { topButton(scroll) }
                }
                .onChange(of: scope) { scroll.scrollTo(Anchor.filters, anchor: .top) }
                .onChange(of: grouping) { scroll.scrollTo(Anchor.filters, anchor: .top) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if managing { selectionBar }
        }
        .modifier(PlayerSheetBackground())
        .foregroundStyle(theme.palette.primaryText)
        .tint(theme.palette.accent)
        .toolbar(.hidden, for: .navigationBar)
        .preference(key: LibraryIndexVisible.self, value: isVisible)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .navigationDestination(isPresented: $reviewing) {
            confirmationPage
        }
        .alert("批量管理结果", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("好", role: .cancel) { result = nil }
        } message: { Text(result ?? "") }
        .prepareObserved(inputs, input: visibleWorks.map(\.persistentModelID)) { [visibleWorks] in
            visibleWorks.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }
                .map { WorkInput(snapshot: .init($0), name: $0.displayTitle) }
        }
        .task(id: inputs.value) { await load(inputs.value) }
        .preparePeople(people, automatic: catalog?.automatic ?? [], sources: catalog?.sources ?? [], profiles: profiles)
        .onChange(of: people.entries) { if scope == .characters { updateGroups() } }
        .onChange(of: scope) { selected = []; updateGroups() }
        .onChange(of: grouping) { updateGroups() }
        .onChange(of: query) { filterGroups() }
    }

    private var actions: some View {
        HStack(spacing: adaptive.visual(8)) {
            Button { dismiss() } label: { actionSymbol("chevron.left") }
                .accessibilityLabel("返回")
            Spacer(minLength: 8)
            if managing && !selected.isEmpty {
                Button {
                    searchFocused = false
                    var remaining = selected
                    pending = groups.flatMap(\.rows).filter { remaining.remove($0.id) != nil }
                    reviewing = !pending.isEmpty
                } label: {
                    actionSymbol("arrow.right")
                }
                .accessibilityLabel("核对移入回收站名单")
            }
            Button {
                searchFocused = false
                if managing { stopSelecting() } else { managing = true }
            } label: {
                actionSymbol(managing ? "xmark" : "checklist")
            }
            .accessibilityLabel(managing ? "退出批量管理" : "批量管理")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, adaptive.pageInset - adaptive.visual(8))
        .overlay {
            PageTitleLabel(title: "索引与批量管理")
                .padding(.horizontal, adaptive.pageInset + AppLayout.interactionHeight * 2)
                .minimumScaleFactor(0.8)
                .allowsHitTesting(false)
        }
    }

    private func actionSymbol(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol)
            .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
            .contentShape(Rectangle())
    }

    private var confirmationPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(pending) { row in
                    if row.id != pending.first?.id {
                        Rectangle().fill(theme.palette.border).frame(height: 1)
                            .padding(.horizontal, adaptive.visual(12))
                    }
                    HStack(spacing: adaptive.visual(12)) {
                        LocalArtwork(url: row.image, maximumPixels: 144)
                            .frame(width: adaptive.visual(56), height: adaptive.visual(56))
                            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                            Text(row.name).workNamePrivacy(applies: scope == .works)
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            if !row.actors.isEmpty {
                                Text(row.actors.joined(separator: "、"))
                                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, adaptive.visual(16))
                    .padding(.vertical, adaptive.visual(10))
                }
            }
            .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
            .padding(.horizontal, adaptive.pageInset)
            .padding(.vertical, adaptive.visual(12))
            .playbackContentPadding()
        }
        .modifier(PlayerSheetBackground())
        .foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("核对名单（" + String(pending.count) + "）")
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { confirmsTrash = true } label: { PageActionSymbol(symbol: "checkmark") }
                    .accessibilityLabel("确认移入回收站")
                    .disabled(pending.isEmpty)
            }
        }
        .alert("移入回收站？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) { confirmsTrash = false }
            Button("移入回收站", role: .destructive) { reviewing = false; moveSelection() }
        } message: {
            if scope == .works {
                Text("将 \(pending.count) 部作品移入回收站。失去最后一个主演故事的角色会一同从花名册移除。仍在其他故事担任主演的角色及其整理会保留。源文件保留，30 天内可恢复。")
            } else {
                Text("将 \(pending.count) 位角色移入回收站。关联作品及源文件保留，30 天内可恢复。")
            }
        }
    }

    private var selectionBar: some View {
        PlaylistSelectionBar(count: selected.count, total: available.count,
                             unit: scope == .works ? "部" : "位") {
            selected = $0 ? available : []
        }
        .disabled(available.isEmpty)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            choice("对象", selection: $scope, options: Scope.allCases)
            Divider().overlay(theme.palette.border).padding(.horizontal, adaptive.visual(12))
            choice("分组", selection: $grouping, options: Grouping.allCases)
        }
        .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
    }

    private func choice<Value: RawRepresentable & Hashable>(_ label: String, selection: Binding<Value>,
                                                            options: [Value]) -> some View where Value.RawValue == String {
        HStack {
            Text(label).font(.subheadline)
            Spacer(minLength: 8)
            SettingsSegmentedControl(selection: selection, values: options, title: { $0.rawValue },
                                     accessibilityTitle: { $0.rawValue }, label: label, fontSize: 13)
                .frame(maxWidth: 220)
        }
        .padding(.horizontal, adaptive.visual(16))
        .frame(minHeight: AppLayout.interactionHeight)
    }

    private var showsLetterIndex: Bool {
        grouping == .name && showsGroupHeadings && matchingGroups.count > 1
    }

    private func topButton(_ scroll: ScrollViewProxy) -> some View {
        Button {
            searchFocused = false
            scroll.scrollTo(Anchor.filters, anchor: .top)
        } label: {
            PageActionSymbol(symbol: "arrow.up.to.line")
                .frame(width: 46, height: 46)
                .background {
                    if #available(iOS 26.0, *) {
                        Color.clear.glassEffect(.regular.tint(theme.palette.accent.opacity(0.14)), in: Circle())
                    } else {
                        Circle().fill(.ultraThinMaterial)
                            .overlay { Circle().fill(theme.palette.accent.opacity(0.14)) }
                            .overlay { Circle().strokeBorder(.white.opacity(0.42), lineWidth: 0.6) }
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("回到顶部")
        .padding(.trailing, adaptive.pageInset)
        .padding(.bottom, adaptive.visual(12))
    }

    private var showsGroupHeadings: Bool {
        scope != .works || grouping != .name || !hidesWorkNames
    }

    private func groupView(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            if showsGroupHeadings {
                Text(group.id)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            LazyVStack(spacing: 0) {
                ForEach(group.rows) { row in
                    if row.id != group.rows.first?.id {
                        Rectangle().fill(theme.palette.border)
                            .frame(height: 1).padding(.horizontal, adaptive.visual(12))
                    }
                    Button { activate(row.id) } label: { rowLabel(row) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected.contains(row.id) ? .isSelected : [])
                }
            }
            .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
        }
    }

    private func rowLabel(_ row: Row) -> some View {
        HStack(spacing: adaptive.visual(12)) {
            if scope == .works {
                CollectionWorkLabel(title: row.name, cover: row.image, titleStyle: .subheadline)
            } else {
                LocalArtwork(url: row.image, maximumPixels: 144)
                    .frame(width: adaptive.visual(56), height: adaptive.visual(56))
                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                    .accessibilityHidden(true)
                Text(row.name).font(.subheadline).lineLimit(2)
                    .padding(.vertical, adaptive.visual(8))
                Spacer(minLength: 8)
            }
            if managing {
                let checked = selected.contains(row.id)
                CollectionSelectionMark(selected: checked)
                    .foregroundStyle(checked ? theme.palette.accent : theme.palette.secondaryText)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, adaptive.visual(16))
        .lineSpacing(adaptive.visual(4))
        .padding(.vertical, adaptive.visual(10))
        .frame(minHeight: AppLayout.interactionHeight)
        .contentShape(Rectangle())
    }

    private func activate(_ id: TrashBatchItem.ID) {
        if managing {
            if selected.remove(id) == nil { selected.insert(id) }
            return
        }
        switch id {
        case .work(let id): navigation.path.append(.work(id))
        case .character(let id):
            if let entry = people.entries.first(where: { $0.id == id }) { navigation.openPerson(entry) }
        }
    }

    private func load(_ request: [WorkInput]) async {
        let loaded = await HomeGreetingCatalog.shared.load(request.map(\.snapshot))
        guard !Task.isCancelled, request == inputs.value else { return }
        let sources = Dictionary(uniqueKeysWithValues: loaded.sources.map { ($0.id, $0) })
        workRows = request.map { input in
            let id = input.snapshot.id
            let source = sources[id]
            return Row(id: .work(id), name: input.name, image: source?.overview.cover,
                       actors: source.map { WorkCV.names(overview: $0.overview, customCV: $0.customCV, customCVAliases: $0.customCVAliases) } ?? [],
                       circles: source.map {
                           let names = LibraryWorkInfo.circleNames(in: $0.overview)
                           return names.isEmpty ? WorkCV.split($0.overview.effectiveFields["サークル"] ?? "") : names
                       } ?? [])
        }
        catalog = loaded
        updateGroups()
    }

    private func updateGroups() {
        let circles = Dictionary(uniqueKeysWithValues: workRows.compactMap { row -> (UUID, [String])? in
            guard case .work(let id) = row.id else { return nil }
            return (id, row.circles)
        })
        let rows: [Row] = scope == .works ? workRows : people.entries.map { entry in
            let ownActors = WorkCV.split(entry.actor)
            let relatedCircles = entry.workIDs.flatMap { circles[$0] ?? [] }
            return Row(id: .character(entry.id), name: entry.name, image: entry.photoURL ?? entry.cover,
                       actors: ownActors + entry.creditedActors,
                       circles: relatedCircles.isEmpty ? WorkCV.split(entry.circle) : relatedCircles)
        }
        available = Set(rows.map(\.id))
        selected.formIntersection(available)
        var grouped: [String: [Row]] = [:]
        let indexed = rows.map { (row: $0, name: LibraryIndexName($0.name)) }
        for (row, name) in indexed.sorted(by: { $0.name < $1.name }) {
            let headings: [String]
            switch grouping {
            case .name:
                headings = [name.initial]
            case .cv: headings = row.actors.isEmpty ? ["未填写 CV"] : row.actors
            case .circle: headings = row.circles.isEmpty ? ["未填写社团"] : row.circles
            }
            for heading in Set(headings) { grouped[heading, default: []].append(row) }
        }
        groups = grouped.keys.sorted {
            if $0 == "#" { return false }
            if $1 == "#" { return true }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }.map { Group(id: $0, rows: grouped[$0] ?? []) }
        filterGroups()
    }

    private func filterGroups() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matchingGroups = needle.isEmpty ? groups : groups.compactMap { group in
            let rows = group.rows.filter {
                $0.name.localizedStandardContains(needle)
                    || $0.actors.contains { $0.localizedStandardContains(needle) }
                    || $0.circles.contains { $0.localizedStandardContains(needle) }
            }
            return rows.isEmpty ? nil : Group(id: group.id, rows: rows)
        }
    }

    private func stopSelecting() {
        managing = false
        selected = []
        pending = []
    }

    private func moveSelection() {
        var completed = 0
        let peopleByID = Dictionary(uniqueKeysWithValues: people.entries.map { ($0.id, $0) })
        let sources = Dictionary(uniqueKeysWithValues: (catalog?.sources ?? []).map { ($0.id, $0.overview) })
        let rowsByID = Dictionary(workRows.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for row in pending {
            let id = row.id
            var name = scope == .works ? (hidesWorkNames ? "作品" : rowsByID[id] ?? "作品") : "角色"
            do {
                switch id {
                case .work(let workID):
                    guard let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == workID })).first,
                          !work.isDeleted, !work.isHidden, work.trashedAt == nil, let overview = sources[workID] else {
                        throw WorkTitleError.unavailable
                    }
                    try player.releaseMedia(for: workID, message: "作品已移入回收站")
                    try WorkTrashStore.move(work, overview: overview, in: context)
                    player.applyVisibility()
                case .character(let personID):
                    guard let entry = peopleByID[personID] else { throw PickProfileError.unavailable }
                    name = entry.name
                    try PickTrashStore.move(entry, in: context)
                }
                selected.remove(id)
                completed += 1
            } catch {
                result = "已移入 \(completed) 项。处理「\(name)」时停止。\(error.localizedDescription)"
                pending = []
                return
            }
        }
        stopSelecting()
        result = "已将 \(completed) 项移入回收站。"
    }
}

/// 整条索引共用一次触摸，手指移出窄条时仍按纵坐标定位。
private struct LibraryLetterIndex: View {
    let letters: [String]
    let jump: (String) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var adaptive
    @GestureState private var tracking = false
    @State private var current: String?

    var body: some View {
        GeometryReader { geometry in
            let count = max(1, letters.count)
            let height = min(geometry.size.height, CGFloat(count) * adaptive.visual(24))
            let step = height / CGFloat(count)
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: min(13, step * 0.8), weight: .semibold))
                        .foregroundStyle(current == letter ? theme.palette.surface : theme.palette.accent)
                        .frame(width: 28, height: step)
                        .background {
                            if current == letter { Circle().fill(theme.palette.accent) }
                        }
                        .accessibilityLabel("跳到\(letter)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { jump(letter) }
                }
            }
            .padding(.vertical, adaptive.visual(6))
            .background(.regularMaterial, in: Capsule())
            .frame(width: AppLayout.interactionHeight)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, active, _ in active = true }
                .onChanged { value in
                    let y = value.location.y - adaptive.visual(6)
                    let index = min(count - 1, max(0, Int(y / max(1, step))))
                    guard letters.indices.contains(index), current != letters[index] else { return }
                    current = letters[index]
                    jump(letters[index])
                })
            .onChange(of: tracking) { if !tracking { current = nil } }
            .sensoryFeedback(.selection, trigger: current) { _, next in next != nil }
            .overlay(alignment: .topTrailing) {
                if let current, let index = letters.firstIndex(of: current) {
                    Text(current)
                        .font(.title.weight(.semibold))
                        .frame(width: 46, height: 46)
                        .background(.regularMaterial, in: Circle())
                        .offset(x: -AppLayout.interactionHeight,
                                y: adaptive.visual(6) + (CGFloat(index) + 0.5) * step - 23)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: AppLayout.interactionHeight)
        .padding(.vertical, adaptive.visual(66))
    }
}
