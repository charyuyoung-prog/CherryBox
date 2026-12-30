import SwiftUI
import SwiftData
import UIKit

struct ContentView: View {
    private static let homePage = 2
    private static let playerPage = 5
    static let floatingToolsKey = "appearance.showsFloatingTools"
    @AppStorage(ContentView.floatingToolsKey) private var showsFloatingTools = false
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = PurchaseUnit.points.code
    @Environment(\.appLayout) private var layout
    @Environment(\.colorScheme) private var systemScheme
    private var theme: AppTheme { appearance.resolvedTheme(for: systemScheme) }
    @Query private var visibilityWorks: [Work]
    @Query private var tagLibraries: [PickTagLibraryRecord]
    @AppStorage(PlaybackStore.speakerProtectionKey) private var muteDeviceSpeaker = true
    @AppStorage(NowPlayingController.artworkPrivacyKey) private var lockScreenArtworkPrivacy = true
    private struct VisibilityState: Equatable {
        let id: UUID
        let hidden: Bool
        let trash: Date?
        let folders: Data?
    }
    private var visibilitySignature: [VisibilityState] {
        visibilityWorks.map { VisibilityState(id: $0.id, hidden: $0.isHidden, trash: $0.trashedAt, folders: $0.audioFolderOverrides) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }
    @State private var selectedTab = Self.homePage
    @State private var dinderVisible = false
    @State private var libraryIndexVisible = false
    @State private var floatingSubtitles = FloatingSubtitleController()
    @State private var openRosterRequest = 0
    @State private var openRosterCategory: LibraryTab = .characters
    @State private var previousTab = Self.homePage
    @State private var bottomBarCollapsed = false
    @State private var playbackCardExpanded = false
    @State private var expandedPlaybackClearance: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reducePlaybackCardMotion
    @State private var keyboardVisible = false
    @State private var playbackInputActive = false
    @State private var importedWork: Work?
    @State private var libraryNavigation = LibraryNavigation()
    @State private var player = PlaybackStore()
    @State private var recommendationIndex = PlayerRecommendationIndex()
    @State private var windowScene: UIWindowScene?
    @State private var changingPlayerOrientation = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    private var hasMiniPlayer: Bool {
        player.currentTrack != nil && (player.isPlaying || player.currentTime < player.duration)
    }
    private var showsPlayer: Bool { selectedTab == Self.playerPage }
    private var underlyingTab: Int { showsPlayer ? previousTab : selectedTab }
    private var compactBottomBar: Bool { bottomBarCollapsed && hasMiniPlayer }
    private var bottomBarClearance: CGFloat { layout.bottomBarClearance(hasMiniPlayer: hasMiniPlayer) }
    @State private var tabReselectionRequest = 0

    @ViewBuilder private var bottomBar: some View {
        if !keyboardVisible && !playbackInputActive {
            BottomPlaybackBar(selectedTab: underlyingTab, compact: compactBottomBar,
                              hasMiniPlayer: hasMiniPlayer, cardExpanded: playbackCardExpanded,
                              expandCard: { setPlaybackCardExpanded(true) },
                              openPlayer: { changeTab(to: Self.playerPage) },
                              selectTab: selectTab, expandMenu: { bottomBarCollapsed = false })
                .accessibilityIdentifier("app.bottomPlaybackBar")
        }
    }

    private var playbackCard: some View {
        Group {
            if playbackCardExpanded, hasMiniPlayer,
               !keyboardVisible, !playbackInputActive, let track = player.currentTrack {
                ExpandedPlaybackCard(track: track, openPlayer: { changeTab(to: Self.playerPage) },
                                     collapse: { setPlaybackCardExpanded(false) })
                    .frame(maxWidth: 720)
                    .padding(.horizontal, layout.pageInset)
                    .padding(.bottom, layout.miniPlayerOffset + layout.bottomBarPadding)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        expandedPlaybackClearance = $0
                    }
                    .transition(.opacity)
            }
        }
    }

    private func setPlaybackCardExpanded(_ expanded: Bool) {
        withAnimation(reducePlaybackCardMotion ? nil : .easeInOut(duration: 0.16)) {
            if expanded { bottomBarCollapsed = false }
            playbackCardExpanded = expanded
        }
    }

