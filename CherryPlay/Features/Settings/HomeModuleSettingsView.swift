import SwiftUI
import SwiftData

/// 统一管理首页模块；保存后生效，取消保留原顺序、开关和已有编辑内容。
struct HomeModuleSettingsView: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeModulePreferences.key) private var saved = ""
    @AppStorage(HomeModulePreferences.hiddenKey) private var savedHidden = ""
    @AppStorage(HomeHeaderPreferences.enabledKey) private var savedHeaderEnabled = true
    @State private var headerEnabled = true
    @AppStorage(HomeFrequentWorksPreferences.key) private var savedFrequent = ""
    @State private var frequentDraft = HomeFrequentWorksPreferences()
    @AppStorage(HomeGreetingPreferences.key) private var savedGreeting = ""
    @AppStorage(HomeGreetingPreferences.landscapeKey) private var legacyGreeting = ""
    @State private var draft = HomeModulePreferences.selectableModules
    @State private var hidden: Set<HomeModulePreferences.Module> = []
    @State private var loaded = false
    @State private var editing: HomeModulePreferences.Module?
    @ScaledMetric(relativeTo: .headline) private var titleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var tileHeight = 80.0
    @State private var error: String?
    @State private var tileFrames: [HomeModulePreferences.Module: CGRect] = [:]
    @State private var dragging: HomeModulePreferences.Module?
    @State private var dragCenter = CGPoint.zero
    @State private var dragStartCenter: CGPoint?
    @GestureState private var dragGestureActive = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                    sectionHeading("首页内容")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: adaptive.visual(8)) {
                        ForEach(visibleModules) { module in
                            ZStack {
                                moduleTile(module)
                                    .scaleEffect(dragging == module ? 1.03 : 1)
                                    .shadow(color: theme.palette.primaryText.opacity(dragging == module ? 0.16 : 0), radius: 12, y: 6)
                                    .offset(dragOffset(for: module))
                                    .transaction { transaction in
                                        if dragging == module { transaction.animation = nil }
                                    }
                            }
                            .zIndex(dragging == module ? 1 : 0)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: HomeModuleTileFrames.self,
                                                           value: [module: geometry.frame(in: .named("home.module.board"))])
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: tileHeight * 3 + adaptive.visual(16), alignment: .topLeading)
                    .overlay {
                        if visibleModules.isEmpty {
                            Text("从下方加入首页内容")
                                .appFormFont(.note)
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    .coordinateSpace(name: "home.module.board")
                    .onPreferenceChange(HomeModuleTileFrames.self) { tileFrames = $0 }
                    .padding(adaptive.visual(8))
                    .background { sectionBackdrop }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.modules.contentBoard")
                }
                VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                    sectionHeading("可选模块")
                    // 以全部标签测量固定占位，显隐变化不拉伸间距或移动下方按钮。
                    LazyVGrid(columns: tagColumns, alignment: .leading, spacing: 0) {
                        ForEach(HomeModulePreferences.selectableModules) { module in
                            availableModuleButton(module)
                        }
                    }
                    .hidden()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topLeading) {
                        LazyVGrid(columns: tagColumns, alignment: .leading, spacing: 0) {
                            ForEach(availableModules) { module in
                                availableModuleButton(module)
                            }
                        }
                    }
                    // 点击槽上下各多6px；抵消首尾空白，让可见标签距外框均为8px。
                    .padding(.vertical, adaptive.visual(-6))
                    .padding(adaptive.visual(8))
                    .background { sectionBackdrop }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.modules.availableBoard")
                }
                Button {
                    draft = HomeModulePreferences.selectableModules
                    hidden = [.greeting, .frequent]
                    headerEnabled = true
                } label: {
                    Text("恢复默认")
                        .appFormFont(.body)
                        .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.palette.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.modules.reset")
                .accessibilityHint("恢复默认顺序与模块显隐，点勾号后保存")
            }
            .padding(adaptive.visual(20)).frame(maxWidth: 640).frame(maxWidth: .infinity)
            .playbackContentPadding()
        }
        .scrollDisabled(dragging != nil)
        .onChange(of: dragGestureActive) { _, active in
            if !active { finishDragging() }
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .appFormFont(.body)
        .styledNavigationTitle("首页模块").navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    toolbarSymbol("xmark")
                }
                .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { save() } label: {
                    toolbarSymbol("checkmark")
                }
                .accessibilityLabel("保存")
                .accessibilityIdentifier("home.modules.save")
            }
        }
        .onAppear {
            guard !loaded else { return }
            draft = HomeModulePreferences.read(saved)
            hidden = HomeModulePreferences.hidden(savedHidden, order: saved)
            headerEnabled = HomeModulePreferences.headerEnabled(savedHeaderEnabled, legacyHidden: savedHidden)
            frequentDraft = HomeFrequentWorksPreferences.read(savedFrequent)
            let greeting = HomeGreetingPreferences.readForHome(savedGreeting, legacy: legacyGreeting)
            if !greeting.enabled { hidden.insert(.greeting) }
            loaded = true
        }
        .navigationDestination(item: $editing) { module in
            if module == .header {
                HomeHeaderSettingsView()
            } else if module == .greeting {
                HomeGreetingSettingsView(initialEnabled: !hidden.contains(.greeting)) { enabled in
                    editorSaved(.greeting, enabled: enabled)
                }
            } else if module == .frequent {
                HomeFrequentWorksSettingsView(preferences: frequentDraft) { preferences in
                    savedFrequent = try preferences.encoded()
                    frequentDraft = preferences
                }
            }
        }
        .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func toolbarSymbol(_ symbol: String) -> some View {
        PageActionSymbol(symbol: symbol, nightColor: .primary).frame(width: 44, height: 44)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(8)), count: 3)
    }

    private var tagColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(8)), count: 4)
    }

    private var visibleModules: [HomeModulePreferences.Module] { [.header] + draft.filter { !hidden.contains($0) } }
    private var availableModules: [HomeModulePreferences.Module] { draft.filter { hidden.contains($0) } }

    private var sectionBackdrop: some View {
        RoundedRectangle(cornerRadius: adaptive.visual(12))
            .fill(theme.palette.accent.opacity(0.045))
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).appFormFont(.note)
        .foregroundStyle(theme.palette.secondaryText)
        .frame(minHeight: 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.modules.heading." + title)
        .accessibilityAddTraits(.isHeader)
    }

    private func availableModuleButton(_ module: HomeModulePreferences.Module) -> some View {
        Button {
            draft.removeAll { $0 == module }
            draft.append(module)
            hidden.remove(module)
            if module == .frequent { editing = module }
        } label: {
            Text(moduleTitle(module))
                .font(.system(size: adaptive.text(13, minimum: 12, dynamicScale: titleScale), weight: .medium, design: .rounded))
                .lineLimit(1)
                .padding(.horizontal, adaptive.visual(10))
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.18),
                            in: RoundedRectangle(cornerRadius: adaptive.visual(8)))
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("加入" + moduleTitle(module))
        .accessibilityIdentifier("home.modules.add." + module.rawValue)
    }

    private func moduleTile(_ module: HomeModulePreferences.Module) -> some View {
        Text(stackedTitle(moduleTitle(module)))
            .font(.system(size: adaptive.text(17, minimum: 15, dynamicScale: titleScale), weight: adaptive.prefersLighterInk ? .semibold : .bold, design: .rounded))
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
            .foregroundStyle(theme.palette.primaryText.opacity(0.78))
            .padding(.leading, adaptive.visual(12))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .frame(height: tileHeight)
        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
        .background { HomeSettingsCardSurface(radius: 8) }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: moduleSilhouette(module))
                .font(.system(size: adaptive.symbol(52), weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(theme.palette.accent.opacity(theme == .day ? 0.05 : 0.035))
                .frame(width: adaptive.visual(56), height: adaptive.visual(56))
                .offset(x: 6, y: 8)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
        .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
        .overlay(alignment: .topTrailing) {
            Button {
                if module == .header { headerEnabled.toggle() }
                else { hidden.insert(module) }
            } label: {
                Group {
                    if module == .header {
                        Circle().strokeBorder(lineWidth: 1.2)
                            .overlay {
                                if headerEnabled { Circle().fill().padding(adaptive.visual(3)) }
                            }
                            .frame(width: adaptive.visual(16), height: adaptive.visual(16))
                    } else {
                        SettingsSymbol(symbol: "xmark", size: 10, weight: .regular)
                    }
                }
                .frame(width: adaptive.visual(20), height: adaptive.visual(20))
                .background(theme.palette.primaryText.opacity(0.06), in: Circle())
                .frame(width: adaptive.controlWidth(32), height: adaptive.controlWidth(32))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(module == .header && headerEnabled ? theme.palette.accent : theme.palette.secondaryText)
            .accessibilityLabel(module == .header ? "显示首页题头" : "移除" + moduleTitle(module))
            .accessibilityValue(module == .header ? (headerEnabled ? "已开启" : "已关闭") : "")
            .accessibilityIdentifier(module == .header ? "home.modules.headerEnabled" : "home.modules.toggle." + module.rawValue)
        }
        .overlay(alignment: .bottomTrailing) {
            if module == .header || module == .greeting || module == .frequent {
                Button {
                    editing = module
                } label: {
                    SettingsSymbol(symbol: "pencil", size: 10, weight: .regular)
                        .frame(width: adaptive.visual(20), height: adaptive.visual(20))
                        .background(theme.palette.primaryText.opacity(0.06), in: Circle())
                        .frame(width: adaptive.controlWidth(32), height: adaptive.controlWidth(32))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityLabel("管理" + moduleTitle(module))
            }
        }
        .highPriorityGesture(reorderGesture(for: module), including: module == .header ? .none : .all)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "上移") { move(module, by: -1) }
        .accessibilityAction(named: "下移") { move(module, by: 1) }
    }

    private func moduleSilhouette(_ module: HomeModulePreferences.Module) -> String {
        switch module {
        case .header: "house.fill"
        case .greeting: "person.fill"
        case .continuing: "play.fill"
        case .duty: "calendar"
        case .invitation: "heart.fill"
        case .newcomer: "sparkles"
        case .ranking: "crown.fill"
        case .reunion: "clock.arrow.circlepath"
        case .later: "bookmark.fill"
        case .frequent: "pin.fill"
        }
    }

    // 仅缩短本管理页的名称，首页模块标题与持久化标识保持原有值。
    private func moduleTitle(_ module: HomeModulePreferences.Module) -> String {
        module == .ranking ? "我的指名" : module.title
    }

    private func stackedTitle(_ title: String) -> String {
        let characters = Array(title)
        return stride(from: 0, to: characters.count, by: 2)
            .map { String(characters[$0..<min($0 + 2, characters.count)]) }
            .joined(separator: "\n")
    }

    private func dragOffset(for module: HomeModulePreferences.Module) -> CGSize {
        guard dragging == module, let frame = tileFrames[module] else { return .zero }
        return CGSize(width: dragCenter.x - frame.midX, height: dragCenter.y - frame.midY)
    }

    // 页内手势只调整草稿，不创建系统拖放会话或“复制”加号。
    private func reorderGesture(for module: HomeModulePreferences.Module) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("home.module.board"))
            .updating($dragGestureActive) { _, active, _ in active = true }
            .onChanged { movement in
                guard module != .header else { return }
                if dragging == nil {
                    guard let frame = tileFrames[module] else { return }
                    dragging = module
                    dragCenter = CGPoint(x: frame.midX, y: frame.midY)
                }
                guard let source = dragging, let origin = tileFrames[source] else { return }
                // 手指与方块中心保留最初的偏移，交换位置后仍跟随同一个触点。
                if dragStartCenter == nil {
                    dragStartCenter = CGPoint(x: origin.midX, y: origin.midY)
                }
                guard let start = dragStartCenter else { return }
                dragCenter = CGPoint(x: start.x + movement.translation.width, y: start.y + movement.translation.height)
                guard let target = visibleModules.first(where: { $0 != .header && $0 != source && tileFrames[$0]?.contains(dragCenter) == true }),
                      let from = draft.firstIndex(of: source), let to = draft.firstIndex(of: target) else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    draft.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
                }
            }
            .onEnded { _ in finishDragging() }
    }

    private func finishDragging() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { dragging = nil }
        dragStartCenter = nil
    }

    private func move(_ module: HomeModulePreferences.Module, by offset: Int) {
        guard module != .header else { return }
        let visible = visibleModules.filter { $0 != .header }
        guard let index = visible.firstIndex(of: module), visible.indices.contains(index + offset),
              let from = draft.firstIndex(of: module), let to = draft.firstIndex(of: visible[index + offset]) else { return }
        draft.swapAt(from, to)
    }

    private func editorSaved(_ module: HomeModulePreferences.Module, enabled: Bool) {
        if enabled { hidden.remove(module) } else { hidden.insert(module) }
        // 子页保存只同步自己的显隐，不提交管理页其余未保存的顺序和开关。
        var persisted = HomeModulePreferences.hidden(savedHidden)
        if enabled { persisted.remove(module) } else { persisted.insert(module) }
        do {
            let visibility = try HomeModulePreferences.encodedHidden(persisted)
            savedHeaderEnabled = HomeModulePreferences.headerEnabled(savedHeaderEnabled, legacyHidden: savedHidden)
            savedHidden = visibility
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        do {
            // 全部编码成功后再写入；仅改变问候开关，不丢弃人物、文案或图片。
            let order = try HomeModulePreferences.encoded(draft)
            let visibility = try HomeModulePreferences.encodedHidden(hidden)
            var greeting = HomeGreetingPreferences.readForHome(savedGreeting, legacy: legacyGreeting)
            greeting.enabled = !hidden.contains(.greeting)
            let greetingValue = try greeting.encoded()
            let frequentValue = try frequentDraft.encoded()
            savedFrequent = frequentValue
            savedHeaderEnabled = headerEnabled
            saved = order; savedHidden = visibility
            savedGreeting = greetingValue
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// 只记录固定网格槽位；拖动中的视觉偏移不参与命中区域计算。
private struct HomeModuleTileFrames: PreferenceKey {
    static let defaultValue: [HomeModulePreferences.Module: CGRect] = [:]
    static func reduce(value: inout [HomeModulePreferences.Module: CGRect], nextValue: () -> [HomeModulePreferences.Module: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct HomeFrequentWorksSettingsView: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\WorkList.position), SortDescriptor(\WorkList.name)]) private var lists: [WorkList]
    @State private var preferences: HomeFrequentWorksPreferences
    @State private var selectedListID: UUID?
    @State private var editingList: WorkList?
    @State private var covers: [UUID: URL] = [:]
    @State private var saveError: String?
    private let onSave: (HomeFrequentWorksPreferences) throws -> Void

    init(preferences: HomeFrequentWorksPreferences, onSave: @escaping (HomeFrequentWorksPreferences) throws -> Void) {
        _preferences = State(initialValue: preferences)
        _selectedListID = State(initialValue: preferences.listID)
        self.onSave = onSave
    }

    var body: some View {
        let folders = lists.filter { !$0.isDeleted }
        let selectedList = folders.first { $0.id == selectedListID }
        let snapshots = HomeGreetingCatalog.Snapshot.unique(folders.compactMap(\.coverWork))
        List {
            Section("展示方式") {
                Picker("展示方式", selection: $preferences.mode) {
                    ForEach(HomeFrequentWorksPreferences.Mode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            Section("展示数量") {
                Picker("展示数量", selection: $preferences.limit) {
                    ForEach(HomeFrequentWorksPreferences.limits, id: \.self) { limit in
                        Text("\(limit)").tag(limit)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            Section {
                if folders.isEmpty {
                    Text("还没有收藏夹").foregroundStyle(theme.palette.secondaryText)
                }
                ForEach(folders) { list in
                    let selected = selectedListID == list.id
                    Button {
                        selectedListID = selected ? nil : list.id
                    } label: {
                        HStack(spacing: adaptive.visual(10)) {
                            CollectionWorkLabel(title: list.name, cover: list.coverWork.flatMap { covers[$0.id] })
                            CollectionSelectionMark(selected: selected)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
                }
                if selectedListID != nil && selectedList == nil {
                    Text("收藏夹已删除").foregroundStyle(theme.palette.secondaryText)
                }
            } header: {
                HStack {
                    Text("展示收藏夹")
                    Spacer(minLength: 0)
                    Button { editingList = selectedList } label: {
                        Text("确认收藏夹").font(.subheadline)
                    }
                    .buttonStyle(.bordered).clipShape(Capsule())
                    .disabled(selectedList == nil)
                }
            } footer: {
                if selectedList == nil && preferences.listID != nil {
                    Button("清除收藏夹") {
                        selectedListID = nil
                        preferences.listID = nil
                        preferences.workOrder = nil
                    }
                    .buttonStyle(.bordered).clipShape(Capsule())
                }
            }
        }
        .collectionManagementStyle(theme)
        .contentMargins(.top, 12, for: .scrollContent)
        .styledNavigationTitle(HomeModulePreferences.Module.frequent.title)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { save() } label: {
                    PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("保存")
                .accessibilityIdentifier("home.frequent.save")
                .disabled(selectedListID != preferences.listID)
            }
        }
        .navigationDestination(item: $editingList) { list in
            HomeFrequentWorkOrderView(list: list, preferences: preferences) { order in
                preferences.listID = list.id
                preferences.workOrder = order
            } onCancel: {
                selectedListID = preferences.listID
            }
        }
        .task(id: snapshots) {
            let loaded = await loadCollectionCovers(snapshots)
            if !Task.isCancelled { covers = loaded }
        }
        .alert("未能保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("好", role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    private func save() {
        do {
            try onSave(preferences)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

private struct HomeFrequentWorkOrderView: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var order: [UUID]
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var preparedPeople = PreparedPeople()
    @State private var automatic: [PickEntry] = []
    @State private var sources: [PickSource] = []
    @State private var covers: [UUID: URL] = [:]
    private let list: WorkList
    private let preferences: HomeFrequentWorksPreferences
    private let onConfirm: ([UUID]) -> Void
    private let onCancel: () -> Void

    init(list: WorkList, preferences: HomeFrequentWorksPreferences,
         onConfirm: @escaping ([UUID]) -> Void, onCancel: @escaping () -> Void) {
        self.list = list
        self.preferences = preferences
        let ids = list.visibleItems.compactMap { $0.work?.id }
        let sameFolder = list.id == preferences.listID
        _order = State(initialValue: sameFolder ? preferences.orderedWorkIDs(ids) : ids)
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    var body: some View {
        let members = list.visibleItems.compactMap(\.work)
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let snapshots = HomeGreetingCatalog.Snapshot.unique(members)
        let memberIDs = members.map(\.id)
        let peopleSnapshots = preferences.mode == .people ? HomeGreetingCatalog.Snapshot.unique(works) : []
        let displayedIDs = Set(preferences.mode == .stories
            ? Array(order.prefix(preferences.limit))
            : HomeView.frequentPeople(preparedPeople.entries, orderedStoryIDs: order, limit: preferences.limit).map(\.workID))
        List {
            Section {
                if order.isEmpty { Text("这个收藏夹还没有可展示的作品。") }
                ForEach(order, id: \.self) { id in
                    if let work = byID[id] {
                        workRow(work, isDisplayed: displayedIDs.contains(id))
                    }
                }
                .onMove { order.move(fromOffsets: $0, toOffset: $1) }
            }
        }
        .collectionManagementStyle(theme)
        .contentMargins(.top, 12, for: .scrollContent)
        .environment(\.editMode, .constant(.active))
        // 和音轨排序一致，手柄在左侧，行内容方向保持从左到右。
        .environment(\.layoutDirection, .rightToLeft)
        .styledNavigationTitle("排序")
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    onCancel()
                    dismiss()
                } label: {
                    PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("取消")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    onConfirm(order)
                    dismiss()
                } label: {
                    PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("确认排序")
                .disabled(list.isDeleted)
            }
        }
        .onChange(of: memberIDs) { _, current in
            let available = Set(current)
            let existing = Set(order)
            order = order.filter(available.contains) + current.filter { !existing.contains($0) }
        }
        .task(id: snapshots) {
            let loaded = await loadCollectionCovers(snapshots)
            if !Task.isCancelled { covers = loaded }
        }
        .task(id: peopleSnapshots) {
            guard preferences.mode == .people else { return }
            let result = await HomeGreetingCatalog.shared.load(peopleSnapshots)
            guard !Task.isCancelled else { return }
            automatic = result.automatic
            sources = result.sources
        }
        .preparePeople(preferences.mode == .people ? preparedPeople : nil,
                       automatic: automatic, sources: sources, profiles: profiles)
    }

    private func workRow(_ work: Work, isDisplayed: Bool) -> some View {
        HStack(spacing: adaptive.visual(10)) {
            CollectionWorkLabel(title: work.displayTitle, cover: covers[work.id], titleStyle: .footnote)
            if isDisplayed {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(theme.palette.accent)
                    .accessibilityLabel("将展示")
            }
        }
        .frame(minHeight: 44)
        .environment(\.layoutDirection, .leftToRight)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
    }
}
