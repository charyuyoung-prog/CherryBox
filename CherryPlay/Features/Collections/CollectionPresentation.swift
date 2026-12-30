import SwiftUI
import SwiftData
import UIKit

/// 收藏夹与播放列表共用的题头，封面和资料明确分区。
struct CollectionDetailHeader: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let detail: String
    let cover: URL?
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var descriptionFontSize: CGFloat = 15
    @ScaledMetric(relativeTo: .subheadline) private var coverWidth: CGFloat = 120

    var body: some View {
            VStack(alignment: .leading, spacing: adaptive.visual(10)) {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(5))
                    .background(theme == .day ? Color.white.opacity(0.74) : theme.palette.accent.opacity(0.12), in: Capsule())
                    .overlay { Capsule().strokeBorder(theme.palette.accent.opacity(0.18), lineWidth: adaptive.stroke(0.5)) }
                    .accessibilityAddTraits(.isHeader)
                WorkDetailTitle(text: detail, fontSize: 15, serif: false, secondary: true,
                                lineLimit: 3)
                    .frame(height: ceil(UIFont.systemFont(ofSize: descriptionFontSize).lineHeight * 3), alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(adaptive.visual(16))
                    .background {
                        let shape = RoundedRectangle(cornerRadius: adaptive.visual(16))
                        shape.fill(.ultraThinMaterial)
                        shape.fill(theme == .day ? theme.palette.surface.opacity(0.62)
                                   : Color(red: 0.32, green: 0.31, blue: 0.43).opacity(0.85))
                        shape.fill(LinearGradient(colors: [.white.opacity(theme == .day ? 0.10 : 0.06), .clear],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                    .overlay {
                        RoundedRectangle(cornerRadius: adaptive.visual(16)).strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.04)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: adaptive.stroke(0.5))
                    }
                    .accessibilityHidden(detail.isEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.leading, coverWidth + 12)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    LocalArtwork(url: cover).frame(width: coverWidth, height: geometry.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                        .accessibilityHidden(true)
                }
            }
        .padding(adaptive.visual(12))
        .background { CollectionHeaderTint() }
        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(24)))
        .shadow(color: .black.opacity(theme == .day ? 0.08 : 0.18), radius: 10, y: 4)
        .overlay {
            RoundedRectangle(cornerRadius: adaptive.visual(24)).strokeBorder(theme.palette.accent.opacity(theme == .day ? 0.22 : 0.35), lineWidth: adaptive.stroke(0.5))
        }
    }
}

struct CollectionPlaybackActions: View {
    @Environment(\.appLayout) private var adaptive
    let play: () -> Void
    let shuffle: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(6)) {
            Button(action: play) {
                Label("播放", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, adaptive.visual(46)))
                    .foregroundStyle(theme.palette.surface)
                    .background(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
            }
            Button(action: shuffle) {
                Label("随机播放", systemImage: "shuffle")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, adaptive.visual(46)))
                    .foregroundStyle(theme.palette.primaryText)
                    .homeGlass(radius: adaptive.visual(16), showsFlowers: false)
            }
        }.buttonStyle(.plain)
    }
}

struct CollectionWorkRow: View {
    @Environment(\.appLayout) private var adaptive
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    let work: Work
    let information: LibraryWorkInfo?
    let trackID: UUID?
    var review: String = ""
    var showsPlayButton = true
    var sortDetail: String? = nil
    var onOpen: (() -> Void)? = nil
    var onPlaybackOptions: (() -> Void)? = nil
    var onOptions: (() -> Void)? = nil
    let play: () -> Void
    @Environment(\.appTheme) private var theme
    @State private var reviewExpanded = false
    @State private var reviewOverflows = false

