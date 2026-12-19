import SwiftUI
import UIKit

/// 当前播放快照及接下来播放的项目。
struct PlaybackQueueView: View {
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    var openStory: ((UUID) -> Void)?
    var closePage: (() -> Void)?
    var allowsStoryTap = true
    var alignsWithPlayerTopBar = false
    var usesPlayerSheetStyle = false
    var coverColors: [Color] = []
    @State private var showingHistory = false
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var dragLocation: CGPoint?
    @State private var draggedRow: UUID?
    @State private var dragPreview: (content: AnyView, frame: CGRect, start: CGPoint)?
    @State private var editingQueue = false
    private let playButtonWidth: CGFloat = 44
    @State private var atListTop = true
    @GestureState private var pullStartedAtTop: Bool?
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var currentCollapsed = false
    @State private var stagesClear = false
    @State private var preparedWork: (id: UUID, contributors: String, cover: URL?)?
    private var usesDaytimePlayerColors: Bool { closePage != nil && theme == .day && coverColors.isEmpty }
    private var coverToolbarInk: Color? {
        closePage != nil && theme == .day && !coverColors.isEmpty ? DaytimePlayerColors.coverToolbarInk : nil
    }
    private var queueText: Color { coverToolbarInk != nil ? DaytimePlayerColors.coverPrimaryInk : (usesDaytimePlayerColors ? DaytimePlayerColors.primary : theme.palette.primaryText) }
    private var queueSecondaryText: Color { coverToolbarInk != nil ? DaytimePlayerColors.coverSecondaryInk : (usesDaytimePlayerColors ? DaytimePlayerColors.secondary : theme.palette.secondaryText) }
    private var queueAccent: Color { coverToolbarInk ?? (usesDaytimePlayerColors ? DaytimePlayerColors.icon : theme.palette.accent) }
    private var queueSymbol: Color? { coverToolbarInk ?? (usesDaytimePlayerColors ? DaytimePlayerColors.icon : nil) }
    private var queueOutline: Color? { coverToolbarInk != nil ? DaytimePlayerColors.coverToolOutline : (usesDaytimePlayerColors ? DaytimePlayerColors.toolOutline : nil) }

    private var workRequest: HomeGreetingCatalog.Snapshot? {
        player.artworkSourceRequest ?? player.queue.first?.track.work.map(HomeGreetingCatalog.Snapshot.init)
    }

