import SwiftUI
import SwiftData

struct DLsiteWatchUpdatesView: View {
    @State private var kind = "CV"
    @Binding var showingDates: Bool
    let dateRange: ClosedRange<Date>?
    let dateRevision: Int
    @Environment(\.appTheme) private var theme
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(["CV", "社团", "翻译"], id: \.self) { option in
                    Button { kind = option } label: {
                        Text(option).font(.subheadline.weight(kind == option ? .semibold : .regular))
                            .foregroundStyle(kind == option ? theme.palette.accent : theme.palette.secondaryText)
                            .frame(maxWidth: .infinity).frame(height: AppLayout.secondaryCategoryHeight)
                            .background {
                                if kind == option { Capsule().fill(theme.palette.accent.opacity(0.12)) }
                            }
                            .frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth: .infinity)
                        .accessibilityAddTraits(kind == option ? .isSelected : [])
                }
            }.padding(.horizontal, 4)
                .accessibilityElement(children: .contain).accessibilityLabel("提醒类型")
            if kind == "翻译" { DLsiteWatchEditionUpdatesView(showingDates: $showingDates, dateRange: dateRange, dateRevision: dateRevision) }
            else { DLsiteCreatorUpdatesView(creatorKind: kind, showingDates: $showingDates, dateRange: dateRange, dateRevision: dateRevision).id(kind) }
        }
    }
}

struct DLsiteWatchEditionUpdatesView: View {
    @Environment(\.boxReminderRefreshRequest) private var boxRefreshRequest
    private var canRefresh: Bool { progress == nil && items.contains(where: \.enabled) }