    var body: some View {
        if let onOpen, let onPlaybackOptions {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                HStack(spacing: adaptive.visual(12)) {
                    HStack(spacing: adaptive.visual(12)) {
                        CollectionListArtwork(cover: information?.cover)
                        workHeading
                    }
                    .collectionWorkPress(open: onOpen, options: onPlaybackOptions)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onOpen() }
                    .accessibilityAction(named: "作品播放选项", onPlaybackOptions)

                    if let onOptions {
                        Button(action: onOptions) {
                            CollectionListActionIcon(symbol: "ellipsis")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("作品选项")
                    }
                }

                if !review.isEmpty {
                    let tapReview = {
                        if reviewOverflows { reviewExpanded.toggle() }
                        else { onOpen() }
                    }
                    CollectionReviewText(text: review, expanded: $reviewExpanded, overflows: $reviewOverflows)
                        .collectionWorkPress(open: tapReview, options: onPlaybackOptions)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { tapReview() }
                        .accessibilityAction(named: "作品播放选项", onPlaybackOptions)
                }
            }
            .collectionListCard()
        } else {
            CollectionMediaCard(cover: information?.cover, trackID: trackID, play: play,
                                showsPlayButton: showsPlayButton, growsWithContent: !review.isEmpty || sortDetail != nil) {
                NavigationLink(value: LibraryRoute.work(work.id)) {
                    VStack(alignment: .leading, spacing: adaptive.visual(6)) {
                        workHeading
                        if !review.isEmpty {
                            CollectionReviewText(text: review, expanded: $reviewExpanded, overflows: $reviewOverflows)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if review.isEmpty {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }

    private var workHeading: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            Text(work.presentedTitle(showCode: showWorkCodes)).workNamePrivacy()
                .font(.system(onOpen == nil ? .caption : .subheadline, design: .serif).weight(.semibold))
                .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(information?.actors ?? "声优未填写").font(.caption2)
                .foregroundStyle(theme.palette.accent).lineLimit(1)
            if let sortDetail {
                Text(sortDetail).font(.caption2).foregroundStyle(theme.palette.secondaryText)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct CollectionListArtwork: View {
    @Environment(\.appLayout) private var adaptive
    let cover: URL?

    var body: some View {
        LocalArtwork(url: cover)
            .frame(width: adaptive.visual(76), height: adaptive.visual(76))
            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
            .accessibilityHidden(true)
    }
}

struct CollectionListActionIcon: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    let symbol: String
    var active = false

    var body: some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? theme.palette.accent : theme.palette.primaryText)
            .frame(width: adaptive.visual(34), height: adaptive.visual(32))
            .background(theme.palette.accent.opacity(active ? 0.2 : 0.1),
                        in: RoundedRectangle(cornerRadius: adaptive.visual(10)))
            .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
            .contentShape(Rectangle())
    }
}

private struct CollectionListCardStyle: ViewModifier {
    @Environment(\.appLayout) private var adaptive

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, adaptive.visual(12))
            .padding(.vertical, adaptive.visual(8))
            .frame(maxWidth: 760)
            .homeGlass(radius: adaptive.visual(22), showsFlowers: false)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: adaptive.visual(6), leading: adaptive.pageInset,
                                      bottom: adaptive.visual(6), trailing: adaptive.pageInset))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

extension View {
    func collectionListCard() -> some View {
        modifier(CollectionListCardStyle())
    }

    func collectionWorkPress(open: @escaping () -> Void, options: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.4, maximumDistance: 10)
                    .exclusively(before: TapGesture())
                    .onEnded { outcome in
                        switch outcome {
                        case .first(true):
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            options()
                        case .second:
                            open()
                        case .first(false):
                            break
                        }
                    }
            )
    }
}

nonisolated enum CollectionListeningPeriod: String, CaseIterable, Identifiable {
    case all, week, month
    var id: Self { self }
    var title: String { switch self { case .all: "累计"; case .week: "近7天"; case .month: "近30天" } }
    var sortTitle: String { switch self { case .all: "累计收听"; case .week: "7天累计收听"; case .month: "30天累计收听" } }
    var days: Int? { switch self { case .all: nil; case .week: 7; case .month: 30 } }
}

/// 时长来自原统计，不用最近播放时间猜测一段时期内的收听量。
struct CollectionListeningSummary {
    let seconds: Double
    let lastListened: Date?

    init(tracks: [Track], period: CollectionListeningPeriod = .all) {
        var seen = Set<UUID>()
        let tracks = WorkVisibility.visibleTracks(tracks).filter { seen.insert($0.id).inserted }
        lastListened = tracks.compactMap(\.lastListenedAt).max()
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: Date())
        let interval: DateInterval?
        if let days = period.days,
           let start = calendar.date(byAdding: .day, value: 1 - days, to: today),
           let end = calendar.date(byAdding: .day, value: 1, to: today) {
            interval = DateInterval(start: start, end: end)
        } else { interval = nil }
        seconds = tracks.reduce(0) { total, track in
            if let interval {
                return total + ListeningHistory.decode(track.listeningDays)
                    .filter { $0.seconds.isFinite && $0.seconds > 0 && ListeningHistory.contains($0, in: interval) }
                    .reduce(0) { $0 + $1.seconds }
            }
            return total + (track.playbackSeconds.isFinite ? max(0, track.playbackSeconds) : 0)
        }
    }
}