    var body: some View {
        let request = workRequest
        let waiting = stagesClear ? [] : player.pendingItems
        let covers = player.pendingArtwork
        LibraryNavigationStack {
            List {
                Section {
                    if !currentCollapsed {
                        if let request, !stagesClear { workCard(workID: request.id) }
                        if !stagesClear { queueRows(player.currentQueueItems) }
                        if stagesClear || player.currentQueueItems.isEmpty {
                            Text(stagesClear ? "离开队列后清空，可先撤回" : "当前没有排队音轨")
                                .font(.subheadline).foregroundStyle(queueSecondaryText)
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                    }
                } header: {
                    HStack {
                        Button { currentCollapsed.toggle() } label: {
                            HStack(spacing: 6) {
                                sectionTitle("当前播放")
                                Image(systemName: currentCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(currentCollapsed ? "已折叠" : "已展开")
                        Spacer()
                        playbackModeButton
                    }
                    .foregroundStyle(queueSecondaryText)
                }
                if !waiting.isEmpty {
                    Section {
                        pendingRows(waiting, covers: covers)
                    } header: {
                        sectionTitle("接下来播放")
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
            .contentMargins(.top, 8, for: .scrollContent)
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
                            .padding(.horizontal, 16)
                    }
                    .styledNavigationTitle("播放记录")
                }
                .modifier(PlayerSheetBackground())
            }
        }
        .tint(queueAccent)
        .onDisappear {
            guard stagesClear else { return }
            stagesClear = false
            do { try player.clearPlaybackQueue() }
            catch { player.error = "未能清空队列。\n" + error.localizedDescription }
        }
        .task(id: request) {
            preparedWork = nil
            guard let request else { return }
            let result = await HomeGreetingCatalog.shared.load([request], includingPeople: false, includingInformation: true)
            guard !Task.isCancelled, let info = result.information[request.id] else { return }
            let contributors = [info.actors, info.circle].filter { !$0.isEmpty }.joined(separator: " · ")
            preparedWork = (request.id, contributors, info.cover)
        }
    }

    private var playerTopBar: some View {
        HStack(spacing: 0) {
            leadingTools
                .frame(width: 2 * AppLayout.browserToolHitSize + 4, alignment: .leading)
            Spacer(minLength: 0)
            trailingTools
                .frame(width: 2 * AppLayout.browserToolHitSize + 4, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: AppLayout.interactionHeight)
    }

    private var trailingTools: some View {
        HStack(spacing: 4) {
            Button { editingQueue.toggle() } label: {
                RosterToolIcon(symbol: editingQueue ? "checkmark" : "pencil", active: true, subdued: true, enlarged: true, symbolColor: queueSymbol, outlineColor: queueOutline)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(editingQueue ? "完成编辑" : "编辑队列")
            historyButton
        }
    }

    private var historyButton: some View {
        Button { showingHistory = true } label: {
            RosterToolIcon(symbol: "clock", active: true, subdued: true, enlarged: true, symbolColor: queueSymbol, outlineColor: queueOutline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放记录")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(coverToolbarInk ?? queueSecondaryText)
            .textCase(nil)
    }

    private func queueRows(_ rows: [PlaybackQueueItem]) -> some View {
        let ids = rows.map(\.id)
        return ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
            let current = item.id == player.currentTrack?.id
            let detail = "\(index + 1) · \(item.groupTitle) · \(item.track.duration.map(WorkPresentation.timeLabel) ?? "—")"
            let remove: () -> Void = { updateCurrentQueue(player.currentQueueItems.map(\.id).filter { $0 != item.id }) }
            let play = { _ = player.playQueueItem(id: item.id) }
            draggableRow(id: item.id, ids: ids, divider: item.id != ids.last, move: { reordered in
                guard player.currentQueueItems.map(\.id) == ids else { return }
                updateCurrentQueue(reordered)
            }) {
                queueRow(title: item.title, subtitle: detail, cover: item.cover,
                         symbol: current ? (player.isPlaying ? "speaker.wave.2.fill" : "pause.fill") : "play.fill",
                         current: current, play: play, remove: remove)
            }
        }
    }

    private func pendingRows(_ rows: [PendingPlaybackItem], covers: [UUID: URL]) -> some View {
        let ids = rows.map(\.id)
        return ForEach(rows) { item in
            let remove = { player.removePending(item) }
            let play = { player.playPending(item) }
            draggableRow(id: item.id, ids: ids, divider: item.id != ids.last, move: { reordered in
                player.reorderPending(expectedIDs: ids, orderedIDs: reordered)
            }) {
                queueRow(title: item.title, subtitle: item.kind == .work ? "整部作品" : "单条音轨",
                         cover: covers[item.id], privateTitle: item.kind == .work, play: play, remove: remove)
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
                    .background(usesDaytimePlayerColors ? DaytimePlayerColors.controlInk : theme.palette.backgroundTop, in: RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
                    .scaleEffect(1.015)
                    .position(x: frame.midX - origin.x,
                              y: frame.midY - origin.y + dragLocation.y - dragPreview.start.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draggableRow<Row: View>(id: UUID, ids: [UUID], divider: Bool,
                                           move: @escaping ([UUID]) -> Void,
                                           content: () -> Row) -> some View {
        let row = HStack(spacing: 4) {
            VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 2) {
                        Circle().frame(width: 2.5, height: 2.5)
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                }
            }
            .foregroundStyle(queueSecondaryText)
            .frame(width: 18)
            .accessibilityHidden(true)
            content()
        }
        return row
            .overlay {
                HomeLaterGestureSurface(tap: {}, changed: { _ in }, ended: { _ in }, hold: { location, finished in
                    if finished {
                        guard draggedRow == id else { return }
                        dragLocation = nil
                        draggedRow = nil
                        dragPreview = nil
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
                if let dragLocation, let draggedRow, ids.contains(draggedRow),
                   draggedRow != id, targetRow(at: dragLocation, among: ids) == id {
                    RoundedRectangle(cornerRadius: 8).fill(queueAccent.opacity(0.17))
                }
            }
            .opacity(draggedRow == id ? 0.2 : 1)
            .listRowInsets(EdgeInsets(top: 0, leading: AppLayout.pageHorizontalInset, bottom: 0, trailing: AppLayout.pageHorizontalInset))
            .listRowBackground(Color.clear)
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

    private func workCard(workID: UUID) -> some View {
        let inset = AppLayout.pageHorizontalInset + 12
        let info = preparedWork?.id == workID ? preparedWork : nil
        let currentTrack = player.currentTrack
        let first = player.queue.first
        let title: String
        if let currentTrack {
            title = player.presentedWorkTitle(for: currentTrack, showCode: showWorkCodes)
        } else {
            title = first?.track.work?.presentedTitle(showCode: showWorkCodes, fallback: "作品") ?? "作品"
        }
        let cover = currentTrack == nil ? first?.cover : currentTrack?.coverURL
        let activate = {
            guard allowsStoryTap else { return }
            openStory?(workID)
        }
        return LibraryListCard(cover: info?.cover ?? cover) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).workNamePrivacy().font(.subheadline.weight(.semibold))
                    .foregroundStyle(coverToolbarInk ?? theme.palette.primaryText).lineLimit(2)
                if let contributors = info?.contributors, !contributors.isEmpty {
                    Text(contributors).font(.caption).foregroundStyle(coverToolbarInk != nil ? DaytimePlayerColors.coverSecondaryInk : theme.palette.secondaryText).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        }
        .overlay {
            if openStory != nil {
                HomeLaterGestureSurface(tap: activate, changed: { _ in }, ended: { _ in })
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(openStory == nil ? [] : .isButton)
        .accessibilityAction { activate() }
        .accessibilityHint("打开故事卡片")
        .accessibilityIdentifier("playback.queue.work")
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: inset, bottom: 8, trailing: inset))
    }

    private var leadingTools: some View {
        HStack(spacing: alignsWithPlayerTopBar ? 4 : 8) {
            if let closePage {
                Button(action: closePage) {
                    RosterToolIcon(symbol: "chevron.left", active: true, subdued: true, enlarged: true, symbolColor: queueSymbol, outlineColor: queueOutline)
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
                           active: true, subdued: true, enlarged: true, symbolColor: queueSymbol, outlineColor: queueOutline)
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

    private var playbackModeButton: some View {
        Button {
            switch playbackMode.symbol {
            case "arrow.down": player.setRepeatMode(single: true, list: false)
            case "repeat.1": player.setRepeatMode(single: false, list: true)
            case "repeat": player.setRepeatMode(single: false, list: false, shuffle: true)
            default: player.setRepeatMode(single: false, list: false)
            }
        } label: {
            Label(playbackMode.title, systemImage: playbackMode.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(queueAccent)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换播放方式")
        .accessibilityValue(playbackMode.title)
    }

    private func queueRow(title: String, subtitle: String, cover: URL?, symbol: String = "play.fill",
                          privateTitle: Bool = false, current: Bool = false,
                          play: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            LocalArtwork(url: cover)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).workNamePrivacy(applies: privateTitle)
                    .font(.subheadline.weight(.semibold)).lineLimit(privateTitle ? 2 : 1)
                Text(subtitle)
                    .font(.caption).foregroundStyle(queueSecondaryText).lineLimit(1)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 48, alignment: .leading)
            Button {
                if editingQueue { remove() }
                else { play() }
            } label: {
                PlaybackQueueRowActionLabel(symbol: editingQueue ? "trash" : symbol, tint: queueAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(editingQueue ? "移出队列" : "播放")
            .accessibilityAddTraits(current && !editingQueue ? .isSelected : [])
        }
        .foregroundStyle(current ? queueAccent : queueText)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    }
}

/// 当前播放队列与每日记录共用的行尾播放键外观及点击区域。
struct PlaybackQueueRowActionLabel: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.1), in: Circle())
            .padding(.trailing, 10)
            .frame(width: 44, height: 44, alignment: .trailing)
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
}
