import SwiftData
import SwiftUI

struct PlayerInformationPage {
    let ink: PlayerColors
    let landscape: Bool
    let close: () -> Void
    let openStory: ((UUID) -> Void)?

    var backdrop: some View {
        PlayerBackdrop(style: .normal, landscape: landscape, coverColors: ink.coverColors)
    }
}

/// 资料和推荐分别获得独立视口，长篇简介及资料分类切换不改变推荐起点。
struct PlayerInformationLayout<Archive: View>: View {
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showCodes = false
    let page: PlayerInformationPage
    let work: Work
    let overview: WorkOverview
    let hasArchive: Bool
    @ViewBuilder let archive: () -> Archive
    @Environment(\.appLayout) private var layout

    var body: some View {
        let ink = page.ink
        let inset = layout.pageInset + layout.visual(12)
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: page.close) {
                    RosterToolIcon(symbol: "chevron.right", active: true, subdued: true, enlarged: true,
                                   symbolColor: ink.toolSymbol, outlineColor: ink.toolOutline)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回播放器")
            }
            .padding(.horizontal, layout.visual(16))
            .frame(height: AppLayout.interactionHeight)

            GeometryReader { viewport in
                let height = viewport.size.height
                let gap = layout.visual(12)
                let archiveHeight = min(height * 0.49, layout.visual(425))
                if !hasArchive {
                    VStack(spacing: gap) {
                        workRow(ink)
                        related(ink)
                    }
                    .padding(.horizontal, inset)
                } else if page.landscape || height < 400 {
                    HStack(alignment: .top, spacing: gap) {
                        archiveColumn(ink, showCover: false)
                        related(ink)
                    }
                    .padding(.horizontal, inset)
                } else {
                    VStack(spacing: layout.visual(20)) {
                        archiveColumn(ink, showCover: true)
                            .frame(height: archiveHeight)
                            .padding(.horizontal, inset - layout.visual(6))
                        related(ink)
                            .padding(.horizontal, inset)
                    }
                }
            }
            .padding(.top, layout.visual(8))
            .padding(.bottom, layout.visual(8))
        }
        .foregroundStyle(ink.primaryText)
        .tint(ink.accent)
        .background { page.backdrop }
    }

    private func workRow(_ ink: PlayerColors) -> some View {
        PlaybackWorkCard(request: HomeGreetingCatalog.Snapshot(work), ink: ink, compact: true,
                         displayedTitle: work.presentedTitle(showCode: showCodes),
                         activate: page.openStory.map { open in { open(work.id) } })
    }

    private func archiveColumn(_ ink: PlayerColors, showCover: Bool) -> some View {
        VStack(alignment: .leading, spacing: layout.visual(10)) {
            if showCover {
                workRow(ink)
            } else {
                Text(work.presentedTitle(showCode: showCodes)).workNamePrivacy()
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            archive()
        }
        .padding(layout.visual(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background {
            let panel = RoundedRectangle(cornerRadius: layout.visual(20), style: .continuous)
            panel.fill(ink.coverToolbarInk != nil ? Color.white.opacity(0.38) : ink.primaryText.opacity(0.09))
                .overlay { panel.strokeBorder(ink.primaryText.opacity(0.15), lineWidth: layout.stroke(0.6)) }
        }
    }

    private func related(_ ink: PlayerColors) -> some View {
        PlayerRecommendations(work: work, ink: ink, overview: overview)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// 首页已有的作品摘要和主演关系只建立轻量的反向索引。播放器按需取 ID，不持有全库档案。
@MainActor @Observable final class PlayerRecommendationIndex {
    nonisolated struct Memberships: Sendable {
        var actors: [String: [UUID]] = [:]
        var circles: [String: [UUID]] = [:]

        mutating func add(_ id: UUID, info: LibraryWorkInfo) {
            for name in info.names(for: .actors) { actors[name, default: []].append(id) }
            for name in info.names(for: .circles) { circles[name, default: []].append(id) }
        }
    }

    /// 只在匹配的 ID 中抽样，将上批排到最后。候选不足两批时优先展示新项。
    nonisolated static func sample(_ matches: [UUID], previous: [UUID], limit: Int, refresh: Bool) -> [UUID] {
        guard limit > 0 else { return [] }
        let retained = previous.filter(matches.contains)
        var batch = refresh ? [] : Array(retained.prefix(limit))
        if batch.count == limit { return batch }
        var remaining = matches.filter { !retained.contains($0) }
        while batch.count < limit, !remaining.isEmpty {
            let i = Int.random(in: remaining.indices)
            remaining.swapAt(i, remaining.count - 1)
            batch.append(remaining.removeLast())
        }
        if refresh && batch.count < limit {
            batch += retained.shuffled().prefix(limit - batch.count)
        }
        return batch
    }

    struct Links<Key: Hashable>: Equatable {
        var keys: [UUID: [Key]] = [:]
        var members: [Key: [UUID]] = [:]

        mutating func add(_ ids: [UUID], group: Key) {
            guard ids.count > 1 else { return }
            members[group] = ids
            for id in ids { keys[id, default: []].append(group) }
        }

        func matches(_ id: UUID) -> Set<UUID> {
            var result = Set<UUID>()
            for key in keys[id] ?? [] { result.formUnion(members[key] ?? []) }
            result.remove(id)
            return result
        }
    }

    private(set) var memberships: Memberships?
    // 与首页共用同一份只读字典，避免换批时再次进入档案解析和封面路径检查。
    private(set) var information: [UUID: LibraryWorkInfo] = [:]

    func install(_ memberships: Memberships, information: [UUID: LibraryWorkInfo]) {
        self.information = information
        self.memberships = memberships
        revision &+= 1
    }
    var series = Links<UUID>() { didSet { if oldValue != series { revision &+= 1 } } }
    private var leads = Links<String>()
    private(set) var revision = 0

    static func seriesLinks(_ works: [Work]) -> Links<UUID> {
        var groups: [UUID: [UUID]] = [:]
        for work in works where !work.isDeleted && !work.isHidden && work.trashedAt == nil {
            for series in work.storySeries { groups[series.id, default: []].append(work.id) }
        }
        var result = Links<UUID>()
        for (key, ids) in groups { result.add(ids, group: key) }
        return result
    }

    func updateLeads(_ entries: [PickEntry]) {
        var result = Links<String>()
        for entry in entries {
            result.add(entry.leadingWorkIDs, group: entry.id)
        }
        guard result != leads else { return }
        leads = result
        revision &+= 1
    }

    func related(to id: UUID) -> [(UUID, String)] {
        let sameLead = leads.matches(id)
        let sameSeries = series.matches(id)
        return sameLead.union(sameSeries).map { other in
            let reason = [sameLead.contains(other) ? "同主角" : nil, sameSeries.contains(other) ? "同系列" : nil]
                .compactMap { $0 }.joined(separator: " · ")
            return (other, reason)
        }.sorted { $0.0.uuidString < $1.0.uuidString }
    }
}

struct PlayerRecommendations: View {
    let work: Work
    let ink: PlayerColors
    @Environment(\.appLayout) private var layout
    let overview: WorkOverview
    @Environment(PlayerRecommendationIndex.self) private var index: PlayerRecommendationIndex?
    @Environment(LibraryNavigation.self) private var navigation
    @State private var selection = Section.related
    @State private var page = 0
    @State private var pageCount = 0
    @State private var rows: [Row] = []
    @State private var names: [String] = []
    @State private var showsNames = false
    @State private var chosenName: String?
    @State private var canRefresh = false
    @State private var refresh = 0
    @State private var appliedRefresh = 0
    @State private var samples: [Section: [UUID]] = [:]
    @State private var loadingID: UUID?
    @State private var message: String?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.modelContext) private var context
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showCodes = false

    private enum Section: String, CaseIterable {
        case related = "相关作品", actors = "CV", circles = "社团"
    }

    private struct Row: Identifiable, Equatable {
        let id: UUID
        let title: String
        let cover: URL?
        let reason: String
    }

    private struct Input: Equatable {
        let id: UUID
        let section: Section
        let version: Int
        let page: Int
        let refresh: Int
        let showCodes: Bool
    }

    var body: some View {
        let request = Input(id: work.id, section: selection, version: index?.revision ?? 0,
                            page: page, refresh: refresh, showCodes: showCodes)
        VStack(spacing: layout.visual(4)) {
            HStack(spacing: 2) {
                ReviewSectionControls(options: Section.allCases, section: selection,
                                      selectedInk: ink.primaryText, unselectedInk: ink.secondaryText,
                                      selectionFill: ink.secondaryText.opacity(0.12),
                                      underline: ink.accent.opacity(0.45), compact: true) { next in
                    guard selection != next else { return }
                    selection = next
                    appliedRefresh = refresh
                }
                if selection != .related {
                    if canRefresh {
                        Button { refresh += 1 } label: { actionCapsule("shuffle") }
                            .accessibilityLabel("随机换一批")
                    }
                    if !names.isEmpty { moreButton }
                }
            }
            .buttonStyle(.plain)
            if index?.memberships == nil {
                ProgressView().frame(height: 64)
            } else {
                recommendations
            }
        }
        .foregroundStyle(ink.primaryText)
        .tint(ink.accent)
        .task(id: request) {
            loadBatch(request)
        }
        .task(id: loadingID) {
            if let loadingID { await play(loadingID) }
        }
        .alert("作品播放", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func loadBatch(_ input: Input) {
        guard !Task.isCancelled else { return }
        guard let index, let memberships = index.memberships else {
            rows = []
            return
        }
        let current = input.id
        var reasons: [UUID: String] = [:]
        var ids: [UUID] = []
        var options: [String] = []
        let limit = 5
        if input.section == .related {
            let matches = index.related(to: current)
            pageCount = (matches.count + limit - 1) / limit
            let validPage = min(input.page, max(0, pageCount - 1))
            if validPage != page { page = validPage; return }
            for (id, label) in matches.dropFirst(validPage * limit).prefix(limit) {
                ids.append(id)
                reasons[id] = label
            }
            canRefresh = false
        } else {
            let actors = input.section == .actors
            options = actors ? WorkSupportingCast.credits(for: work, overview: overview)
                .filter { !$0.supporting }.map(\.name) : LibraryWorkInfo.circleNames(in: overview)
            let lookup = actors ? memberships.actors : memberships.circles
            var seen: Set<UUID> = [current]
            var matches: [UUID] = []
            for name in options {
                for id in lookup[name] ?? [] where seen.insert(id).inserted { matches.append(id) }
            }
            canRefresh = matches.count > limit
            ids = PlayerRecommendationIndex.sample(matches, previous: samples[input.section] ?? [],
                                                   limit: limit, refresh: input.refresh != appliedRefresh)
            appliedRefresh = input.refresh
            for id in ids {
                reasons[id] = options.filter { lookup[$0]?.contains(id) == true }.joined(separator: " · ")
            }
            samples[input.section] = ids
        }

        names = options
        guard !ids.isEmpty else { rows = []; return }
        let selectedIDs = ids
        let query = FetchDescriptor<Work>(predicate: #Predicate {
            selectedIDs.contains($0.id) && !$0.isHidden && $0.trashedAt == nil
        })
        do {
            let stories = try context.fetch(query)
            guard !Task.isCancelled, current == work.id else { return }
            rows = ids.compactMap { id in
                guard let story = stories.first(where: { $0.id == id }), !story.isDeleted, !story.isHidden, story.trashedAt == nil else { return nil }
                return Row(id: id, title: story.presentedTitle(showCode: input.showCodes),
                           cover: index.information[id]?.cover, reason: reasons[id] ?? "")
            }
        } catch {
            guard !Task.isCancelled else { return }
            rows = []
            message = error.localizedDescription
        }
    }

    @ViewBuilder private var recommendations: some View {
        let queued = Set(player.pendingItems.filter { $0.kind == .work }.map(\.id))
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text(selection == .related ? "暂无相关作品" : "暂无\(selection.rawValue)作品").font(.subheadline)
                    .foregroundStyle(ink.secondaryText).padding(.vertical, 20)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            recommendation(row, queued: queued.contains(row.id))
                                .overlay(alignment: .bottom) {
                                    if row.id != rows.last?.id {
                                        Divider().overlay(ink.theme.palette.border.opacity(0.4))
                                            .allowsHitTesting(false)
                                    }
                                }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(rows.map(\.id))
            }
            if selection == .related {
                if pageCount > 1 {
                    HStack(spacing: 0) {
                        Button { page -= 1 } label: {
                            Image(systemName: "chevron.left").frame(width: 38, height: 44)
                        }.disabled(page == 0).accessibilityLabel("上一页")
                        Text("\(page + 1)/\(pageCount)").font(.caption.monospacedDigit())
                        Button { page += 1 } label: {
                            Image(systemName: "chevron.right").frame(width: 38, height: 44)
                        }.disabled(page + 1 >= pageCount).accessibilityLabel("下一页")
                    }.font(.caption.weight(.semibold))
                }

            }
        }
        .buttonStyle(.plain)
    }

    private func actionCapsule(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(ink.accent)
            .frame(width: 32, height: 24)
            .background(Color.white.opacity(0.12), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.22)) }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var moreButton: some View {
        let category: LibraryCategory = selection == .actors ? .actors : .circles
        return Button {
            if names.count == 1, let name = names.first {
                openCategory(category, name: name)
            } else {
                showsNames = true
            }
        } label: {
            actionCapsule("ellipsis")
        }
        .accessibilityLabel("更多")
        .compactOptionPopoverAnchor(isPresented: $showsNames) {
            CompactOptionPopover(rowCount: names.count, width: 200) {
                ForEach(names, id: \.self) { name in
                    CompactOptionRow(title: name) {
                        chosenName = name
                        showsNames = false
                    }
                }
            }.onDisappear {
                guard let chosenName else { return }
                self.chosenName = nil
                openCategory(category, name: chosenName)
            }
        }
    }

    private func openCategory(_ category: LibraryCategory, name: String) {
        navigation.path.append(.category(LibraryCategoryFilter(category: category, name: name)))
    }

    private func recommendation(_ row: Row, queued: Bool) -> some View {
        let coverSize = layout.visual(48)
        return HStack(spacing: layout.visual(12)) {
            LocalArtwork(url: row.cover, maximumPixels: 240)
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: layout.visual(8)))
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).playbackRowTitle(lineLimit: 1)
                Text(row.reason).font(.caption).foregroundStyle(ink.secondaryText).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                Button { loadingID = row.id } label: {
                    Group {
                        if loadingID == row.id { ProgressView() }
                        else { PlaybackQueueRowActionLabel(symbol: "play.fill", tint: ink.accent) }
                    }.frame(width: 44, height: 44)
                }.accessibilityLabel("立即播放")
                Button {
                    guard let target = target(row.id) else { return }
                    message = player.enqueueWork(target)
                } label: {
                    PlaybackQueueRowActionLabel(symbol: queued ? "checkmark" : "text.badge.plus", tint: ink.accent)
                }.disabled(queued).accessibilityLabel(queued ? "已加入队列" : "加入队列")
            }.foregroundStyle(ink.accent)
            .disabled(loadingID != nil)
        }
        .frame(minHeight: max(AppLayout.interactionHeight, layout.visual(60)))
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
    }

    private func target(_ id: UUID) -> Work? {
        let query = FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })
        guard let story = try? context.fetch(query).first, !story.isDeleted, !story.isHidden, story.trashedAt == nil else {
            message = "这部作品已不可用。"
            return nil
        }
        return story
    }

    private func play(_ id: UUID) async {
        defer { if loadingID == id { loadingID = nil } }
        guard let story = target(id) else { return }
        let startingWorkID = player.currentTrack?.workID
        do {
            let content = try await TrackStore.loadPresentation(for: story, context: context)
            guard !Task.isCancelled, player.currentTrack?.workID == startingWorkID, target(id) != nil else { return }
            guard let start = WorkQuickListening.start(in: content, for: story, resume: resumePlayback),
                  let record = story.tracks.first(where: { $0.id == start.track.id }) else {
                message = "这部作品暂无可播放的音轨。"
                return
            }
            if !player.play(track: record, cover: content.overview.cover, subtitle: start.track.subtitle,
                            queue: PlaybackQueueItem.items(for: story, presentation: content)) {
                message = player.error ?? "请稍后再试。"
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}