    private func selectTab(_ tab: Int) {
        if selectedTab == tab, [0, 1, Self.homePage, 3].contains(tab) {
            tabReselectionRequest += 1
        } else {
            changeTab(to: tab)
        }
    }

    private func changeTab(to tab: Int, openingWorkID: UUID? = nil) {
        guard !changingPlayerOrientation else { return }
        if selectedTab == tab {
            if let openingWorkID { openWorkRoute(openingWorkID) }
            return
        }
        if selectedTab == Self.playerPage {
            changingPlayerOrientation = true
            Task { @MainActor in
                let completed = await AppOrientation.returnToPortrait(in: windowScene)
                if completed {
                    applyTab(tab, openingWorkID: openingWorkID)
                }
                else {
                    AppOrientation.update(playerVisible: true, in: windowScene)
                    player.error = "屏幕尚未完成转回竖屏，请稍后再试退出。"
                }
                changingPlayerOrientation = false
            }
        } else {
            // 进入播放器时先保留竖屏，显示完成后由控制器回调开放横屏。
            applyTab(tab, openingWorkID: openingWorkID)
        }
    }

    private func openWorkRoute(_ workID: UUID) {
        let route = LibraryRoute.work(workID)
        if libraryNavigation.path.last != route { libraryNavigation.path.append(route) }
    }

    private func applyTab(_ tab: Int, openingWorkID: UUID? = nil) {
        let transaction = showsPlayer ? Transaction(animation: nil) : playerPopupTransaction
        withTransaction(transaction) {
            if let openingWorkID { openWorkRoute(openingWorkID) }
            if tab == Self.playerPage {
                previousTab = selectedTab
            } else if showsPlayer {
                bottomBarCollapsed = false
            }
            selectedTab = tab
        }
    }

    private var collapseGesture: some Gesture {
        // 页面预留高度固定，滑动途中即可收起，无需等待手指松开。
        DragGesture(minimumDistance: 12).onChanged { value in
            guard hasMiniPlayer, selectedTab != Self.playerPage, !bottomBarCollapsed, !playbackCardExpanded,
                  abs(value.translation.height) > 18,
                  abs(value.translation.height) > abs(value.translation.width) * 1.5 else { return }
            bottomBarCollapsed = true
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { underlyingTab },
                                   set: { changeTab(to: $0) })) {
            ListeningTrailView()
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label("听迹", systemImage: "clock.arrow.circlepath") }
                .tag(0)