nonisolated enum CollectionMemberSort: String, Identifiable {
    case listOrder, title, imported, duration, listened, random, released, purchased, totalListening, totalSpending, added, workTitle
    var id: Self { self }
    var title: String {
        switch self {
        case .listOrder: "自定义顺序"
        case .title: "音轨名称"
        case .workTitle: "作品名称"
        case .imported: "最近导入"
        case .added: "最近添加"
        case .duration: "时长"
        case .listened: "最近收听"
        case .random: "随机"
        case .released: "发售时间"
        case .purchased: "购入日期"
        case .totalListening: "累计收听"
        case .totalSpending: "累计消费"
        }
    }

    var rosterTitle: String {
        switch self {
        case .title: "作品名"
        default: title
        }
    }

    static func orderedByLastListened<Item>(_ items: [Item], descending: Bool, date: (Item) -> Date?) -> [Item] {
        items.enumerated().map { (offset: $0.offset, item: $0.element, date: date($0.element)) }.sorted {
            switch ($0.date, $1.date) {
            case let (left?, right?) where left != right: return descending ? left > right : left < right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.offset < $1.offset
            }
        }.map(\.item)
    }

    static func randomized<Item: Identifiable>(_ items: [Item], seed: UInt64) -> [Item] where Item.ID == UUID {
        let ranked = items.map { item in
            (item: item, rank: LibrarySort.randomRank(item.id.uuidString, seed: seed))
        }
        return ranked.sorted { lhs, rhs in
            lhs.rank == rhs.rank ? lhs.item.id.uuidString < rhs.item.id.uuidString : lhs.rank < rhs.rank
        }.map { $0.item }
    }
}

/// 成员排序与正倒序分开，收听统计排序仍只放在总览。
struct CollectionMemberControls: View {
    @Environment(\.appLayout) private var adaptive
    let count: String
    let options: [CollectionMemberSort]
    @Binding var sort: CollectionMemberSort
    @Binding var descending: Bool
    let reshuffle: () -> Void
    var adjustOrder: () -> Void = {}
    var manageMembers: (() -> Void)? = nil
    var canManageMembers = true
    var usesRosterLabels = false
    var moreSortOptions: [CollectionMemberSort] = []
    var dateRange = RosterDateRange()
    var openDateFilter: (() -> Void)? = nil
    var showReviews: Binding<Bool>? = nil
    var showContentElements: Binding<Bool>? = nil
    @Environment(\.appTheme) private var theme
    @State private var showingSort = false
    @State private var showingMoreSorts = false
    @State private var pendingAdjustment = false

