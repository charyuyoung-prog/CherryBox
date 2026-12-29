import SwiftUI
import UIKit

/// 当前播放快照及接下来播放的项目。
struct PlaybackQueueView: View {
    var openStory: ((UUID) -> Void)?
    var closePage: (() -> Void)?
    var allowsStoryTap = true
    var alignsWithPlayerTopBar = false
    var usesPlayerSheetStyle = false
    var coverColors: [Color] = []
    @AppStorage(PlayerCoverTint.preferenceKey) private var usesCoverColors = true
    @State private var showsTrackContentElements = false
    @State private var loadedCoverColors: [Color] = []
    private struct CoverSource: Equatable {
        let url: URL
        let revision: UInt64?
    }
    private var standaloneCoverSource: CoverSource? {
        guard usesCoverColors, closePage == nil, let url = player.currentTrack?.coverURL else { return nil }
        return CoverSource(url: url, revision: player.artworkSourceRequest?.mediaRevision)
    }
    private var playingTitleColor: Color {
        if closePage != nil { return ink.trackTitle }
        if let color = PlayerCoverTint.highlight(from: workCardColors, theme: theme) { return color }
        return ink.accent
    }
    @State private var showingHistory = false
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var currentHeaderFrame = CGRect.zero
    @State private var pendingHeaderFrame = CGRect.zero
    @State private var emptyQueueFrame = CGRect.zero
    @State private var insertionIndex: Int?
    @State private var dragLocation: CGPoint?
    @State private var draggedRow: UUID?
    @State private var dragPreview: (content: AnyView, frame: CGRect, start: CGPoint)?
    @State private var editingQueue = false
    private let playButtonWidth = AppLayout.interactionHeight
    @State private var atListTop = true
    @GestureState private var pullStartedAtTop: Bool?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var currentCollapsed = false
    @State private var stagesClear = false
    @ScaledMetric(relativeTo: .headline) private var sectionTitleSize: CGFloat = 18
    @ScaledMetric(relativeTo: .subheadline) private var queueCapsuleHeight: CGFloat = 24

    private var queueHeaderHeight: CGFloat { max(AppLayout.interactionHeight, queueCapsuleHeight) }

    private var ink: PlayerColors {
        PlayerColors(theme: theme, inPlayer: closePage != nil, coverColors: coverColors, usesCoverColors: usesCoverColors)
    }

    private var workRequest: HomeGreetingCatalog.Snapshot? {
        player.artworkSourceRequest ?? player.queue.first?.track.work.map(HomeGreetingCatalog.Snapshot.init)
    }