            LibraryView(importedWork: $importedWork, openRosterRequest: openRosterRequest, openRosterCategory: openRosterCategory, navigation: libraryNavigation)
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("花名册", systemImage: "camera.macro") }
            .tag(1)

            HomeView()
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label("首页", systemImage: "house") }
                .tag(Self.homePage)

            CollectionsView()
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("收藏夹", systemImage: "heart") }
            .tag(3)

            SettingsView(selectedAppearance: appearanceSelection) { work in
                importedWork = work
                changeTab(to: 1)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label("设定", systemImage: "gearshape") }
            .tag(4)
        }
    }

    @ViewBuilder private var playerPage: some View {
        if showsPlayer {
            PlayerView(openStory: { changeTab(to: 1, openingWorkID: $0) }) { changeTab(to: previousTab) }
            .background {
                PlayerOrientationActivation { scene in
                    guard selectedTab == Self.playerPage, !changingPlayerOrientation else { return }
                    AppOrientation.update(playerVisible: true, in: scene)
                }.frame(width: 0, height: 0)
            }
            .environment(\.playbackContentClearance, 0)
            .transition(reducePlaybackCardMotion ? .identity : .asymmetric(insertion: .identity, removal: .opacity))
        }
    }

    private var appearanceSelection: Binding<AppAppearance> {
        Binding(get: { appearance }, set: { value in
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { appearance = value }
        })
    }

    @State private var tagCache = PickTagLibraryCache()
    private var styledTabs: some View {
        let tags = tagCache.read(definitions: tagLibraries.first?.definitions, order: tagLibraries.first?.tagOrder,
                                 deleted: tagLibraries.first?.deletedTagIDs, categories: tagLibraries.first?.categoryTexts)
        let hidesPlaybackControls = dinderVisible || (selectedTab == 4 && libraryIndexVisible)
        return tabs
        .toolbar(.hidden, for: .tabBar)
        .onPreferenceChange(BoxPickDinderVisible.self) { dinderVisible = $0 }
        .onPreferenceChange(LibraryIndexVisible.self) { libraryIndexVisible = $0 }
        .overlay(alignment: .bottom) {
            bottomBar
                .opacity(hidesPlaybackControls ? 0 : 1)
                .allowsHitTesting(!hidesPlaybackControls)
                .accessibilityHidden(hidesPlaybackControls)
        }
        .overlay(alignment: .bottom) {
            if !hidesPlaybackControls { playbackCard }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsFloatingTools, !keyboardVisible, !playbackInputActive, !hidesPlaybackControls {
                FloatingDisplayTools(appearance: appearanceSelection,
                                     bottomClearance: bottomBarClearance + 8,
                                     playbackCardClearance: playbackCardExpanded && hasMiniPlayer ? expandedPlaybackClearance : 0)
                    .environment(\.appTheme, theme)
            }
        }
        .simultaneousGesture(collapseGesture)
        .accessibilityHidden(showsPlayer)
        .allowsHitTesting(!showsPlayer)
        .overlay {
            playerPage
                .animation(reducePlaybackCardMotion ? nil : .easeInOut(duration: 0.20), value: showsPlayer)
        }
        .background(theme.palette.backgroundBottom.ignoresSafeArea())
        .background { ThemeWindowBackground(color: theme.palette.backgroundBottom, appearance: appearance).frame(width: 0, height: 0) }
        .animation(nil, value: appearance)
        .background { TabReselection(request: tabReselectionRequest).frame(width: 0, height: 0) }
        .background { AppPrivacyCover().frame(width: 0, height: 0) }
        .background {
            WindowSceneReader {
                windowScene = $0
                if selectedTab != Self.playerPage, !changingPlayerOrientation {
                    AppOrientation.update(playerVisible: false, in: $0)
                }
            }.frame(width: 0, height: 0)
        }
        .environment(\.playbackContentClearance, bottomBarClearance)
        .environment(\.setPlaybackInputActive, { playbackInputActive = $0 })
        .environment(\.appTheme, theme)
        .environment(\.purchaseUnit, PurchaseUnit(code: purchaseUnitCode))
        .environment(\.pickTagCategoryTexts, tags.categoryTexts)
        .environment(\.pickTagOrder, tags.order)
        .environment(\.deletedPickTags, tags.deleted)
        .environment(\.pickTagLibrary, tags.definitions)
        .environment(player)
        .environment(recommendationIndex)
        .task(id: player.currentTrack?.coverURL) {
            guard let url = player.currentTrack?.coverURL else { return }
            let version = MediaContentChanges.shared.artworkVersion(for: url)
            let request = await Task.detached(priority: .utility) {
                ArtworkThumbnailRequest(url: url, maximumPixels: 1200, crop: nil, version: version)
            }.value
            guard let request, !Task.isCancelled else { return }
            _ = await ArtworkThumbnailCache.load(request)
        }
        .environment(\.showPlayer, { changeTab(to: Self.playerPage) })
        .environment(\.setFloatingSubtitleStyle, { floatingSubtitles.setStyle($0) })
        .environment(\.floatingSubtitlesEnabled, floatingSubtitles.enabled)
        .overlay(alignment: .topLeading) {
            FloatingSubtitleView(controller: floatingSubtitles) { changeTab(to: Self.playerPage) }
                .environment(player)
        }
        .alert("悬浮字幕", isPresented: Binding(get: { floatingSubtitles.message != nil }, set: { if !$0 { floatingSubtitles.message = nil } })) {
            Button("好", role: .cancel) { floatingSubtitles.message = nil }
        } message: { Text(floatingSubtitles.message ?? "") }
        .environment(\.showPick, {
            openRosterCategory = .characters
            importedWork = nil
            openRosterRequest += 1
            changeTab(to: 1)
        })
        .environment(\.openPlaybackStory, { changeTab(to: 1, openingWorkID: $0) })
        .environment(\.showHome, { changeTab(to: Self.homePage) })
        .environment(\.showWorks, {
            openRosterCategory = .works
            importedWork = nil
            openRosterRequest += 1
            changeTab(to: 1)
        })
        .tint(theme.palette.accent)
    }

    var body: some View {
        styledTabs
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .task {
            let trace = PerformanceTrace.begin(.playbackRestore)
            defer { trace.end() }
            await player.restoreLastTrack(context: modelContext)
        }
        .task(id: player.mediaRefreshRequest) { await player.refreshCurrentMediaIfNeeded() }
        .onChange(of: scenePhase == .active && player.isPlaying, initial: true) { _, playingInForeground in
            UIApplication.shared.isIdleTimerDisabled = playingInForeground
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: visibilitySignature) { player.applyVisibility() }
        .onChange(of: muteDeviceSpeaker) { player.applyOutputProtection() }
        .onChange(of: lockScreenArtworkPrivacy) { player.updateNowPlaying() }
        .onChange(of: showWorkCodes) { player.updateNowPlaying() }
        .onChange(of: selectedTab) { _, newValue in
            PerformanceTrace.event(.tabChange, count: newValue)
        }
        .onChange(of: hasMiniPlayer) {
            if !hasMiniPlayer {
                bottomBarCollapsed = false
                setPlaybackCardExpanded(false)
            }
        }
        .onChange(of: scenePhase) {
            player.handleSceneChange()
            if scenePhase == .active {
                if !changingPlayerOrientation {
                    AppOrientation.update(playerVisible: selectedTab == Self.playerPage, in: windowScene)
                }
                Task {
                    if let message = await TrashMaintenance.run(in: modelContext, prepare: { try player.releaseMedia(for: $0, message: "作品已到期清除") }) {
                        player.error = message
                    }
                    player.applyVisibility()
                }
            }
        }
        .alert("播放提示", isPresented: Binding(
            get: { player.error != nil }, set: { if !$0 { player.error = nil } }
        )) {
            Button("好", role: .cancel) { player.error = nil; player.offersInventoryCheck = false }
        }
        message: { Text(player.error ?? "") }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Work.self, PickTagLibraryRecord.self], inMemory: true)
}

