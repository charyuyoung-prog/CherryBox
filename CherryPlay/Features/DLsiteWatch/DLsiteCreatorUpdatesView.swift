import SwiftUI
import SwiftData

struct DLsiteCreatorUpdatesView: View {
    @Environment(\.boxReminderRefreshRequest) private var boxRefreshRequest
    private var canRefresh: Bool { items.contains(where: \.following) && progress == nil && context != nil }

    var creatorKind = "CV"
    private struct Item: Identifiable { let id: String; let title: String; let status: String; let following: Bool; var nextHistoryPage: Int? = nil }
    private struct Notice: Identifiable {
        let id: String
        let work: DLsiteCreatorWork
        let date: Date
        var sources: [String]
        var read: Bool
        var favorite = false
        var recent = false
        var sourceIDs: [String] = []
    }
    @State private var context: ModelContext?
    @State private var subscriptions: [DLsiteCreatorSubscription] = []
    @State private var items: [Item] = []
    @State private var notices: [Notice] = []
    @State private var archived = false
    @State private var favoritesOnly = false
    @Binding var showingDates: Bool
    let dateRange: ClosedRange<Date>?
    let dateRevision: Int
    @State private var ascending = false
    @State private var clearing: String?
    @State private var adding = false
    @State private var managing = false
    @State private var manageQuery = ""
    @State private var showUnfollowed = false
    @State private var showsRowActions = false
    @State private var selectedSources: Set<String> = []
    @State private var showingSourceFilter = false
    @State private var undoCodes: [String] = []
    @State private var unreadDays: [DLsiteTimelineDay] = []
    @State private var favoriteDays: [DLsiteTimelineDay] = []
    @State private var archiveDays: [DLsiteTimelineDay] = []
    private var kind: String { creatorKind }
    @State private var name = ""
    @State private var fromRoster = true
    @State private var rosterNames: [String] = []
    @State private var rosterQuery = ""
    @State private var loadingRoster = false
    @State private var resolvingName: String?
    @State private var candidates: [DLsiteCreatorIdentity] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var task: Task<Void, Never>?
    @State private var progress: String?
    @State private var message: String?
    @State private var searchMessage: String?
    @Environment(\.modelContext) private var parentContext
    @Environment(\.appTheme) private var theme
    @Environment(\.scenePhase) private var scene
    private var visible: [Notice] {
        notices.filter { (favoritesOnly ? $0.favorite : $0.read == archived) && (selectedSources.isEmpty || !selectedSources.isDisjoint(with: $0.sourceIDs)) }
    }
    var body: some View {
        let visibleNotices = visible
        let visibleIDs = Set(visibleNotices.map(\.id))
        let days = (favoritesOnly ? favoriteDays : archived ? archiveDays : unreadDays).compactMap { day -> DLsiteTimelineDay? in
            guard (dateRange?.contains(day.date) ?? true) else { return nil }
            let matches = day.items.filter { visibleIDs.contains($0.id) }
            return matches.isEmpty ? nil : DLsiteTimelineDay(date: day.date, items: matches)
        }
        VStack(alignment: .leading, spacing: 0) {
            DLsiteUpdatesControls(archived: $archived, favoritesOnly: $favoritesOnly, ascending: $ascending, showsRowActions: $showsRowActions, count: days.reduce(0) { $0 + $1.items.count },
                                  filter: { showingSourceFilter = true }, filterActive: !selectedSources.isEmpty, dates: progress == nil ? { showingDates = true } : nil, datesActive: dateRange != nil,
                                  manageSymbol: kind == "CV" ? "person" : "person.2", manage: { managing = true }) { clearing = "archive" }
                .sheet(isPresented: $showingSourceFilter) {
                    sourceFilterSheet
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            if !undoCodes.isEmpty { undoBanner.padding(.bottom, 8) }
            if let progress { HStack { ProgressView(); Text(progress).font(.caption); Spacer(); Button("停止") { task?.cancel() }.font(.caption) } }
            if days.isEmpty {
                Text(favoritesOnly ? "暂无收藏动态" : !selectedSources.isEmpty ? "所选创作者暂无符合条件的动态" : archived ? "暂无归档动态" : "暂无新作动态，可从管理入口添加关注。")
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(maxWidth: .infinity, minHeight: 80)
            }
            DLsiteUpdatesTimeline(days: days, allowsCancellation: progress == nil, ascending: ascending, showsRowActions: showsRowActions, setRead: { id in
                if let notice = notices.first(where: { $0.id == id }) { setRead(!notice.read, code: id) }
            }, toggleFavorite: { id in
                guard progress == nil, let context, let notice = notices.first(where: { $0.id == id }) else { return }
                do {
                    for row in subscriptions where notice.sourceIDs.contains(row.id) {
                        try DLsiteCreatorUpdates.setFavorite(!notice.favorite, id: id, for: row)
                    }
                    try context.save()
                    prepare()
                } catch { context.rollback(); message = error.localizedDescription }
            }, deleteArchived: { id in
                guard progress == nil, let context, let notice = visible.first(where: { $0.id == id && $0.read }) else { return }
                do {
                    for row in subscriptions where notice.sourceIDs.contains(row.id) {
                        try DLsiteCreatorUpdates.clearArchive(row, only: id)
                    }
                    try context.save()
                    prepare()
                } catch { context.rollback(); message = error.localizedDescription }
            }, cancel: { id in
                guard let notice = notices.first(where: { $0.id == id }) else { return }
                if let source = items.first(where: { $0.following && notice.sourceIDs.contains($0.id) }) { setFollowing(false, id: source.id) }
            }, cancelChoices: { id in
                let sources = notices.first(where: { $0.id == id })?.sourceIDs ?? []
                return items.filter { $0.following && sources.contains($0.id) }.map { .init(id: $0.id, title: $0.title) }
            }, cancelChoice: { setFollowing(false, id: $0) })
        }

        .onChange(of: dateRevision) {
            if let dateRange {
                let source = DLsiteReminderDates.sourceRange(dateRange)
                refresh(recent: true, recentDays: 365, selectedStart: source.lowerBound, selectedEnd: source.upperBound)
            }
        }
        .preference(key: BoxReminderRefreshAvailability.self, value: boxRefreshRequest != nil && canRefresh)
        .onChange(of: boxRefreshRequest) { _, request in
            if request != nil, canRefresh { refresh() }
        }
        .toolbar {
            if boxRefreshRequest == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { refresh() } label: { PageActionSymbol(symbol: "arrow.clockwise") }.accessibilityLabel("手动检查" + creatorKind + "新作").disabled(!canRefresh)
                }
            }
        }
        .task { load() }
        .sheet(isPresented: Binding(get: { !managing && adding }, set: { adding = $0 }), onDismiss: { invalidateSearch() }) { addSheet }
        .sheet(isPresented: $managing) { managementSheet }
        .alert("新作提醒", isPresented: Binding(get: { !managing && message != nil }, set: { if !$0 { message = nil } })) { Button("好", role: .cancel) {} } message: { Text(message ?? "") }
        .confirmationDialog("清空归档？未读与收藏会保留，其余归档清空后不可恢复。", isPresented: Binding(get: { !managing && clearing == "archive" }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
            Button("清空归档", role: .destructive) { clearRecords(cancelled: false) }
        }
        .onDisappear { task?.cancel(); invalidateSearch() }
        .onChange(of: scene) { if scene != .active { task?.cancel(); invalidateSearch() } }
    }
    private var sourceFilterSheet: some View {
        DLsiteSourceFilterSheet(kind: creatorKind,
                               sources: items.map { .init(id: $0.id, name: $0.title) },
                               selection: $selectedSources)
    }