    var body: some View {
        RosterControlsRow(enlarged: true, keepsSingleLine: true) {
            Button {
                withTransaction(playerPopupTransaction) {
                    showingMoreSorts = false
                    showingSort.toggle()
                }
            } label: {
                HStack(spacing: adaptive.visual(4)) {
                    Text(count + " · " + optionTitle(sort))
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.caption).foregroundStyle(theme.palette.secondaryText)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .modifier(RosterSummaryFrame(enlarged: true))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingSort.transaction(playerPopupTransaction), attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                sortingPanel
            }
            .accessibilityLabel("成员排序：\(optionTitle(sort))")
        } tools: {
            HStack(spacing: adaptive.visual(4)) {
                if let openDateFilter {
                    Button(action: openDateFilter) {
                        RosterToolIcon(symbol: "calendar", active: dateRange.isActive, subdued: true,
                                       enlarged: true, hitWidth: adaptive.browserToolHitWidth)
                    }.buttonStyle(.plain).accessibilityLabel("日期筛选").accessibilityValue(dateRange.title)
                }
                if let showReviews {
                    Button { showReviews.wrappedValue.toggle() } label: {
                        RosterToolIcon(symbol: showReviews.wrappedValue ? "quote.bubble.fill" : "quote.bubble",
                                       active: showReviews.wrappedValue, subdued: true, enlarged: true, hitWidth: adaptive.browserToolHitWidth)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("短评")
                    .accessibilityValue(showReviews.wrappedValue ? "显示" : "隐藏")
                    .accessibilityHint("轻点切换短评显示")
                }
                if let showContentElements {
                    TrackContentElementsButton(isOn: showContentElements, enlarged: true, hitWidth: adaptive.browserToolHitWidth)
                }
                if sort == .random {
                    Button(action: reshuffle) { RosterToolIcon(symbol: "shuffle", subdued: true, enlarged: true, hitWidth: adaptive.browserToolHitWidth) }
                        .buttonStyle(.plain).accessibilityLabel("随机换一批")
                }
                if let manageMembers {
                    Button(action: manageMembers) {
                        RosterToolIcon(symbol: "checklist", subdued: true, enlarged: true,
                                       hitWidth: adaptive.browserToolHitWidth)
                    }.buttonStyle(.plain).disabled(!canManageMembers).accessibilityLabel("快速管理")
                }
                Button { descending.toggle() } label: {
                    RosterToolIcon(symbol: descending ? "arrow.down" : "arrow.up", subdued: true, enlarged: true, hitWidth: adaptive.browserToolHitWidth)
                }.buttonStyle(.plain).disabled(sort == .listOrder || sort == .random)
                    .opacity(sort == .random ? 0.4 : 1)
                    .accessibilityLabel(descending ? "切换升序" : "切换降序")
            }
        }
    }
    private var sortingPanel: some View {
        let visibleOptions = showingMoreSorts ? moreSortOptions : options
        let hasMore = !moreSortOptions.isEmpty
        return CompactOptionPopover(rowCount: visibleOptions.count + (hasMore && !showingMoreSorts ? 2 : 1), dividerCount: 1) {
            if showingMoreSorts {
                CompactOptionRow(title: "返回", symbol: "chevron.left") {
                    withTransaction(playerPopupTransaction) { showingMoreSorts = false }
                }
                CompactOptionDivider()
            }
            ForEach(visibleOptions) { option in
                CompactOptionRow(title: optionTitle(option), selected: sort == option) {
                    sort = option
                    if [.listOrder, .added, .listened, .totalListening, .totalSpending].contains(option) { descending = true }
                    showingSort = false
                }
            }
            if !showingMoreSorts {
                if hasMore {
                    CompactOptionRow(title: "更多", symbol: "ellipsis", selected: moreSortOptions.contains(sort)) {
                        withTransaction(playerPopupTransaction) { showingMoreSorts = true }
                    }
                }
                CompactOptionDivider()
                CompactOptionRow(title: "调整自定义顺序") { pendingAdjustment = true; showingSort = false }
            }
        }.onDisappear { if pendingAdjustment { pendingAdjustment = false; adjustOrder() } }
    }

    private func optionTitle(_ sort: CollectionMemberSort) -> String { usesRosterLabels ? sort.rosterTitle : sort.title }
}

/// 紧凑作品与音轨卡，封面贴边渐隐，播放和文字操作分开。
struct CollectionMediaCard<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    let cover: URL?
    let trackID: UUID?
    let play: () -> Void
    var showsPlayButton = true
    var growsWithContent = false
    @ViewBuilder let content: () -> Content
    @ScaledMetric(relativeTo: .caption) private var cardHeight: CGFloat = 88

    var body: some View {
        HStack(spacing: adaptive.visual(6)) { content() }
            .padding(.leading, adaptive.visual(100)).padding(.trailing, adaptive.visual(12)).padding(.vertical, adaptive.visual(8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: adaptive.visual(cardHeight), maxHeight: growsWithContent || adaptive.visualScale < 1 ? nil : cardHeight)
            .background {
                GeometryReader { geometry in
                    LocalArtwork(url: cover).frame(width: adaptive.visual(108), height: geometry.size.height)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.47),
                                .init(color: .white.opacity(0.45), location: 0.70),
                                .init(color: .clear, location: 0.90),
                                .init(color: .clear, location: 1)
                            ], startPoint: .leading, endPoint: .trailing)
                        }.offset(x: -adaptive.visual(4)).accessibilityHidden(true)
                }
            }
            .homeGlass(radius: adaptive.visual(22), showsFlowers: false)
            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(22)))
            .overlay(alignment: .leading) {
                if showsPlayButton {
                    CollectionPlayButton(trackID: trackID, play: play, expandsHitArea: true)
                }
            }
    }
}

/// 各种展示方式共用原有播放按钮，切换布局不减少播放操作。
struct CollectionPlayButton: View {
    @Environment(\.appLayout) private var adaptive
    let trackID: UUID?
    let play: () -> Void
    var expandsHitArea = false
    var workID: UUID? = nil
    @Environment(PlaybackStore.self) private var player
    var body: some View {
        let playing = player.isPlaying && ((trackID != nil && player.currentTrack?.id == trackID)
            || (workID != nil && player.currentTrack?.workID == workID))
        Button { if playing && workID == nil { player.pause() } else { play() } } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: adaptive.symbol(14), weight: .semibold)).foregroundStyle(.white)
                .frame(width: adaptive.visual(30), height: adaptive.visual(30)).background(.black.opacity(0.4), in: Circle())
                .frame(width: expandsHitArea ? adaptive.visual(76) : (workID != nil || adaptive.visualScale < 1 ? 44 : nil), height: workID != nil || adaptive.visualScale < 1 ? 44 : nil)
                .frame(maxHeight: expandsHitArea ? .infinity : nil).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(playing ? "暂停" : "播放")
    }
}