private struct FloatingDisplayTools: View {
    @Binding var appearance: AppAppearance
    let bottomClearance: CGFloat
    let playbackCardClearance: CGFloat
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(WorkNamePrivacy.key) private var hidesNames = false
    @AppStorage(ArtworkPrivacy.key) private var hidesArtwork = false
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingOptions = false
    @State private var showingQueue = false
    @State private var queueStoryID: UUID?
    @Environment(\.openPlaybackStory) private var openPlaybackStory
    @AppStorage("appearance.floatingTools.x") private var horizontalPosition = 1.0
    @AppStorage("appearance.floatingTools.y") private var verticalPosition = 1.0
    @GestureState private var drag = CGSize.zero
    private let diameter: CGFloat = 46
    private let optionSize: CGFloat = 34
    private let optionTarget: CGFloat = 44
    private let optionSpacing: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            let inset = diameter / 2 + 10
            let width = max(0, geometry.size.width - inset * 2)
            let height = max(0, geometry.size.height - inset * 2 - bottomClearance)
            let clearance = max(bottomClearance, playbackCardClearance)
            let availableHeight = max(0, geometry.size.height - inset * 2 - clearance)
            let x = width * min(1, max(0, horizontalPosition))
            let y = min(availableHeight, height * min(1, max(0, verticalPosition)))
            let center = CGPoint(x: inset + min(width, max(0, x + drag.width)),
                                 y: inset + min(availableHeight, max(0, y + drag.height)))
            if showingOptions {
                let halfHeight = (optionTarget * 7 + optionSpacing * 6) / 2
                let edgeInset = optionTarget / 2 + 10
                let onLeadingEdge = center.x < geometry.size.width / 2
                let columnX = onLeadingEdge ? edgeInset : geometry.size.width - edgeInset
                let minY = halfHeight + 10
                let maxY = max(minY, geometry.size.height - clearance - halfHeight - 10)
                optionButtons
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(x: onLeadingEdge ? -16 : 16, y: 0)))
                    .position(x: columnX, y: min(maxY, max(minY, center.y)))
            } else {
                toolButton
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 8, coordinateSpace: .named("floatingDisplayTools"))
                            .updating($drag) { value, translation, _ in translation = value.translation }
                            .onEnded { value in
                                if width > 0 { horizontalPosition = min(1, max(0, (x + value.translation.width) / width)) }
                                if height > 0, abs(value.translation.height) >= 8 {
                                    let draggedY = min(availableHeight, max(0, y + value.translation.height))
                                    if draggedY != y { verticalPosition = draggedY / height }
                                }
                            }
                    )
                    .transition(reduceMotion ? .identity : .opacity)
                    .position(center)
            }
        }
        .sheet(isPresented: $showingQueue, onDismiss: {
            guard let queueStoryID else { return }
            self.queueStoryID = nil
            openPlaybackStory?(queueStoryID)
        }) {
            PlaybackQueueView(openStory: openPlaybackStory == nil ? nil : { id in
                queueStoryID = id
                showingQueue = false
            }, usesPlayerSheetStyle: true)
        }
        .coordinateSpace(name: "floatingDisplayTools")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: playbackCardClearance)
    }

    private var toolButton: some View {
        Button { setOptionsVisible(true) } label: {
            CherryMark(tint: theme.palette.accent)
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
                .frame(width: diameter, height: diameter)
                .background { glassCircle(tint: theme.palette.accent.opacity(0.14)) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开樱桃悬浮球")
        .accessibilityHint("拖动可移动位置")
    }

    private var optionButtons: some View {
        VStack(spacing: optionSpacing) {
            option("headphones", title: "当前播放队列") {
                setOptionsVisible(false)
                showingQueue = true
            }
            option("stop.circle", title: "停止播放") {
                setOptionsVisible(false)
                player.stopPlayback()
            }
            .disabled(player.currentTrack == nil)
            option(theme == .day ? "moon" : "sun.max", title: theme == .day ? "切换夜间" : "切换日间") {
                appearance = theme == .day ? .night : .day
            }
            option("textformat", title: "隐藏作品名", active: hidesNames) { hidesNames.toggle() }
            option(hidesArtwork ? "eye.slash" : "photo", title: "隐藏封面", active: hidesArtwork) {
                hidesArtwork.toggle()
            }
            option("number", title: showWorkCodes ? "切换为默认作品名" : "切换为门牌", active: showWorkCodes) {
                showWorkCodes.toggle()
            }
            option("minus", title: "收起樱桃悬浮球") { setOptionsVisible(false) }
        }
    }

    private func setOptionsVisible(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            showingOptions = visible
        }
    }

    private func option(_ symbol: String, title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? theme.palette.accent : theme.palette.primaryText)
                .frame(width: optionSize, height: optionSize)
                .background { glassCircle(tint: active ? theme.palette.accent.opacity(0.20) : .clear) }
                .frame(width: optionTarget, height: optionTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func glassCircle(tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(tint), in: Circle())
        } else {
            Circle().fill(.ultraThinMaterial)
                .overlay { Circle().fill(tint) }
                .overlay { Circle().strokeBorder(.white.opacity(0.42), lineWidth: 0.6) }
        }
    }
}