    var body: some View {
        let request = workRequest
        let current = stagesClear ? [] : player.currentQueueItems
        let waiting = stagesClear ? [] : player.pendingItems
        let covers = player.pendingArtwork
        LibraryNavigationStack {
            List {
                Section {
                    if !currentCollapsed {
                        if let request, !stagesClear { workCard(request) }
                        if !stagesClear { queueRows(current, pendingIDs: waiting.map(\.id)) }
                        if current.isEmpty {
                            Text(stagesClear ? "离开队列后清空，可先撤回" : "当前没有排队音轨")
                                .font(.subheadline).foregroundStyle(ink.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { emptyQueueFrame = $0 }
                                .onDisappear { emptyQueueFrame = .zero }
                                .background {
                                    if insertionIndex == 0, let dragLocation, emptyQueueFrame.contains(dragLocation) {
                                        dropHighlight
                                    }
                                }
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                    }
                } header: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: layout.visual(8)) {
                            currentSectionButton
                            if !currentCollapsed {
                                Spacer(minLength: 0)
                                queueOptions(current)
                            }
                        }
                        VStack(alignment: .leading, spacing: layout.visual(4)) {
                            currentSectionButton
                            if !currentCollapsed {
                                queueOptions(current).frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: queueHeaderHeight, alignment: .leading)
                    .foregroundStyle(ink.secondaryText)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { currentHeaderFrame = $0 }
                    .background {
                        if insertionIndex == current.count, let dragLocation, currentHeaderFrame.contains(dragLocation) {
                            dropHighlight
                        }
                    }
                }
                if !waiting.isEmpty || current.contains(where: { $0.id == draggedRow && $0.id != player.currentTrack?.id }) {
                    Section {
                        pendingRows(waiting, covers: covers, currentIDs: current.map(\.id))
                    } header: {
                        sectionTitle("接下来播放")
                            .frame(maxWidth: .infinity, minHeight: queueHeaderHeight, alignment: .leading)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pendingHeaderFrame = $0 }
                            .onDisappear { pendingHeaderFrame = .zero }
                            .background {
                                if insertionIndex != nil, let dragLocation, pendingHeaderFrame.contains(dragLocation) {
                                    dropHighlight
                                }
                            }
                    }
                }
            }
            .modifier(QueueScrollTop(atTop: $atListTop))
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .updating($pullStartedAtTop) { _, startedAtTop, _ in
                        if startedAtTop == nil { startedAtTop = atListTop }
                    }
                    .onEnded { value in
                        guard draggedRow == nil, pullStartedAtTop == true, value.startLocation.x > 48,
                              value.translation.height > 85,
                              value.translation.height > abs(value.translation.width) * 1.5 else { return }
                        showingHistory = true
                    }
            )
            .overlay { liftedRow }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .contentMargins(.top, layout.visual(8), for: .scrollContent)
            .background {
                if closePage != nil {
                    PlayerBackdrop(style: .normal, landscape: verticalSizeClass == .compact, coverColors: coverColors)
                } else if !usesPlayerSheetStyle {
                    HomeAtmosphere()
                }
            }
            .styledNavigationTitle(closePage == nil ? "当前队列" : "")
            .toolbar(alignsWithPlayerTopBar ? .hidden : .automatic, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if alignsWithPlayerTopBar { playerTopBar }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if !alignsWithPlayerTopBar {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) {
                            leadingTools
                        }.sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) {
                            trailingTools
                        }.sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) {
                            leadingTools
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            trailingTools
                        }
                    }
                }
            }
            .sheet(isPresented: $showingHistory) {
                LibraryNavigationStack {
                    ScrollView {
                        RecentPlaybackView(query: "")
                            .padding(.horizontal, layout.visual(16))
                    }
                    .styledNavigationTitle("播放记录")
                }
                .modifier(PlayerSheetBackground())
            }
        }
        .modifier(PlayerSheetBackground(enabled: usesPlayerSheetStyle))
        .playerAppearance(ink)
        .onDisappear {
            guard stagesClear else { return }
            stagesClear = false
            do { try player.clearPlaybackQueue() }
            catch { player.error = "未能清空队列。\n" + error.localizedDescription }
        }
        .task(id: standaloneCoverSource) {
            guard let source = standaloneCoverSource else { loadedCoverColors = []; return }
            let colors = await BoxPickArtworkGlass.spatialColors(source.url)
            guard !Task.isCancelled, source == standaloneCoverSource else { return }
            loadedCoverColors = colors
        }
    }

    private var playerTopBar: some View {
        let toolGroup = 2 * layout.browserToolHitSize + layout.visual(4)
        return HStack(spacing: 0) {
            leadingTools
                .frame(width: toolGroup, alignment: .leading)
            Spacer(minLength: 0)
            trailingTools
                .frame(width: toolGroup, alignment: .trailing)
        }
        .padding(.horizontal, layout.visual(16))
        .frame(height: AppLayout.interactionHeight)
    }

    private var trailingTools: some View {
        HStack(spacing: layout.visual(4)) {
            Button { editingQueue.toggle() } label: {
                RosterToolIcon(symbol: editingQueue ? "checkmark" : "pencil", active: true, subdued: true, enlarged: true, symbolColor: ink.toolSymbol, outlineColor: ink.toolOutline)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(editingQueue ? "完成编辑" : "编辑队列")
            historyButton
        }
    }

    private var historyButton: some View {
        Button { showingHistory = true } label: {
            RosterToolIcon(symbol: "clock", active: true, subdued: true, enlarged: true, symbolColor: ink.toolSymbol, outlineColor: ink.toolOutline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放记录")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: sectionTitleSize, weight: .semibold))
            .foregroundStyle(ink.nightCover ? Color.white : (ink.coverToolbarInk ?? ink.secondaryText))
            .textCase(nil)
    }

    private var currentSectionButton: some View {
        Button { currentCollapsed.toggle() } label: {
            HStack(spacing: 6) {
                sectionTitle("当前播放")
                Image(systemName: currentCollapsed ? "chevron.right" : "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(currentCollapsed ? "已折叠" : "已展开")
    }

    private func queueRows(_ rows: [PlaybackQueueItem], pendingIDs: [UUID]) -> some View {
        let ids = rows.map(\.id)
        return ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
            let current = item.id == player.currentTrack?.id
            let detail = "\(index + 1) · \(item.groupTitle) · \(item.track.duration.map(WorkPresentation.timeLabel) ?? "—")"
            let remove: () -> Void = { updateCurrentQueue(player.currentQueueItems.map(\.id).filter { $0 != item.id }) }
            let play = {
                if player.currentTrack?.id == item.id { player.togglePlayback() }
                else { _ = player.playQueueItem(id: item.id) }
            }
            draggableRow(id: item.id, ids: ids, divider: item.id != ids.last, current: current,
                         insertion: current ? nil : { point in
                pendingHeaderFrame.contains(point) ? pendingIDs.count : rowInsertion(at: point, ids: pendingIDs)
            }, transfer: { index in
                guard player.currentQueueItems.map(\.id) == ids else { return }
                player.moveCurrentTrackToPending(id: item.id, at: index, expectedIDs: pendingIDs)
            }, move: { reordered in
                guard player.currentQueueItems.map(\.id) == ids else { return }
                updateCurrentQueue(reordered)
            }) {
                queueRow(title: item.title, subtitle: detail, cover: item.cover, tags: item.tags,
                         current: current, play: play, remove: remove)
            }
        }
    }

    private func pendingRows(_ rows: [PendingPlaybackItem], covers: [UUID: URL], currentIDs: [UUID]) -> some View {
        let ids = rows.map(\.id)
        let tags = showsTrackContentElements ? Dictionary(player.laterItems.map { ($0.id, $0.tags) },
                                                           uniquingKeysWith: { first, _ in first }) : [:]
        return ForEach(rows) { item in
            let remove = { player.removePending(item) }
            let play = { player.playPending(item) }
            draggableRow(id: item.id, ids: ids, divider: item.id != ids.last,
                         insertion: item.kind == .track && item.id != player.currentTrack?.id ? { point in
                currentInsertion(at: point, ids: currentIDs)
            } : nil, transfer: { index in
                guard player.pendingItems.map(\.id) == ids else { return }
                if player.movePendingTrack(id: item.id, intoCurrentAt: index, expectedIDs: currentIDs) {
                    currentCollapsed = false
                }
            },
                         move: { reordered in
                player.reorderPending(expectedIDs: ids, orderedIDs: reordered)
            }) {
                queueRow(title: item.title, subtitle: item.kind == .work ? "整部作品" : "单条音轨",
                         cover: covers[item.id], tags: item.kind == .track ? tags[item.id] ?? [] : [],
                         privateTitle: item.kind == .work, play: play, remove: remove)
            }
        }
    }

    private var liftedRow: some View {
        GeometryReader { geometry in
            if let dragPreview, let dragLocation {
                let origin = geometry.frame(in: .global).origin
                let frame = dragPreview.frame
                dragPreview.content
                    .frame(width: frame.width, height: frame.height)
                    .background(ink.usesDaytimePlayerColors ? DaytimePlayerColors.controlInk : theme.palette.backgroundTop, in: RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
                    .scaleEffect(1.015)
                    .position(x: frame.midX - origin.x,
                              y: frame.midY - origin.y + dragLocation.y - dragPreview.start.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: 8).fill(ink.accent.opacity(0.17)).allowsHitTesting(false)
    }

    private func currentInsertion(at point: CGPoint, ids: [UUID]) -> Int? {
        if currentHeaderFrame.contains(point) { return ids.count }
        guard !currentCollapsed else { return nil }
        if ids.isEmpty { return emptyQueueFrame.contains(point) ? 0 : nil }
        return rowInsertion(at: point, ids: ids)
    }

    private func rowInsertion(at point: CGPoint, ids: [UUID]) -> Int? {
        for (index, id) in ids.enumerated() {
            guard let frame = rowFrames[id], frame.contains(point) else { continue }
            return point.y < frame.midY ? index : index + 1
        }
        return nil
    }

    private func draggableRow<Row: View>(id: UUID, ids: [UUID], divider: Bool, current: Bool = false,
                                           insertion: ((CGPoint) -> Int?)? = nil,
                                           transfer: ((Int) -> Void)? = nil,
                                           move: @escaping ([UUID]) -> Void,
                                           content: () -> Row) -> some View {
        let row = content()
        return row
            .overlay {
                HomeLaterGestureSurface(tap: {}, changed: { _ in }, ended: { _ in }, hold: { location, finished in
                    if finished {
                        guard draggedRow == id else { return }
                        dragLocation = nil
                        draggedRow = nil
                        dragPreview = nil
                        insertionIndex = nil
                        if let location, let index = insertion?(location) {
                            transfer?(index)
                            return
                        }
                        guard let location, let target = targetRow(at: location, among: ids),
                              let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target),
                              from != to else { return }
                        var reordered = ids
                        reordered.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                        move(reordered)
                    } else if let location {
                        if dragPreview == nil, let frame = rowFrames[id] {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            draggedRow = id
                            dragPreview = (AnyView(row), frame, location)
                        }
                        dragLocation = location
                        insertionIndex = insertion?(location)
                    }
                }, allowsRightSwipe: false, allowsLeftSwipe: false)
                .padding(.trailing, playButtonWidth)
                .accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                if divider { Divider().overlay(theme.palette.border.opacity(0.4)).allowsHitTesting(false) }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                rowFrames[id] = frame
            }
            .onDisappear { rowFrames[id] = nil }
            .background {
                if let dragLocation, let draggedRow, draggedRow != id,
                   (ids.contains(draggedRow) && targetRow(at: dragLocation, among: ids) == id)
                    || (insertionIndex != nil && rowFrames[id]?.contains(dragLocation) == true) {
                    dropHighlight
                }
            }
            .opacity(draggedRow == id ? 0.2 : 1)
            .listRowInsets(EdgeInsets(top: 0, leading: layout.pageInset, bottom: 0, trailing: layout.pageInset))
            .listRowBackground(current ? ink.currentRowFill : Color.clear)
            .listRowSeparator(.hidden)
    }

    private func targetRow(at point: CGPoint, among ids: [UUID]) -> UUID? {
        ids.first { id in
            guard let frame = rowFrames[id] else { return false }
            return frame.minY <= point.y && point.y < frame.maxY
        }
    }

    private func updateCurrentQueue(_ orderedIDs: [UUID]) {
        let expected = player.queue.map(\.id)
        let visible = Set(player.currentQueueItems.map(\.id))
        let trailing = expected.filter { !visible.contains($0) }
        player.editQueue(expectedIDs: expected, orderedIDs: orderedIDs + trailing)
    }

    private func workCard(_ request: HomeGreetingCatalog.Snapshot) -> some View {
        let inset = layout.pageInset + layout.visual(12)
        return PlaybackWorkCard(request: request, ink: ink, surfaceColors: workCardColors, activate: openStory.map { action in
            { if allowsStoryTap { action(request.id) } }
        })
        .accessibilityIdentifier("playback.queue.work")
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 2, leading: inset, bottom: 10, trailing: inset))
    }

    private var workCardColors: [Color] {
        guard usesCoverColors else { return [] }
        return closePage != nil ? coverColors : loadedCoverColors
    }

    private var leadingTools: some View {
        HStack(spacing: layout.visual(alignsWithPlayerTopBar ? 4 : 8)) {
            if let closePage {
                Button(action: closePage) {
                    RosterToolIcon(symbol: "chevron.left", active: true, subdued: true, enlarged: true, symbolColor: ink.toolSymbol, outlineColor: ink.toolOutline)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回播放器")
            }
            clearButton
        }
    }

    private var clearButton: some View {
        Button {
            if currentCollapsed { currentCollapsed = false }
            stagesClear.toggle()
        } label: {
            RosterToolIcon(symbol: stagesClear ? "arrow.uturn.backward" : "trash",
                           active: true, subdued: true, enlarged: true, symbolColor: ink.toolSymbol, outlineColor: ink.toolOutline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stagesClear ? "撤回清空队列" : "清空队列")
        .disabled(!stagesClear && player.queue.isEmpty && player.pendingItems.isEmpty)
    }

    private var playbackMode: (title: String, symbol: String) {
        if player.shufflesQueue { return ("随机播放", "shuffle") }
        if player.repeatsCurrentTrack { return ("单曲循环", "repeat.1") }
        if player.repeatsQueue { return ("列表循环", "repeat") }
        return ("顺序播放", "arrow.down")
    }

    private func queueOptions(_ items: [PlaybackQueueItem]) -> some View {
        let durations = items.compactMap(\.track.duration).filter { $0.isFinite && $0 >= 0 }
        let duration = durations.count == items.count ? WorkPresentation.timeLabel(durations.reduce(0, +)) : "—"
        return HStack(spacing: layout.visual(10)) {
            queueOptionLabel {
                Text("\(items.count) 轨 · \(duration)")
                    .font(.footnote)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Button { showsTrackContentElements.toggle() } label: {
                queueOptionLabel(selected: showsTrackContentElements) {
                    Image(systemName: showsTrackContentElements ? "text.bubble.fill" : "text.bubble")
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsTrackContentElements ? "收起曲目要素" : "展开曲目要素")
            .accessibilityIdentifier("playback.queue.trackElements")
            playbackModeButton
        }
    }

    private func queueOptionLabel<Content: View>(selected: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let surface = theme == .night ? Color.white : ink.accent
        return content()
            .font(.subheadline)
            .foregroundStyle(ink.accent)
            .frame(minWidth: layout.visual(22))
            .frame(height: queueCapsuleHeight)
            .padding(.horizontal, layout.visual(10))
            .background(surface.opacity(selected ? 0.18 : 0.08), in: Capsule())
            .frame(minHeight: queueHeaderHeight)
            .contentShape(Rectangle())
    }

    private var playbackModeButton: some View {
        Button {
            switch playbackMode.symbol {
            case "arrow.down": player.setRepeatMode(single: true, list: false)
            case "repeat.1": player.setRepeatMode(single: false, list: true)
            case "repeat": player.setRepeatMode(single: false, list: false, shuffle: true)
            default: player.setRepeatMode(single: false, list: false)
            }
        } label: {
            queueOptionLabel { Image(systemName: playbackMode.symbol) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换播放方式")
        .accessibilityValue(playbackMode.title)
    }

    private func queueRow(title: String, subtitle: String, cover: URL?, tags: [String],
                          privateTitle: Bool = false, current: Bool = false,
                          play: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        let coverSize = layout.visual(48)
        let columnSpacing = layout.visual(12)
        let dragHandleWidth: CGFloat = 18
        let dragHandleSpacing: CGFloat = 4
        let showsTags = showsTrackContentElements && !tags.isEmpty
        let canPause = current && player.isPlaying
        let actionSymbol = editingQueue ? "trash" : (canPause ? "pause.fill" : "play.fill")
        let actionLabel = editingQueue ? "移出队列" : (canPause ? "暂停" : "播放")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: dragHandleSpacing) {
                queueDragHandle
                    .frame(width: dragHandleWidth)
                HStack(spacing: columnSpacing) {
                    LocalArtwork(url: cover, reusesCachedFirstFrame: true)
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(RoundedRectangle(cornerRadius: layout.visual(8)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).playbackRowTitle(privateTitle: privateTitle, lineLimit: 1)
                            .foregroundStyle(current ? playingTitleColor : ink.primaryText)
                        Text(subtitle)
                            .font(.caption).foregroundStyle(ink.secondaryText).lineLimit(1)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: coverSize, alignment: .leading)
                    Button {
                        if editingQueue { remove() }
                        else { play() }
                    } label: {
                        PlaybackQueueRowActionLabel(symbol: actionSymbol, tint: ink.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(actionLabel)
                    .accessibilityAddTraits(current && !editingQueue ? .isSelected : [])
                }
            }
            .foregroundStyle(current ? ink.accent : ink.primaryText)
            .frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, layout.visual(60)), alignment: .leading)
            if showsTags {
                TrackContentElementsLabel(text: tags.joined(separator: "／"), dayFill: .white.opacity(0.38), nightInk: .white)
                    .padding(.leading, dragHandleWidth + dragHandleSpacing + coverSize + columnSpacing)
                    .padding(.trailing, columnSpacing + playButtonWidth)
                    .padding(.bottom, layout.visual(6))
            }
        }
    }

    private var queueDragHandle: some View {
        VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .foregroundStyle(ink.secondaryText)
        .accessibilityHidden(true)
    }
}

/// 当前播放队列与每日记录共用的行尾播放键外观及点击区域。
struct PlaybackQueueRowActionLabel: View {
    let symbol: String
    let tint: Color
    @Environment(\.appLayout) private var layout

    var body: some View {
        Image(systemName: symbol)
            .font(.caption.weight(layout.prefersLighterInk ? .medium : .semibold))
            .foregroundStyle(tint)
            .frame(width: layout.visual(32), height: layout.visual(32))
            .background(tint.opacity(0.1), in: Circle())
            .padding(.trailing, layout.visual(10))
            .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight, alignment: .trailing)
            .contentShape(Rectangle())
    }
}

private struct QueueScrollTop: ViewModifier {
    @Binding var atTop: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top <= 1
            } action: { _, isAtTop in
                atTop = isAtTop
            }
        } else {
            content.onAppear { atTop = false }
        }
    }
}

extension EnvironmentValues {
    @Entry var openPlaybackStory: ((UUID) -> Void)? = nil
    @Entry var usesNightCoverColors = false

    var playerControlAccent: Color { usesNightCoverColors ? .white : appTheme.palette.accent }
    var playerSecondaryInk: Color { usesNightCoverColors ? PlayerColors.nightCoverSecondary : appTheme.palette.secondaryText }
}

extension View {
    func playerAppearance(_ ink: PlayerColors) -> some View {
        environment(\.appTheme, ink.theme)
            .environment(\.colorScheme, ink.theme.colorScheme)
            .environment(\.usesNightCoverColors, ink.nightCover)
            .tint(ink.nightCover ? Color.white : ink.theme.palette.accent)
    }
}

/// 播放器、左右分页和独立队列共用同一套文字与控件颜色。
struct PlayerColors {
    static let nightCoverSecondary = Color.white.opacity(0.74)

    let theme: AppTheme
    let inPlayer: Bool
    let coverColors: [Color]
    let usesCoverColors: Bool
    // 封面载入中或没有可取色的图片时，仍按用户选择的模式配色。
    var nightCover: Bool { usesCoverColors && theme == .night }
    var trackTitle: Color {
        coverHighlight ?? (theme == .night ? accent : primaryText)
    }
    var coverHighlight: Color? { PlayerCoverTint.highlight(from: coverColors, theme: theme) }

    var currentRowFill: Color {
        theme == .night || usesDaytimePlayerColors ? Color.white.opacity(0.13) : Color.black.opacity(0.07)
    }
    var readingCardFill: Color { Color.white.opacity(theme == .night ? 0.07 : 0.22) }
    var usesDaytimePlayerColors: Bool { inPlayer && theme == .day && coverColors.isEmpty }
    var coverToolbarInk: Color? {
        inPlayer && theme == .day && !coverColors.isEmpty ? DaytimePlayerColors.coverToolbarInk : nil
    }
    var primaryText: Color {
        if nightCover { return .white }
        if coverToolbarInk != nil { return DaytimePlayerColors.coverPrimaryInk }
        return usesDaytimePlayerColors ? DaytimePlayerColors.primary : theme.palette.primaryText
    }
    var secondaryText: Color {
        if nightCover { return Self.nightCoverSecondary }
        if coverToolbarInk != nil { return DaytimePlayerColors.coverSecondaryInk }
        return usesDaytimePlayerColors ? DaytimePlayerColors.secondary : theme.palette.secondaryText
    }
    var accent: Color { toolSymbol ?? theme.palette.accent }
    var toolSymbol: Color? {
        if nightCover { return .white }
        return coverToolbarInk ?? (usesDaytimePlayerColors ? DaytimePlayerColors.icon : nil)
    }
    var toolOutline: Color? {
        if nightCover { return .white.opacity(0.42) }
        if coverToolbarInk != nil { return DaytimePlayerColors.coverToolOutline }
        return usesDaytimePlayerColors ? DaytimePlayerColors.toolOutline : nil
    }
}

/// 当前播放作品在左右两页使用同一封面、标题与署名。
struct PlaybackWorkCard: View {
    let request: HomeGreetingCatalog.Snapshot
    let ink: PlayerColors
    var compact = false
    var surfaceColors: [Color] = []
    var displayedTitle: String? = nil
    let activate: (() -> Void)?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @State private var preparedWork: (id: UUID, contributors: String, cover: URL?)?

    var body: some View {
        let info = preparedWork?.id == request.id ? preparedWork : nil
        let currentTrack = player.currentTrack
        let first = player.queue.first
        let title: String
        if let displayedTitle {
            title = displayedTitle
        } else if let currentTrack {
            title = player.presentedWorkTitle(for: currentTrack, showCode: showWorkCodes)
        } else {
            title = first?.track.work?.presentedTitle(showCode: showWorkCodes, fallback: "作品") ?? "作品"
        }
        let cover = currentTrack?.workID == request.id ? currentTrack?.coverURL
            : (first?.track.work?.id == request.id ? first?.cover : nil)
        return Group {
            if compact {
                HStack(spacing: 10) {
                    LocalArtwork(url: info?.cover ?? cover, maximumPixels: 180)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    workLabels(title: title, contributors: info?.contributors)
                }
                .frame(minHeight: 44)
            } else {
                LibraryListCard(cover: info?.cover ?? cover,
                                surface: ink.inPlayer && ink.theme == .night ? ink.readingCardFill : nil,
                                surfaceTint: AnyView(surfaceTint)) {
                    workLabels(title: title, contributors: info?.contributors)
                        .frame(minHeight: 72)
                }
            }
        }
        .overlay {
            if let activate {
                HomeLaterGestureSurface(tap: activate, changed: { _ in }, ended: { _ in })
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(activate == nil ? [] : .isButton)
        .accessibilityAction { activate?() }
        .accessibilityHint(activate == nil ? "" : "打开故事卡片")
        .task(id: request) {
            preparedWork = nil
            let result = await HomeGreetingCatalog.shared.load([request], includingPeople: false, includingInformation: true)
            guard !Task.isCancelled, let info = result.information[request.id] else { return }
            let contributors = [info.actors, info.circle].filter { !$0.isEmpty }.joined(separator: " · ")
            preparedWork = (request.id, contributors, info.cover)
        }
    }

    private var surfaceTint: some View {
        PlayerCoverColorFade(colors: surfaceColors) { colors in
            if colors.count == 9 {
                LinearGradient(colors: Array(colors[3..<6]), startPoint: .leading, endPoint: .trailing)
            }
        }
        .compositingGroup()
        .opacity(surfaceColors.isEmpty ? 0 : (ink.theme == .day ? 0.56 : 0.22))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: surfaceColors.isEmpty)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func workLabels(title: String, contributors: String?) -> some View {
        let titleInk = compact || ink.nightCover ? ink.primaryText : (ink.coverToolbarInk ?? ink.theme.palette.primaryText)
        let secondary = compact || ink.nightCover ? ink.secondaryText : (ink.coverToolbarInk != nil ? DaytimePlayerColors.coverSecondaryInk : ink.theme.palette.secondaryText)
        return VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            Text(title).playbackRowTitle(lineLimit: 1)
                .foregroundStyle(titleInk)
            if let contributors, !contributors.isEmpty {
                Text(contributors).font(.caption)
                    .foregroundStyle(secondary)
                    .lineLimit(compact ? 1 : 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

extension Text {
    func playbackRowTitle(privateTitle: Bool = true, lineLimit: Int) -> some View {
        workNamePrivacy(applies: privateTitle)
            .font(.subheadline.weight(.semibold))
            .lineLimit(lineLimit)
    }
}


enum PlayerCoverTint {
    static let preferenceKey = "player.usesCoverColors"

    static func highlight(from samples: [Color], theme: AppTheme) -> Color? {
        guard let hue = coverHue(in: samples) else { return nil }
        let saturation = (theme == .night ? 0.24 : 0.75) * 0.85
        if theme == .night { return Color(hue: hue, saturation: saturation, brightness: 0.96) }
        // 黄绿在浅底上更显亮，按绿色分量压低亮度，蓝紫则适当提亮。
        let green = min(1, max(0, 2 - abs(hue * 6 - 2)))
        let blue = min(1, max(0, 2 - abs(hue * 6 - 4)))
        return Color(hue: hue, saturation: saturation, brightness: 0.48 - 0.10 * green + 0.05 * blue)
    }

    static func badge(from samples: [Color]) -> Color? {
        guard let hue = coverHue(in: samples) else { return nil }
        return Color(hue: hue, saturation: 0.64, brightness: 0.42)
    }

    private static func coverHue(in samples: [Color]) -> Double? {
        samples.compactMap { sample -> (hue: CGFloat, strength: CGFloat)? in
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            guard UIColor(sample).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil),
                  saturation >= 0.16, brightness >= 0.16 else { return nil }
            return (hue, saturation * brightness)
        }.max(by: { $0.strength < $1.strength }).map { Double($0.hue) }
    }
}