    private var undoBanner: some View {
        DLsiteUpdatesUndoBanner(title: "已取关创作者", canUndo: progress == nil) {
            if let id = undoCodes.last { setFollowing(true, id: id) }
        } dismiss: {
            undoCodes.removeAll()
        }
    }
    private var managementSheet: some View {
        let needle = manageQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryNavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    SettingsSegmentedControl(selection: $showUnfollowed, values: [false, true], title: { $0 ? "已取关" : "关注" + creatorKind }, accessibilityTitle: { $0 ? "已取关" : "关注" + creatorKind }, label: "关注管理", fontSize: 14)
                    if !undoCodes.isEmpty { undoBanner }
                    if let progress {
                        HStack {
                            ProgressView()
                            Text(progress).font(.caption)
                            Spacer()
                            Button("停止") { task?.cancel() }.font(.caption)
                        }
                    }
                    HStack {
                        if showUnfollowed {
                            Button("清空已取关") { clearing = "cancelled" }.disabled(progress != nil || !items.contains(where: { !$0.following }))
                        } else {
                            Button("读取近30天") { refresh(recent: true) }.disabled(progress != nil || !items.contains(where: \.following))
                            Button("读取近一年") { refresh(recent: true, recentDays: 365) }.disabled(progress != nil || !items.contains(where: \.following))
                        }
                        Spacer()
                    }.font(.system(size: 13))
                    ForEach(items.filter { $0.following != showUnfollowed && (needle.isEmpty || $0.title.localizedStandardContains(needle)) }) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.system(size: 14))
                                Text(item.status).font(.system(size: 12)).foregroundStyle(theme.palette.secondaryText)
                            }
                            Spacer(minLength: 8)
                            if item.following, let page = item.nextHistoryPage {
                                Button("继续读取") { refresh(recent: true, recentDays: 365, continuingID: item.id) }
                                    .font(.caption).disabled(progress != nil)
                                    .accessibilityHint("从第\(page)页继续")
                            }
                            Button { setFollowing(showUnfollowed, id: item.id) } label: {
                                RosterToolIcon(symbol: showUnfollowed ? "arrow.uturn.backward" : "minus", subdued: true)
                            }.accessibilityLabel(showUnfollowed ? "恢复关注创作者" : "取消关注创作者").disabled(progress != nil)
                        }.padding(12).homeGlass(radius: 18, showsFlowers: false)
                    }
                }.padding(20)
            }.searchable(text: $manageQuery, prompt: "搜索名称或编号")
                .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("关注管理")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { managing = false } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("关闭") }
                    ToolbarItem(placement: .topBarTrailing) { Button { fromRoster = true; rosterQuery = ""; candidates = []; searchMessage = nil; adding = true } label: { PageActionSymbol(symbol: "plus") }.accessibilityLabel("添加" + creatorKind).disabled(progress != nil) }
                }
                .sheet(isPresented: $adding, onDismiss: invalidateSearch) { addSheet }
                .alert("关注管理", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("好", role: .cancel) {} } message: { Text(message ?? "") }
                .confirmationDialog("清空已取关的创作者及其记录？清空后不能撤回，不影响心愿清单。", isPresented: Binding(get: { clearing == "cancelled" }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
                    Button("清空已取关", role: .destructive) { clearRecords(cancelled: true) }
                }
        }
    }
    @MainActor private func setFollowing(_ following: Bool, id: String) {
        guard progress == nil, let context, let row = subscriptions.first(where: { $0.id == id }) else { return }
        do {
            DLsiteCreatorUpdates.setFollowing(following, for: row)
            try context.save()
            if following { undoCodes.removeAll { $0 == id } } else { undoCodes.append(id) }
            prepare()
        } catch { context.rollback(); message = error.localizedDescription }
    }
    @MainActor private func clearRecords(cancelled: Bool) {
        guard progress == nil, let context else { clearing = nil; return }
        do {
            if cancelled {
                let removed = subscriptions.filter { $0.unfollowedAt != nil }
                let kept = subscriptions.filter { $0.unfollowedAt == nil }
                for row in removed { context.delete(row) }
                try context.save()
                subscriptions = kept; undoCodes = []
                selectedSources.formIntersection(kept.map(\.id))
            } else {
                for row in subscriptions { try DLsiteCreatorUpdates.clearArchive(row) }
                try context.save()
            }
            clearing = nil; prepare()
        } catch { context.rollback(); clearing = nil; message = error.localizedDescription }
    }

    private var addSheet: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSegmentedControl(selection: $fromRoster, values: [true, false], title: { $0 ? "从花名册选择" : "手动输入" }, accessibilityTitle: { $0 ? "从花名册选择" : "手动输入" }, label: "添加来源", fontSize: 14)
                    if fromRoster {
                        TextField("搜索已有" + creatorKind, text: $rosterQuery).textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).homeGlass(radius: 18, showsFlowers: false)
                    } else {
                        Text("完整名称").font(.headline)
                        TextField("输入" + creatorKind + "的官方名称", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).homeGlass(radius: 18, showsFlowers: false)
                        Button { search() } label: {
                            HStack { if searching { ProgressView() }; Text("查询DLsite"); Spacer(); Image(systemName: "magnifyingglass") }.padding(16).homeGlass(radius: 18, showsFlowers: false)
                        }.buttonStyle(.plain).disabled(searching || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let searchMessage { Text(searchMessage).font(.footnote).foregroundStyle(theme.palette.secondaryText) }
                    ForEach(candidates) { candidate in
                        Button { add(candidate) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) { Text(candidate.name).font(.subheadline); Text(candidate.kind + " · " + candidate.sourceID).font(.caption2).foregroundStyle(theme.palette.secondaryText) }
                                Spacer(); Image(systemName: subscriptions.contains(where: { $0.unfollowedAt == nil && ($0.id == candidate.id || ($0.kind == candidate.kind && $0.name == candidate.name)) }) ? "checkmark.circle.fill" : "plus.circle")
                            }.padding(16).homeGlass(radius: 18, showsFlowers: false)
                        }.buttonStyle(.plain).disabled(subscriptions.contains(where: { $0.unfollowedAt == nil && ($0.id == candidate.id || ($0.kind == candidate.kind && $0.name == candidate.name)) }))
                    }
                    if fromRoster {
                        if loadingRoster { ProgressView().frame(maxWidth: .infinity) }
                        LazyVStack(spacing: 12) {
                            ForEach(rosterNames.filter { rosterQuery.isEmpty || $0.localizedStandardContains(rosterQuery) }, id: \.self) { value in
                                let following = subscriptions.contains { $0.unfollowedAt == nil && $0.name == value }
                                Button { search(localName: value) } label: {
                                    HStack {
                                        Text(value).font(.system(size: 14))
                                        Spacer(minLength: 8)
                                        if searching && resolvingName == value { ProgressView() }
                                        else if following { Text("已关注").font(.system(size: 12)).foregroundStyle(theme.palette.secondaryText) }
                                        else { Image(systemName: "plus.circle").foregroundStyle(theme.palette.accent) }
                                    }.padding(16).homeGlass(radius: 18, showsFlowers: false)
                                }.buttonStyle(.plain).disabled(following || searching)
                            }
                        }
                        if !loadingRoster && rosterNames.isEmpty {
                            Text("花名册暂无可选" + creatorKind + "，可以切换为手动输入。")
                                .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                }.padding(20)
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("关注" + creatorKind)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { searchTask?.cancel(); adding = false } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("关闭") }
                }
        }
        .task { await loadRoster() }
        .onChange(of: fromRoster) { invalidateSearch() }
        .onChange(of: kind) { invalidateSearch() }
        .onChange(of: name) { invalidateSearch() }
    }
    private func stamp(_ date: Date) -> String { date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))) }
    @MainActor private func invalidateSearch() { searchTask?.cancel(); searchTask = nil; searching = false; resolvingName = nil; candidates = []; searchMessage = nil }
    @MainActor private func load() {
        do {
            let isolated = ModelContext(parentContext.container); isolated.autosaveEnabled = false
            let selectedKind = creatorKind
            subscriptions = try isolated.fetch(FetchDescriptor<DLsiteCreatorSubscription>(predicate: #Predicate { $0.kind == selectedKind }, sortBy: [SortDescriptor(\.addedAt)])); context = isolated
            var changed = false
            for row in subscriptions { changed = try DLsiteCreatorUpdates.cleanArchive(row) || changed }
            if changed { try isolated.save() }
            prepare()
        } catch { context?.rollback(); message = error.localizedDescription }
    }
    @MainActor private func prepare() {
        items = subscriptions.map { .init(id: $0.id, title: $0.name,
            status: $0.unfollowedAt.map { "取关于 " + stamp($0) } ?? $0.lastError ?? $0.checkedAt.map { "检查于 " + stamp($0) } ?? "尚未检查", following: $0.unfollowedAt == nil, nextHistoryPage: $0.historyNextPage) }
        do {
            var grouped: [String: Notice] = [:]
            for row in subscriptions {
                for event in try DLsiteCreatorUpdates.log(row) where row.unfollowedAt == nil || event.favorite == true {
                    let source = row.kind + " · " + row.name
                    if var notice = grouped[event.id] {
                        notice.sources.append(source); notice.read = notice.read && event.read; notice.favorite = notice.favorite || event.favorite == true; notice.recent = notice.recent && event.recent == true; notice.sourceIDs.append(row.id); grouped[event.id] = notice
                    } else { grouped[event.id] = .init(id: event.id, work: event.work, date: event.detectedAt, sources: [source], read: event.read, favorite: event.favorite == true, recent: event.recent == true, sourceIDs: [row.id]) }
                }
            }
            notices = grouped.values.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
            let codes = Array(grouped.keys)
            let watched = try context?.fetch(FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { codes.contains($0.code) })) ?? []
            let localCovers = Dictionary(uniqueKeysWithValues: watched.compactMap { record -> (String, URL)? in
                guard let owner = record.coverOwner, let filename = record.coverFilename, let url = try? ArchivedWorkImage(owner: owner, filename: filename).url() else { return nil }
                return (record.code, url)
            })
            let watchedCircles = Dictionary(uniqueKeysWithValues: watched.compactMap { record -> (String, String)? in
                record.circle.map { (record.code, $0) }
            })
            let timeline = notices.map { notice in
                DLsiteTimelineItem(id: notice.id, title: notice.work.title,
                    date: notice.recent ? (notice.work.release.flatMap { ListeningHistory.date($0) } ?? notice.date) : notice.date,
                    time: notice.recent ? "发售" : notice.date.formatted(.dateTime.hour().minute()),
                    cover: localCovers[notice.id] ?? notice.work.cover.flatMap(URL.init(string:)), url: URL(string: notice.work.url), read: notice.read, favorite: notice.favorite, canCancel: items.contains { $0.following && notice.sourceIDs.contains($0.id) },
                    tags: notice.work.voices.map { .init(kind: .cv, value: $0) }
                        + ((notice.work.circle ?? watchedCircles[notice.id]).map { [.init(kind: DLsiteTimelineTag.Kind.circle, value: $0)] }
                           ?? (creatorKind == "社团" ? subscriptions.filter { notice.sourceIDs.contains($0.id) }.map { .init(kind: .circle, value: $0.name) } : []))
                        + [.init(kind: .code, value: notice.work.code)])
            }
            unreadDays = DLsiteTimelineDay.prepare(timeline.filter { !$0.read && $0.canCancel })
            archiveDays = DLsiteTimelineDay.prepare(timeline.filter { $0.read && $0.canCancel })
            favoriteDays = DLsiteTimelineDay.prepare(timeline.filter(\.favorite))
        } catch { message = "部分提醒暂不可读取，原记录已保留。" }
    }
    @MainActor private func loadRoster() async {
        loadingRoster = true
        defer { loadingRoster = false }
        do {
            let works = try parentContext.fetch(FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil }))
            let snapshots = HomeGreetingCatalog.Snapshot.unique(works.filter { !$0.isDeleted })
            let loaded = await HomeGreetingCatalog.shared.load(snapshots, includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            let category: LibraryCategory = creatorKind == "CV" ? .actors : .circles
            rosterNames = Set(loaded.information.values.flatMap { $0.names(for: category) })
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch { searchMessage = "花名册读取失败：" + error.localizedDescription }
    }
    @MainActor private func search(localName: String? = nil) {
        let query = (localName ?? name).trimmingCharacters(in: .whitespacesAndNewlines), queryKind = kind
        resolvingName = localName
        searching = true; candidates = []; searchMessage = nil
        searchTask = Task { @MainActor in
            do {
                let page = try await DLsiteCreatorIndex().page(kind: queryKind, name: query, number: 1)
                try Task.checkCancellation()
                if localName != nil, page.identities.count == 1, let identity = page.identities.first {
                    add(identity)
                } else { candidates = page.identities }
                searchMessage = page.identities.isEmpty ? "DLsite未返回“" + query + "”的同名结果，可切换手动输入核对官方名称。" : nil
            } catch { if !Task.isCancelled { searchMessage = error.localizedDescription } }
            if !Task.isCancelled { searching = false; searchTask = nil }
        }
    }
    @MainActor private func add(_ identity: DLsiteCreatorIdentity) {
        guard let context else { return }
        if let row = subscriptions.first(where: { $0.id == identity.id || ($0.kind == identity.kind && $0.name == identity.name) }) {
            setFollowing(true, id: row.id); adding = false; return
        }
        let row = DLsiteCreatorSubscription(kind: identity.kind, name: identity.name, sourceID: identity.sourceID)
        do { context.insert(row); try context.save(); subscriptions.append(row); prepare(); adding = false }
        catch { context.rollback(); searchMessage = error.localizedDescription }
    }
    @MainActor private func setRead(_ read: Bool, code: String) {
        guard let context else { return }
        do {
            let sourceIDs = notices.first(where: { $0.id == code })?.sourceIDs ?? []
            for row in subscriptions where sourceIDs.contains(row.id) {
                try DLsiteCreatorUpdates.setRead(read, code: code, for: row)
            }
            try context.save(); prepare()
        } catch { context.rollback(); message = error.localizedDescription }
    }
    @MainActor private func refresh(recent: Bool = false, recentDays: Int = 30, continuingID: String? = nil, selectedStart: Date? = nil, selectedEnd: Date? = nil) {
        guard progress == nil, let context else { return }
        progress = "准备批量检查…"
        let selectedRows = subscriptions.filter { $0.unfollowedAt == nil && (continuingID == nil || $0.id == continuingID) }
        let backfilling = selectedRows.contains { $0.recentImportedAt == nil }
        task = Task { @MainActor in
            defer { progress = nil; task = nil }
            do {
                let result = try await DLsiteCreatorBatch.run(selectedRows, recent: recent, recentDays: recentDays, continuingHistory: continuingID != nil, selectedStart: selectedStart, selectedEnd: selectedEnd, progress: { progress = $0 }) {
                    do { try context.save() } catch { context.rollback(); throw error }
                }
                prepare()
                if recent { archived = false; favoritesOnly = false }
                if recent || backfilling || result.failed > 0 || result.limited > 0 {
                    message = "新增 \(result.added) 条动态。" + (result.failed > 0 ? "\(result.failed) 位读取未完成，可重试。" : "") + (result.limited > 0 ? "部分结果达到页数上限，成功记录已保留。仍可回读的创作者会显示“继续读取”。" : "")
                }
            } catch {
                prepare()
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