private struct ShowPickKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}
extension EnvironmentValues {
    var showPick: () -> Void {
        get { self[ShowPickKey.self] }
        set { self[ShowPickKey.self] = newValue }
    }
}

private struct FloatingSubtitlesEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FloatingSubtitleStyleKey: EnvironmentKey {
    static let defaultValue: (FloatingSubtitleStyle?) -> Void = { _ in }
}
extension EnvironmentValues {
    var floatingSubtitlesEnabled: Bool {
        get { self[FloatingSubtitlesEnabledKey.self] }
        set { self[FloatingSubtitlesEnabledKey.self] = newValue }
    }
    var setFloatingSubtitleStyle: (FloatingSubtitleStyle?) -> Void {
        get { self[FloatingSubtitleStyleKey.self] }
        set { self[FloatingSubtitleStyleKey.self] = newValue }
    }
}

private struct ShowWorksKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}
extension EnvironmentValues {
    var showWorks: () -> Void {
        get { self[ShowWorksKey.self] }
        set { self[ShowWorksKey.self] = newValue }
    }
}

private struct ShowHomeKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    @Entry var purchaseUnit = PurchaseUnit.points

    var showHome: () -> Void {
        get { self[ShowHomeKey.self] }
        set { self[ShowHomeKey.self] = newValue }
    }
}