    private struct Item: Identifiable {
        let id: String
        let title: String
        let stopped: Bool
        let enabled: Bool
        let cover: URL?
        let status: String
    }
    private struct Event: Identifiable {
        let source: String
        let title: String
        let cover: URL?
        let value: DLsiteWatchEditionEvent
        let tags: [DLsiteTimelineTag]
        var id: String { source + "|" + value.id }
    }
    @State private var records: [DLsiteEditionSubscription] = []
    @State private var wishlist: [DLsiteWatchRecord] = []
    @State private var directCode = ""
    @State private var addingDirect = false
    @State private var addMessage: String?
    @State private var ascending = false
    @State private var clearing: String?
    @State private var items: [Item] = []
    @State private var events: [Event] = []
    @State private var selected: Set<String> = []
    @State private var showingSelection = false
    @State private var showingMonitored = false
    @State private var monitorQuery = ""
    @State private var selectionQuery = ""
    @State private var context: ModelContext?
    @State private var progress: String?
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    @State private var showingArchive = false
    @State private var showStopped = false
    @State private var showsRowActions = false
    @State private var undoCodes: [String] = []
    @State private var unreadDays: [DLsiteTimelineDay] = []
    @State private var favoriteDays: [DLsiteTimelineDay] = []
    @State private var favoritesOnly = false
    @Binding var showingDates: Bool
    let dateRange: ClosedRange<Date>?
    let dateRevision: Int
    @State private var archiveDays: [DLsiteTimelineDay] = []
    @Environment(\.modelContext) private var parentContext
    @Environment(\.scenePhase) private var scene
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .footnote) private var fontSize = 14.0
    private var visibleEvents: [Event] { events.filter { event in
        favoritesOnly ? event.value.favorite == true : event.value.read == showingArchive && items.contains { $0.id == event.source && $0.enabled }
    } }
    var body: some View {
        let days = (favoritesOnly ? favoriteDays : showingArchive ? archiveDays : unreadDays)
            .filter { day in (dateRange?.contains(day.date) ?? true) }
        VStack(alignment: .leading, spacing: 0) {
            DLsiteUpdatesControls(archived: $showingArchive, favoritesOnly: $favoritesOnly, ascending: $ascending, showsRowActions: $showsRowActions, count: days.reduce(0) { $0 + $1.items.count }, dates: progress == nil ? { showingDates = true } : nil, datesActive: dateRange != nil,
                                  manageSymbol: "book", manage: { monitorQuery = ""; showingMonitored = true }) { clearing = "archive" }
            if !undoCodes.isEmpty { undoBanner.padding(.bottom, 8) }
            if let progress { HStack { ProgressView(); Text(progress).font(.caption); Spacer(); Button("停止") { task?.cancel() }.font(.caption) } }
            if days.isEmpty {
                Text(favoritesOnly ? "暂无收藏动态" : showingArchive ? "暂无归档动态" : "暂无翻译动态，可从管理入口选择监测作品。")
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).frame(maxWidth: .infinity, minHeight: 80)
            }
            DLsiteUpdatesTimeline(days: days, allowsCancellation: progress == nil, ascending: ascending, showsRowActions: showsRowActions, setRead: { id in
                if let event = events.first(where: { $0.id == id }) { setRead(!event.value.read, event: event) }
            }, toggleFavorite: { id in
                guard progress == nil, let context,
                      let event = events.first(where: { $0.id == id }),
                      let row = records.first(where: { $0.code == event.source }) else { return }
                do {
                    try DLsiteWatchEditions.setFavorite(event.value.favorite != true, id: event.value.id, for: row)
                    try context.save()
                    prepare()
                } catch { context.rollback(); message = error.localizedDescription }
            }, deleteArchived: { id in
                guard progress == nil, let context,
                      let event = visibleEvents.first(where: { $0.id == id && $0.value.read }),
                      let row = records.first(where: { $0.code == event.source }) else { return }
                do {
                    try DLsiteWatchEditions.clearArchive(for: row, only: event.value.id)
                    try context.save()
                    prepare()
                } catch { context.rollback(); message = error.localizedDescription }
            }, cancel: { id in
                if let event = events.first(where: { $0.id == id }) { stopMonitoring(event.source) }
            })
        }

        .onChange(of: dateRevision) {
            if let dateRange {
                let source = DLsiteReminderDates.sourceRange(dateRange)
                check(recent: true, recentDays: 365, selectedStart: source.lowerBound, selectedEnd: source.upperBound)
            }
        }
        .preference(key: BoxReminderRefreshAvailability.self, value: boxRefreshRequest != nil && canRefresh)
        .onChange(of: boxRefreshRequest) { _, request in
            if request != nil, canRefresh { check() }
        }
        .toolbar {
            if boxRefreshRequest == nil {
                ToolbarItem(placement: .topBarTrailing) { Button { check() } label: { PageActionSymbol(symbol: "arrow.clockwise") }.accessibilityLabel("手动检查翻译更新").disabled(!canRefresh) }
            }
        }
        .task { load() }
        .sheet(isPresented: Binding(get: { !showingMonitored && showingSelection }, set: { showingSelection = $0 }), onDismiss: cancelDirect) { selectionSheet }
        .sheet(isPresented: $showingMonitored) { monitoredSheet }
        .alert("翻译更新", isPresented: Binding(get: { !showingMonitored && message != nil }, set: { if !$0 { message = nil } })) { Button("好", role: .cancel) {} } message: { Text(message ?? "") }
        .confirmationDialog("清空归档？未读与收藏会保留，其余归档清空后不可恢复。", isPresented: Binding(get: { !showingMonitored && clearing == "archive" }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
            Button("清空归档", role: .destructive) { clearRecords(cancelled: false) }
        }
        .onChange(of: scene) { if scene != .active { task?.cancel() } }
        .onDisappear { task?.cancel() }
    }
    private var selectionSheet: some View {
        let needle = selectionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = wishlist.filter { needle.isEmpty || $0.title.localizedStandardContains(needle) || $0.code.localizedStandardContains(needle) }
        return LibraryNavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("输入门牌号或链接").font(.headline)
                    HStack {
                        TextField("RJ / BJ 编号或DLsite链接", text: $directCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        Button { addDirect() } label: {
                            if addingDirect { ProgressView() } else { Text("添加") }
                        }.disabled(addingDirect || DLsiteMetadataClient.code(from: directCode) == nil)
                    }.padding(16).homeGlass(radius: 18, showsFlowers: false)
                    if let addMessage { Text(addMessage).font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
                    Text("也可从心愿清单选择").font(.headline)
                    ForEach(visible) { item in
                        Button { if !selected.insert(item.code).inserted { selected.remove(item.code) } } label: {
                            HStack(spacing: 12) {
                                DLsiteUpdateArtwork(url: wishlistCover(item)).frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.system(size: 14)).workNamePrivacy().lineLimit(2)
                                    Text(item.code).font(.system(size: 12)).foregroundStyle(theme.palette.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: selected.contains(item.code) ? "checkmark.circle.fill" : "circle").foregroundStyle(theme.palette.accent)
                            }
                                .padding(16).frame(minHeight: 52).homeGlass(radius: 18, showsFlowers: false)
                        }.buttonStyle(.plain)
                    }
                    if wishlist.isEmpty { Text("心愿清单暂无作品，可以直接输入编号添加。").font(.footnote).foregroundStyle(theme.palette.secondaryText) }
                }.padding(20)
            }.searchable(text: $selectionQuery, prompt: "搜索标题或编号")
                .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("监测翻译")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { showingSelection = false } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                    ToolbarItem(placement: .confirmationAction) { Button { saveSelection() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("添加所选作品").disabled(addingDirect) }
                }
        }
    }
    private var monitoredSheet: some View {
        let needle = monitorQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = items.filter { (showStopped ? $0.stopped && !$0.enabled : $0.enabled) && (needle.isEmpty || $0.title.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle)) }
        return LibraryNavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    SettingsSegmentedControl(selection: $showStopped, values: [false, true], title: { $0 ? "已取消" : "监测中" }, accessibilityTitle: { $0 ? "已取消" : "监测中" }, label: "监测管理", fontSize: 14)
                    HStack {
                        if showStopped {
                            Button("清空已取消") { clearing = "cancelled" }.disabled(progress != nil || !items.contains(where: { !$0.enabled }))
                        } else {
                            Button("读取近30天") { check(recent: true) }.disabled(progress != nil || !items.contains(where: \.enabled))
                            Button("读取近一年") { check(recent: true, recentDays: 365) }.disabled(progress != nil || !items.contains(where: \.enabled))
                        }
                        Spacer()
                    }.font(.system(size: 13))
                    if !undoCodes.isEmpty { undoBanner }
                    ForEach(visible) { item in
                        HStack(spacing: 12) {
                            DLsiteUpdateArtwork(url: item.cover).frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).workNamePrivacy().font(.system(size: 14)).lineLimit(2)
                                Text(item.id + " · " + item.status).font(.system(size: 12)).foregroundStyle(theme.palette.secondaryText)
                            }
                            Spacer(minLength: 8)
                            Button { if showStopped { restoreMonitoring(item.id) } else { stopMonitoring(item.id) } } label: { RosterToolIcon(symbol: showStopped ? "arrow.uturn.backward" : "minus", subdued: true) }
                                .buttonStyle(.plain).disabled(progress != nil).accessibilityLabel((showStopped ? "恢复监测 " : "取消监测 ") + item.title)
                        }.padding(12).homeGlass(radius: 18, showsFlowers: false)
                    }
                    if visible.isEmpty { Text("没有匹配的监测作品").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).padding(20) }
                }.padding(20)
            }.searchable(text: $monitorQuery, prompt: "搜索标题或编号")
                .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("监测作品")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { selected = []; selectionQuery = ""; directCode = ""; addMessage = nil; showingSelection = true } label: { PageActionSymbol(symbol: "plus") }.accessibilityLabel("添加监测作品").disabled(progress != nil)
                    }
                    ToolbarItem(placement: .cancellationAction) { Button { showingMonitored = false } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("关闭") }
                }
                .sheet(isPresented: $showingSelection, onDismiss: cancelDirect) { selectionSheet }
                .confirmationDialog("清空已取消的监测及其记录？清空后不能撤回，不影响心愿清单。", isPresented: Binding(get: { clearing == "cancelled" }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
                    Button("清空已取消", role: .destructive) { clearRecords(cancelled: true) }
                }
                .alert("翻译监测", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("好", role: .cancel) {} } message: { Text(message ?? "") }
        }
    }
    @MainActor private func stopMonitoring(_ code: String) {
        guard progress == nil, let context, let record = records.first(where: { $0.code == code }) else { return }
        do { DLsiteWatchEditions.setMonitoring(false, for: record); try context.save(); undoCodes.append(code); prepare() }
        catch { context.rollback(); message = error.localizedDescription }
    }

    private var undoBanner: some View {
        DLsiteUpdatesUndoBanner(title: "已取消作品监测", canUndo: progress == nil) {
            if let id = undoCodes.last { restoreMonitoring(id) }
        } dismiss: {
            undoCodes.removeAll()
        }
    }
    @MainActor private func restoreMonitoring(_ code: String) {
        guard progress == nil, let context, let record = records.first(where: { $0.code == code }) else { return }
        do { DLsiteWatchEditions.setMonitoring(true, for: record, preservingBaseline: true); try context.save(); undoCodes.removeAll { $0 == code }; prepare() }
        catch { context.rollback(); message = error.localizedDescription }
    }

    @MainActor private func load() {
        do {
            let isolated = ModelContext(parentContext.container)
            isolated.autosaveEnabled = false
            wishlist = try isolated.fetch(FetchDescriptor<DLsiteWatchRecord>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)]))
            let existing = try isolated.fetch(FetchDescriptor<DLsiteEditionSubscription>())
            records = try DLsiteWatchEditions.migrate(wishlist, into: existing, context: isolated); context = isolated
            var changed = false
            for record in records {
                do { changed = try DLsiteWatchEditions.cleanArchive(for: record) || changed }
                catch { message = "部分更新记录暂不可读取，原记录已保留。" }
            }
            if changed { try isolated.save() }
            prepare()
        } catch { context?.rollback(); message = error.localizedDescription }
    }
    @MainActor private func prepare() {
        items = records.map { record in
            let status = record.editionError ?? record.editionCheckedAt.map { "检查于 " + $0.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))) } ?? "尚未检查"
            return Item(id: record.code, title: record.title.isEmpty ? record.code : record.title, stopped: record.editionStoppedAt != nil || record.editionBaseline != nil, enabled: record.watchesEditions, cover: wishlist.first(where: { $0.code == record.code }).flatMap { wishlistCover($0) } ?? record.coverURL.flatMap(URL.init(string:)), status: status)
        }
        var all: [Event] = []
        for record in records {
            do {
                let log = try record.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
                all += log.filter { record.watchesEditions || $0.favorite == true }.map { .init(source: record.code, title: record.title.isEmpty ? record.code : record.title, cover: items.first(where: { $0.id == record.code })?.cover, value: $0,
                    tags: WorkCV.split(record.creators ?? wishlist.first(where: { $0.code == record.code })?.creators ?? "").map { .init(kind: .cv, value: $0) }
                        + WorkCV.split(record.circle ?? wishlist.first(where: { $0.code == record.code })?.circle ?? "").map { .init(kind: .circle, value: $0) }
                        + [.init(kind: .code, value: $0.code), .init(kind: .language, value: $0.language)]) }
            } catch { message = "部分更新记录暂不可读取，原记录已保留。" }
        }
        events = all.sorted { $0.value.detectedAt == $1.value.detectedAt ? $0.id < $1.id : $0.value.detectedAt > $1.value.detectedAt }
        let timeline = events.map { event in
            DLsiteTimelineItem(id: event.id, title: event.title,
                date: event.value.releasedOn.flatMap { ListeningHistory.date($0) } ?? event.value.detectedAt,
                time: event.value.releasedOn == nil ? event.value.detectedAt.formatted(.dateTime.hour().minute()) : "发售",
                cover: event.cover, url: event.value.url, read: event.value.read, favorite: event.value.favorite == true,
                canCancel: items.contains { $0.id == event.source && $0.enabled }, tags: event.tags)
        }
        unreadDays = DLsiteTimelineDay.prepare(timeline.filter { !$0.read && $0.canCancel })
        archiveDays = DLsiteTimelineDay.prepare(timeline.filter { $0.read && $0.canCancel })
        favoriteDays = DLsiteTimelineDay.prepare(timeline.filter(\.favorite))
    }
    private func wishlistCover(_ row: DLsiteWatchRecord) -> URL? {
        row.coverOwner.flatMap { owner in row.coverFilename.flatMap { try? ArchivedWorkImage(owner: owner, filename: $0).url() } } ?? row.coverURL.flatMap(URL.init(string:))
    }
    @MainActor private func subscribe(code: String, title: String, cover: String?, creators: String?, circle: String?, in context: ModelContext) -> DLsiteEditionSubscription {
        if let row = records.first(where: { $0.code == code }) {
            DLsiteWatchEditions.setMonitoring(true, for: row, preservingBaseline: true)
            row.creators = creators ?? row.creators; row.circle = circle ?? row.circle
            return row
        }
        let row = DLsiteEditionSubscription(code: code, title: title, coverURL: cover)
        row.creators = creators; row.circle = circle
        context.insert(row); return row
    }
    @MainActor private func saveSelection() {
        guard !addingDirect, let context else { return }
        do {
            var created: [DLsiteEditionSubscription] = []
            for record in wishlist where selected.contains(record.code) {
                let row = subscribe(code: record.code, title: record.title, cover: record.coverURL, creators: record.creators, circle: record.circle, in: context)
                if !records.contains(where: { $0.code == row.code }) { created.append(row) }
                record.editionMigrated = true
            }
            try context.save(); records += created
            undoCodes.removeAll { selected.contains($0) }; showingSelection = false; prepare()
        } catch { context.rollback(); addMessage = error.localizedDescription }
    }
    @MainActor private func cancelDirect() {
        if addingDirect { task?.cancel() }
    }
    @MainActor private func addDirect() {
        guard !addingDirect, let context, let code = DLsiteMetadataClient.code(from: directCode) else { return }
        addingDirect = true; addMessage = nil
        task = Task { @MainActor in
            defer { addingDirect = false; task = nil }
            do {
                let snapshot = try await DLsiteMetadataClient().fetchWatch(code)
                try Task.checkCancellation()
                let row = subscribe(code: code, title: snapshot.title, cover: snapshot.cover?.absoluteString, creators: snapshot.creators, circle: snapshot.circle, in: context)
                if let old = wishlist.first(where: { $0.code == code }) { old.editionMigrated = true }
                try context.save()
                if !records.contains(where: { $0.code == code }) { records.insert(row, at: 0) }
                undoCodes.removeAll { $0 == code }; prepare(); directCode = ""; addMessage = "已添加 " + code
            } catch { context.rollback(); if !Task.isCancelled { addMessage = error.localizedDescription } }
        }
    }
    @MainActor private func clearRecords(cancelled: Bool) {
        guard progress == nil, let context else { clearing = nil; return }
        do {
            if cancelled {
                let kept = records.filter(\.watchesEditions)
                for row in records where !row.watchesEditions { context.delete(row) }
                try context.save(); records = kept; undoCodes = []
            } else {
                for row in records { try DLsiteWatchEditions.clearArchive(for: row) }
                try context.save()
            }
            clearing = nil; prepare()
        } catch { context.rollback(); clearing = nil; message = error.localizedDescription }
    }
    @MainActor private func setRead(_ read: Bool, event: Event) {
        guard let context, let record = records.first(where: { $0.code == event.source }) else { return }
        do { try DLsiteWatchEditions.setRead(read, id: event.value.id, for: record); try context.save(); prepare() }
        catch { context.rollback(); message = error.localizedDescription }
    }
    @MainActor private func check(recent: Bool = false, recentDays: Int = 30, selectedStart: Date? = nil, selectedEnd: Date? = nil) {
        guard progress == nil, let context else { return }
        let codes = records.filter(\.watchesEditions).map(\.code)
        guard !codes.isEmpty else { return }
        let backfilling = records.contains { $0.watchesEditions && $0.recentImportedAt == nil }
        progress = "准备检查…"
        task = Task { @MainActor in
            defer { progress = nil; task = nil }
            let client = DLsiteMetadataClient()
            let previousCount = events.count
            var failures = 0
            var batchDates: [String: DLsiteCreatorBatchDetail] = [:]
            for (index, code) in codes.enumerated() {
                guard !Task.isCancelled, let record = records.first(where: { $0.code == code }) else { break }
                progress = "检查 \(index + 1)／\(codes.count)"
                do {
                    let source = try await client.fetchWatchEditionSource(code)
                    try Task.checkCancellation()
                    let values = source.editions
                    if !source.voices.isEmpty { record.creators = source.voices.joined(separator: "、") }
                    if let circle = source.circle { record.circle = circle }
                    if recent || record.recentImportedAt == nil {
                        if record.editionBaseline == nil { try DLsiteWatchEditions.record(values, for: record, at: .now) }
                        let existing = Set(events.filter { $0.source == code }.map { $0.value.id })
                        let editions = values.filter { $0.language.uppercased() != "JPN" && !existing.contains($0.key) }
                        let missing = editions.map(\.code).filter { batchDates[$0] == nil }
                        for start in stride(from: 0, to: missing.count, by: 30) {
                            let chunk = Array(missing[start..<min(start + 30, missing.count)])
                            let details = try await client.creatorBatch(chunk)
                            try Task.checkCancellation()
                            batchDates.merge(details) { _, new in new }
                        }
                        var failure: Error?
                        for edition in editions {
                            try Task.checkCancellation()
                            guard let releasedAt = DLsiteWatchValues.releaseDate(batchDates[edition.code]?.release) else {
                                failure = DLsiteCreatorIndex.Failure.missingRelease; continue
                            }
                            try DLsiteWatchEditions.recordRecent(edition, releasedAt: releasedAt, for: record, at: .now, days: recent ? recentDays : 30, selectedStart: selectedStart, selectedEnd: selectedEnd)
                        }
                        if let failure { throw failure }
                        record.recentImportedAt = .now
                        record.editionError = nil; record.editionCheckedAt = .now
                    } else {
                        try DLsiteWatchEditions.record(values, for: record, at: .now)
                    }
                } catch {
                    if Task.isCancelled { break }
                    failures += 1; record.editionError = error.localizedDescription
                }
                do { try context.save(); prepare() } catch { context.rollback(); message = error.localizedDescription; return }
                if index + 1 < codes.count { do { try await Task.sleep(for: .seconds(1)) } catch { break } }
            }
            if (recent || backfilling) && !Task.isCancelled {
                showingArchive = false; favoritesOnly = false
                let range = selectedStart == nil ? "近\(recentDays)天" : "所选日期范围内的"
                message = "本次新增 \(max(0, events.count - previousCount)) 条" + range + "翻译记录。" + (failures > 0 ? "\(failures) 部作品未完成，可重试；成功记录保留。" : "")
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var boxReminderRefreshRequest: Int? = nil
}

struct BoxReminderRefreshAvailability: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