/// 收藏详情页已有的日间粉色／夜间灰紫渐变，供轻薄玻璃透出同一配色。
struct CollectionHeaderTint: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        LinearGradient(colors: theme == .day
                       ? [Color(red: 0.89, green: 0.79, blue: 0.83), Color(red: 0.86, green: 0.75, blue: 0.80)]
                       : [Color(red: 0.25, green: 0.24, blue: 0.35), Color(red: 0.23, green: 0.22, blue: 0.33)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct CollectionWorkLabel: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let cover: URL?
    var actors = ""
    var titleStyle: Font.TextStyle = .caption
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(6)) {
            LocalArtwork(url: cover).frame(width: adaptive.visual(56), height: adaptive.visual(56))
                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12))).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: adaptive.visual(6)) {
                Text(title).workNamePrivacy()
                    .font(.system(titleStyle, design: .serif).weight(.semibold))
                    .foregroundStyle(theme.palette.primaryText).lineLimit(2)
                if !actors.isEmpty {
                    Text(actors).font(.caption2).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct CollectionSelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
    }
}

extension View {
    func collectionManagementStyle(_ theme: AppTheme) -> some View {
        font(.subheadline).textCase(nil).listSectionSpacing(16)
            .scrollContentBackground(.hidden).background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
    }
}

extension Array {
    /// 将匹配项放到前面，两个部分都沿用各自原有的顺序。
    func movingToFront(where isPreferred: (Element) -> Bool) -> [Element] {
        var preferred: [Element] = []
        var remaining: [Element] = []
        for element in self {
            if isPreferred(element) { preferred.append(element) }
            else { remaining.append(element) }
        }
        return preferred + remaining
    }
}

/// 只在搜索开启或成员资料变化时准备，按作品共享一次档案解码。
@MainActor enum CollectionSearch {
    static func index(works: [Work], tracks: [Track] = []) -> [UUID: String] {
        var byWork: [UUID: Work] = [:]
        for work in works where !work.isDeleted { byWork[work.id] = work }
        for track in tracks {
            if let work = track.work, !work.isDeleted { byWork[work.id] = work }
        }
        let wholeWorks = Set(works.map(\.id))
        let selectedTracks = Dictionary(grouping: tracks, by: { $0.work?.id })
        var index: [UUID: String] = [:]
        for work in byWork.values {
            let archive = WorkMetadataArchive.read(work.overviewArchive)
            let overview = archive?.applying(to: WorkOverview()) ?? WorkOverview()
            let names = WorkIntroduction.characters(from: work.customCharacters ?? overview.characters).map(\.name)
            let voices = WorkSupportingCast.leadingNames(for: WorkRoleCVStore.source(for: work, overview: overview))
            let fields = [work.displayTitle(fallback: archive?.importFallbackTitle ?? ""), LibraryWorkInfo.circleNames(in: overview).joined(separator: "\n")] + names + voices
            let members = wholeWorks.contains(work.id) ? work.tracks : (selectedTracks[work.id] ?? [])
            var trackNames: [String] = []
            for track in members where !track.isDeleted {
                let name = TrackRecordDisplay(id: track.id, recordedPath: track.relativePath,
                    sourcePath: OpenListFile.read(track.openListFile)?.relativePath, archive: archive).title
                trackNames.append(name)
                if !wholeWorks.contains(work.id) {
                    index[track.id] = (fields + [name]).joined(separator: "\n")
                }
            }
            if wholeWorks.contains(work.id) {
                index[work.id] = (fields + trackNames).joined(separator: "\n")
            }
        }
        return index
    }
}

struct CollectionSearchField: View {
    @Environment(\.appLayout) private var adaptive
    let prompt: String
    @Binding var query: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack {
            TextField(prompt, text: $query)
                .focused(focus).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focus.wrappedValue = false }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }.padding(adaptive.visual(14)).homeGlass(radius: adaptive.visual(18), showsFlowers: false)
    }
}
