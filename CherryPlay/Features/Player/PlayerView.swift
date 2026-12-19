import SwiftUI
import UIKit
import AVFoundation
import PDFKit

struct PlayerSubtitleDefaults: DynamicProperty {
    @AppStorage(PlaybackDefaultPreferences.subtitlesKey) private var legacyShowsSubtitles = true
    @AppStorage(PlaybackDefaultPreferences.subtitleModeKey) private var legacyMode = ""
    @AppStorage(PlayerStyle.normal.subtitlePreferenceKey) private var normal = ""
    @AppStorage(PlayerStyle.subtitles.subtitlePreferenceKey) private var subtitlesA = ""
    @AppStorage(PlayerStyle.subtitlesB.subtitlePreferenceKey) private var subtitlesB = ""
    @AppStorage(PlayerStyle.subtitlesC.subtitlePreferenceKey) private var subtitlesC = ""
    @AppStorage(PlayerStyle.call.subtitlePreferenceKey) private var faceTime = ""

    var snapshot: [PlayerStyle: PlaybackSubtitlePreference] {
        Dictionary(uniqueKeysWithValues: PlayerStyle.allCases.map { ($0, mode(for: $0)) })
    }

    func mode(for style: PlayerStyle) -> PlaybackSubtitlePreference {
        let saved: String
        switch style {
        case .normal: saved = normal
        case .subtitles: saved = subtitlesA
        case .subtitlesB: saved = subtitlesB
        case .subtitlesC: saved = subtitlesC
        case .call: saved = faceTime
        }
        if let option = PlaybackSubtitlePreference(rawValue: saved), style.subtitleOptions.contains(option) {
            return option
        }
        if let previous = PlaybackSubtitlePreference(rawValue: legacyMode) {
            return style.subtitleOptions.contains(previous) ? previous : style.standardSubtitles
        }
        return legacyShowsSubtitles ? style.standardSubtitles : .off
    }

    func set(_ mode: PlaybackSubtitlePreference, for style: PlayerStyle) {
        switch style {
        case .normal: normal = mode.rawValue
        case .subtitles: subtitlesA = mode.rawValue
        case .subtitlesB: subtitlesB = mode.rawValue
        case .subtitlesC: subtitlesC = mode.rawValue
        case .call: faceTime = mode.rawValue
        }
    }
}

private enum PlayerPanel: Hashable, Identifiable {
    case sleepTimer, speed, playerStyle, addToPlaylist(UUID), editSubtitle(PlaybackStore.SubtitleEdit)
    var id: Self { self }
}

private enum PlayerWorkPanel: Hashable, Identifiable {
    case information(UUID)
    case files(UUID, showsDocuments: Bool)

    var id: Self { self }
}

@MainActor @Observable
private final class PlayerSlidePosition {
    var progress: CGFloat = 0
}

private struct PlayerPageOffset: ViewModifier {
    let position: PlayerSlidePosition
    let width: CGFloat
    let pageIndex: CGFloat
    let direction: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let translation = reduceMotion ? 0 : width * direction * (position.progress - pageIndex)
        let pixelAlignedTranslation = (translation * displayScale).rounded() / displayScale
        content.visualEffect { page, _ in
            page.offset(x: pixelAlignedTranslation)
        }
    }
}

private enum PlayerSwipe {
    case openQueue, closeQueue
}

// 紧凑菜单等入口使用无动画事务，原生底部面板可使用系统过渡。
var playerPopupTransaction: Transaction {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    return transaction
}

struct PlayerView: View {
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @AppStorage(PlaybackStore.speakerProtectionKey) private var protectsDeviceSpeaker = true
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @AppStorage(ArtworkPrivacy.key) private var hidesArtwork = false
    var openStory: ((UUID) -> Void)? = nil
    let closePlayer: () -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PlayerStyle.normal.subtitleFontSizeKey) private var normalSubtitleSize = 0
    @AppStorage(PlayerStyle.subtitles.subtitleFontSizeKey) private var subtitleASize = 0
    @AppStorage(PlayerStyle.subtitlesB.subtitleFontSizeKey) private var subtitleBSize = 0
    @AppStorage(PlayerStyle.subtitlesC.subtitleFontSizeKey) private var subtitleCSize = 0
    @AppStorage(PlayerStyle.call.subtitleFontSizeKey) private var faceTimeSubtitleSize = 0
    private enum PlayerMenuPage { case main, subtitleSizes }
    @State private var playerMenuPage: PlayerMenuPage = .main

    private var savedSubtitleFontSize: Int {
        get {
            switch style {
            case .normal: normalSubtitleSize
            case .subtitles: subtitleASize
            case .subtitlesB: subtitleBSize
            case .subtitlesC: subtitleCSize
            case .call: faceTimeSubtitleSize
            }
        }
        nonmutating set {
            switch style {
            case .normal: normalSubtitleSize = newValue
            case .subtitles: subtitleASize = newValue
            case .subtitlesB: subtitleBSize = newValue
            case .subtitlesC: subtitleCSize = newValue
            case .call: faceTimeSubtitleSize = newValue
            }
        }
    }
    @ScaledMetric(relativeTo: .title2) private var fullScreenSubtitleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .title3) private var standardSubtitleScale: CGFloat = 1

    private var subtitleFontSize: CGFloat {
        let selected = PlaybackDefaultPreferences.normalizedSubtitleFontSize(savedSubtitleFontSize)
        let fullScreen = style.usesSubtitleLayout
        let base = selected == 0 ? (fullScreen ? 22 : 20) : selected
        return min(28, CGFloat(base) * (fullScreen ? fullScreenSubtitleScale : standardSubtitleScale))
    }
    @ScaledMetric(relativeTo: .title2) private var defaultTrackTitleFontSize: CGFloat = 23
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var savedBackwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var savedForwardSeconds = 10
    private var backwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedBackwardSeconds) ? savedBackwardSeconds : 10 }
    private var forwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedForwardSeconds) ? savedForwardSeconds : 10 }
    @AppStorage(PlaybackDefaultPreferences.playerStyleKey) private var defaultPlayerStyle: PlayerStyle = .normal
    private var subtitleDefaults = PlayerSubtitleDefaults()
    @AppStorage(PlaybackDefaultPreferences.faceTimeHeaderFollowsControlsKey) private var faceTimeHeaderFollowsControls = false
    @AppStorage(PlaybackDefaultPreferences.portraitTitleFollowsControlsKey) private var defaultTitleFollowsControls = true
    @AppStorage(PlaybackDefaultPreferences.faceTimeButtonsFollowControlsKey) private var faceTimeButtonsFollowControls = true
    private var renderedStyle: PlayerStyle?
    private var style: PlayerStyle { renderedStyle ?? activeStyle }

    private var activeStyle: PlayerStyle {
        if player.videoPlayer != nil || readingDocument != nil { return .normal }
        return player.sessionPlayerStyle ?? defaultPlayerStyle
    }
    @State private var showsFullScreenVideo = false
    @State private var showsVideoControls = true
    @State private var faceTimeControlsVisible = true
    @State private var normalControlsVisible = true
    @State private var subtitleControlsVisible = true
    @AppStorage("player.fullScreenControlsCanHide") private var fullScreenControlsCanHide = true
    @AppStorage("player.subtitleCLandscapeTitleHidden") private var subtitleCTitleHidden = false
    @State private var panel: PlayerPanel?
    @State private var workPanel: PlayerWorkPanel?
    @State private var readingDocument: URL?
    @State private var showingQueue = false
    @State private var leavesQueueForStory = false
    @State private var queueMounted = false
    @State private var queuePosition = PlayerSlidePosition()
    private let queueDirection: CGFloat = -1
    private let pageSwipeStartDistance: CGFloat = 16
    private let closeQueueStartDistance: CGFloat = 12
    @State private var fadingStyle: PlayerStyle?
    @State private var styleFadeOpacity = 0.0
    @State private var activeSwipe: PlayerSwipe?
    @State private var settlingMode = false
    @State private var queueOpensOnAppear = false
    @State private var settlingQueue = false
    @State private var scrubbingPlayerProgress = false
    @GestureState private var queueGestureActive = false
    @Environment(\.accessibilityReduceMotion) private var reduceQueueMotion
    @State private var subtitleVisibilityOverride: Bool?
    @State private var subtitleLayoutOverrides: [PlayerStyle: PlaybackSubtitlePreference] = [:]
    @State private var showingPlayerMenu = false
    @State private var expandsLandscapeTools = false
    private var playerMenuPresentation: Binding<Bool> {
        Binding {
            style == activeStyle && showingPlayerMenu
        } set: { presented in
            guard style == activeStyle else { return }
            showingPlayerMenu = presented
        }.transaction(playerPopupTransaction)
    }
    @State private var pendingFloatingSubtitles: Bool?
    @State private var panelAfterMenu: PlayerPanel?
    @Environment(\.floatingSubtitlesEnabled) private var floatingSubtitlesEnabled
    @Environment(\.showFloatingSubtitles) private var showFloatingSubtitles
    @State private var windowScene: UIWindowScene?
    @State private var artworkDraft: PlayerArtworkPlacement?
    @State private var editingArtworkWorkID: UUID?
    @State private var editingArtworkKey: String?
    @State private var artworkSaveError: String?
    @State private var artworkCharacterSelection: (workID: UUID, characters: [PlayerArtworkCharacter])?
    @State private var resolvedLocalArtwork: (request: LocalArtworkReference, url: URL?)?
    @State private var defaultArtworkSize: CGSize?

    private var showSubtitles: Bool {
        get { subtitleVisibilityOverride ?? (subtitleDefaults.mode(for: activeStyle) != .off) }
        nonmutating set { subtitleVisibilityOverride = newValue }
    }
    private var activeSubtitleLayout: PlaybackSubtitlePreference {
        let mode = subtitleLayoutOverrides[style] ?? subtitleDefaults.mode(for: style)
        if landscape && mode == .centeredMultiple { return .multiple }
        return mode == .off ? style.standardSubtitles : mode
    }
    private var usesMultilineSubtitles: Bool {
        activeSubtitleLayout == .multiple || activeSubtitleLayout == .centeredMultiple
    }

    private var showsDefaultTitle: Bool { artworkDraft == nil && (controlsVisible || !defaultTitleFollowsControls) }
    private var landscape: Bool { verticalSizeClass == .compact }
    private var isPortraitStyleA: Bool { style == .subtitles && !landscape }
    private var controlsVisible: Bool { style == .normal ? (normalControlsVisible || readingDocument != nil) && artworkDraft == nil : (style.usesSubtitleLayout ? subtitleControlsVisible : faceTimeControlsVisible) }

    private var canOpenQueueStory: Bool {
        showingQueue && !settlingQueue && !queueGestureActive && activeSwipe == nil
    }

    var body: some View {
        GeometryReader { safeGeometry in
            GeometryReader { viewport in
                playerPages(size: viewport.size, insets: safeGeometry.safeAreaInsets)
            }
            .ignoresSafeArea(.container, edges: .horizontal)
        }
        .background { playerPagingBackground }
        .environment(\.usesNeutralPlayerControls, coverToolbarInk != nil)
        .environment(\.usesThemeColorsForSubtitleGlow, coverColors.isEmpty)
        .opacity(isReadyToPresent ? 1 : 0)
        .allowsHitTesting(isReadyToPresent)
        .accessibilityHidden(!isReadyToPresent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: isReadyToPresent)
        .task(id: coverColorSource) {
            if let source = coverColorSource {
                let colors = await BoxPickArtworkGlass.spatialColors(source.url)
                guard !Task.isCancelled, source == coverColorSource else { return }
                loadedCoverColors = (source, colors)
            }
            guard !Task.isCancelled else { return }
            isReadyToPresent = true
        }
    }

    private func playerPages(size: CGSize, insets: EdgeInsets) -> some View {
        let width = size.width
        return ZStack {
            playerScreen
                .safeAreaPadding(.leading, insets.leading)
                .safeAreaPadding(.trailing, insets.trailing)
                .frame(width: width, height: size.height)
                .background { playerPagingBackground }
                .modifier(PlayerPageOffset(position: queuePosition, width: width, pageIndex: 0, direction: queueDirection))
                .modifier(PlayerPageSwipeModifier(onQueue: false, width: width, playerView: self))
                .allowsHitTesting(!showingQueue && !settlingQueue && !settlingMode)
                .accessibilityHidden(showingQueue)
            if queueMounted {
                PlaybackQueueView(openStory: openStory.map { action in
                    { workID in
                        guard canOpenQueueStory else { return }
                        leavesQueueForStory = true
                        action(workID)
                    }
                }, closePage: closeQueue, allowsStoryTap: canOpenQueueStory,
                   alignsWithPlayerTopBar: style == .normal && !landscape,
                   coverColors: coverColors)
                .safeAreaPadding(.leading, insets.leading)
                .safeAreaPadding(.trailing, insets.trailing)
                .frame(width: width, height: size.height)
                .background { playerPagingBackground }
                .modifier(PlayerPageOffset(position: queuePosition, width: width, pageIndex: 1, direction: queueDirection))
                .modifier(PlayerPageSwipeModifier(onQueue: true, width: width, playerView: self))
                .allowsHitTesting(showingQueue && !settlingQueue)
                .accessibilityHidden(!showingQueue)
                .transition(.identity)
                .onAppear {
                    guard queueOpensOnAppear else { return }
                    queueOpensOnAppear = false
                    settleQueue(open: true)
                }
            }
        }
        .frame(width: width, height: size.height)
        .background { playerPagingBackground }
        .overlay(alignment: .top) {
            if !landscape && style != .call && artworkDraft == nil && readingDocument == nil {
                pageIndicator
                    .frame(height: AppLayout.interactionHeight)
                    .opacity(controlsVisible || showingQueue ? 1 : 0)
                    .accessibilityHidden(!controlsVisible && !showingQueue)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear {
            guard leavesQueueForStory else { return }
            leavesQueueForStory = false
            finishQueuePresentation(open: false)
        }
        .onChange(of: queueGestureActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                guard !queueGestureActive else { return }
                cancelPageSwipe()
            }
        }
    }

    @ViewBuilder private var playerPagingBackground: some View {
        if !coverColors.isEmpty {
            PlayerBackdrop(style: .normal, landscape: landscape, coverColors: coverColors)
        } else if theme == .day {
            DaytimePlayerColors.background(landscape: landscape).ignoresSafeArea()
        } else {
            theme.palette.backgroundTop.ignoresSafeArea()
        }
    }

    private var pageIndicator: some View {
        let selected = showingQueue ? 1 : 0
        return HStack(spacing: 5) {
            ForEach(0..<2) { page in
                Capsule()
                    .fill(page == selected ? playerAccent : playerAccent.opacity(0.36))
                    .frame(width: page == selected ? 11 : 4, height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showingQueue ? "播放列表" : style.title)
        .accessibilityValue("第 \(selected + 1) 页，共 2 页")
    }

    private var visibleModePages: [PlayerStyle] {
        if let fadingStyle { return [style, fadingStyle] }
        return [style]
    }

    private var showsLandscapePanel: Bool {
        guard landscape, case .information? = workPanel else { return false }
        return true
    }

    private func closeLandscapePanel() {
        workPanel = nil
    }

    private var playerScreen: some View {
        LibraryNavigationStack {
            ZStack {
                ForEach(visibleModePages) { page in
                    modePage(page)
                        .opacity(page == fadingStyle ? styleFadeOpacity : 1)
                        .allowsHitTesting(page == style && fadingStyle == nil)
                        .accessibilityHidden(page != style)
                        .onChange(of: page == fadingStyle, initial: true) { _, incoming in
                            if incoming { fadeInStyle(page) }
                        }
                }
            }
            .overlay { artworkEditorOverlay }
            .accessibilityHidden(showsLandscapePanel)
            .overlay {
                if showsLandscapePanel, let workPanel {
                    GeometryReader { geometry in
                        ZStack {
                            Color.black.opacity(0.32).ignoresSafeArea()
                                .onTapGesture(perform: closeLandscapePanel)
                                .accessibilityHidden(true)
                            playerWorkPanelContent(workPanel, onClose: closeLandscapePanel)
                                .scrollContentBackground(.hidden)
                                .frame(width: min(560, max(0, geometry.size.width - 48)),
                                       height: max(0, geometry.size.height - 24))
                                .background {
                                    HomeAtmosphere().opacity(0.78)
                                        .background(.thinMaterial)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 26))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 26)
                                        .strokeBorder(playerToolOutline ?? playerAccent.opacity(0.28), lineWidth: 0.5)
                                        .allowsHitTesting(false)
                                }
                                .accessibilityAddTraits(.isModal)
                                .accessibilityAction(.escape) { closeLandscapePanel() }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: showsLandscapePanel)
            .contentShape(Rectangle())
            .background(WindowSceneReader { windowScene = $0 }.frame(width: 0, height: 0))
            .foregroundStyle(theme.palette.primaryText)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .sheet(item: $panel) { panel in
                playerPanelContent(panel)
                    .modifier(PlayerSheetBackground())
                    .presentationCompactAdaptation(.sheet)
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: Binding(
                get: { showsLandscapePanel ? nil : workPanel },
                set: { if !showsLandscapePanel { workPanel = $0 } }
            )) { panel in
                playerWorkPanelContent(panel)
                    .modifier(PlayerSheetBackground())
                    .presentationDetents(landscape ? [.large] : [.medium, .large])
                    .presentationCompactAdaptation(.sheet)
                    .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $showsFullScreenVideo) {
                if let video = player.videoPlayer {
                    fullScreenVideo(video)
                }
            }
            .onChange(of: verticalSizeClass) {
                showingPlayerMenu = false
                expandsLandscapeTools = false
                cancelArtworkEditing()
            }
            .onChange(of: style, initial: true) {
                resetStyleControls()
            }
            .onChange(of: subtitleDefaults.snapshot) { previous, current in
                if previous[activeStyle] != current[activeStyle] { subtitleVisibilityOverride = nil }
                for option in PlayerStyle.allCases where previous[option] != current[option] {
                    subtitleLayoutOverrides[option] = nil
                }
            }
            .onChange(of: player.currentTrack?.workID) {
                cancelArtworkEditing()
                readingDocument = nil
            }
            .onChange(of: player.videoPlayer != nil) { _, hasVideo in
                cancelArtworkEditing()
                if !hasVideo { showsFullScreenVideo = false }
            }
            .task(id: artworkCharacterRequest) {
                artworkCharacterSelection = nil
                guard let request = artworkCharacterRequest else { return }
                let characters = await player.playerArtworkCharacters()
                guard !Task.isCancelled else { return }
                artworkCharacterSelection = (request.id, characters)
            }
            .task(id: localArtworkReference) {
                guard let request = localArtworkReference else { return }
                let reader = Task.detached(priority: .userInitiated) {
                    guard let root = try? WorkFiles.url(for: request.directory) else { return nil as URL? }
                    return try? BackupArchive.safeURL(request.path, in: root)
                }
                let url = await reader.value
                guard !Task.isCancelled, localArtworkReference == request else { return }
                resolvedLocalArtwork = (request, url)
            }
            .task(id: player.currentTrack?.id) { await player.refreshSubtitlesIfNeeded() }
            .onDisappear { cancelArtworkEditing() }
            .alert("封面未保存", isPresented: Binding(get: { artworkSaveError != nil }, set: { if !$0 { artworkSaveError = nil } })) {
                Button("好", role: .cancel) { artworkSaveError = nil }
            } message: { Text(artworkSaveError ?? "") }
        }
    }

    private func modePage(_ page: PlayerStyle) -> some View {
        var view = self
        view.renderedStyle = page
        return view.playerPageContent
    }

    private var usesRoseBackdrop: Bool { theme == .day && coverColors.isEmpty }
    private var coverToolbarInk: Color? {
        theme == .day && !coverColors.isEmpty ? DaytimePlayerColors.coverToolbarInk : nil
    }
    private var playerAccent: Color {
        coverToolbarInk ?? (usesRoseBackdrop ? DaytimePlayerColors.icon : theme.palette.accent)
    }
    private var playerSymbolColor: Color? {
        coverToolbarInk ?? (usesRoseBackdrop ? DaytimePlayerColors.icon : nil)
    }
    private var playerToolOutline: Color? {
        coverToolbarInk == nil ? (usesRoseBackdrop ? DaytimePlayerColors.toolOutline : nil) : DaytimePlayerColors.coverToolOutline
    }

    private struct CoverColorSource: Equatable {
        let url: URL
        let revision: UInt64?
    }

    @State private var isReadyToPresent = false
    @State private var loadedCoverColors: (source: CoverColorSource, colors: [Color])?

    private var coverColorSource: CoverColorSource? {
        guard let url = player.currentTrack?.coverURL else { return nil }
        return CoverColorSource(url: url, revision: player.artworkSourceRequest?.mediaRevision)
    }

    private var coverColors: [Color] {
        guard let loadedCoverColors, loadedCoverColors.source == coverColorSource,
              loadedCoverColors.colors.count == 9 else { return [] }
        return loadedCoverColors.colors
    }

    private var playerPageContent: some View {
        ZStack {
            PlayerBackdrop(style: style, landscape: landscape, coverColors: coverColors)
            if let track = player.currentTrack {
                if style == .subtitles {
                    SubtitleCoverBackground(url: selectedArtworkURL, landscape: landscape, placement: artworkDraft ?? savedArtworkPlacement,
                                            fallbackURLs: artworkFallbackURLs)
                    if theme == .day, artworkDraft == nil { daytimeArtworkTint }
                } else if style == .call || style == .subtitlesB {
                    PlayerCoverBackground(url: selectedArtworkURL, verticalOffset: landscape ? 0 : 40, landscapeShift: landscape ? 24 : 0,
                                          placement: artworkDraft ?? savedArtworkPlacement, fallbackURLs: artworkFallbackURLs)
                    if theme == .day, artworkDraft == nil {
                        daytimeArtworkTint
                    } else if theme == .night && style == .subtitlesB {
                        subtitleBackgroundTint
                    }
                }
                if style == .normal && artworkDraft == nil && readingDocument == nil {
                    Button { toggleControls() } label: {
                        Color.clear.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(controlsVisible ? "隐藏播放控制" : "显示播放控制")
                }
                GeometryReader { geometry in
                    ZStack {
                        if style == .call {
                            callLayout(track, geometry: geometry)
                        } else if style == .subtitlesC {
                            subtitleStudyLayout(track)
                        } else if style.usesSubtitleLayout {
                            subtitleLayout(geometry: geometry)
                        } else if landscape {
                            normalLandscapeLayout(track, geometry: geometry)
                        } else {
                            normalPortraitLayout(track, geometry: geometry)
                        }
                    }
                    .allowsHitTesting(artworkDraft == nil)
                    .overlay(alignment: .topLeading) {
                        if (style == .subtitles || style == .subtitlesB) && style == activeStyle
                            && artworkDraft == nil && player.isHoldingTemporaryDoubleSpeed {
                            CoverSpeedBadge()
                                .frame(width: style == .subtitles && landscape ? geometry.size.width * 0.57 : geometry.size.width)
                                .padding(.top, landscape ? 54 : 76)
                        }
                    }
                }
            } else {
                ContentUnavailableView("还没有播放内容", systemImage: "play.circle",
                    description: Text("前往资料库，点选作品中的一条音轨开始聆听。"))
                VStack {
                    HStack {
                        closeButton; Spacer()
                        if !player.queue.isEmpty {
                            Button { openQueue() } label: { Image(systemName: "list.bullet").frame(width: 44, height: 44) }
                                .accessibilityLabel("稍后再听队列")
                        }
                    }
                    Spacer()
                }.padding(.horizontal, 14)
            }
        }
    }

    @ViewBuilder private var artworkEditorOverlay: some View {
        if artworkDraft != nil {
            PlayerArtworkEditor(placement: Binding(
                get: { artworkDraft ?? PlayerArtworkPlacement() },
                set: { artworkDraft = $0 }), onCancel: cancelArtworkEditing, onSave: saveArtworkEditing,
                                loadLocalImages: { await player.playerLocalArtworkChoices() },
                                hasCoverImage: player.currentTrack?.coverURL != nil, characters: artworkCharacters,
                                imageDisplaySize: style == .normal ? defaultArtworkSize : nil,
                                imageWidthFraction: style == .subtitles && landscape ? 0.624 : (style == .subtitles ? 1.04 : 1),
                                imageHeightFraction: style == .subtitles && !landscape ? 0.5616 : (style == .subtitles ? 1.04 : 1),
                                imageHeightExtra: landscape && (style == .call || style == .subtitlesB) ? 48 : 0)
        }
    }

    private func canStartPageSwipe(_ motion: CGPoint, onQueue: Bool) -> Bool {
        guard !landscape, abs(motion.x) > abs(motion.y) * 1.25 else { return false }
        if onQueue { return motion.x * queueDirection < 0 }
        return motion.x * queueDirection > 0 && artworkDraft == nil && readingDocument == nil
            && panel == nil && !showingPlayerMenu && !scrubbingPlayerProgress
            && !(style == .subtitlesB && player.isHoldingTemporaryDoubleSpeed)
    }

    private struct PlayerPageSwipeModifier: ViewModifier {
        let onQueue: Bool
        let width: CGFloat
        let playerView: PlayerView

        func body(content: Content) -> some View {
            if #available(iOS 18, *) {
                content.gesture(HorizontalPlayerPan(
                    accepts: { playerView.canStartPageSwipe($0, onQueue: onQueue) },
                    changed: { playerView.updatePageSwipe($0, onQueue: onQueue, width: width) },
                    ended: { playerView.endPageSwipe($0, projected: $0 + $1 * 0.2, velocity: $1, width: width) },
                    cancelled: { playerView.cancelPageSwipe() }
                ))
            } else {
                content.simultaneousGesture(playerView.pageSwipe(onQueue: onQueue, width: width))
            }
        }
    }

    private func pageSwipe(onQueue: Bool, width: CGFloat) -> some Gesture {
        let minimumDistance = onQueue ? closeQueueStartDistance : pageSwipeStartDistance
        return DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .updating($queueGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                let motion = CGPoint(x: value.translation.width, y: value.translation.height)
                guard activeSwipe != nil || canStartPageSwipe(motion, onQueue: onQueue) else { return }
                updatePageSwipe(value.translation.width, onQueue: onQueue, width: width)
            }
            .onEnded { value in
                endPageSwipe(value.translation.width, projected: value.predictedEndTranslation.width,
                             velocity: value.velocity.width, width: width)
            }
    }

    private func updatePageSwipe(_ x: CGFloat, onQueue: Bool, width: CGFloat) {
        guard width > 0, !settlingQueue, !settlingMode else { return }
        let startDistance = onQueue ? closeQueueStartDistance : pageSwipeStartDistance
        let direction = onQueue ? -queueDirection : queueDirection
        if activeSwipe == nil {
            guard showingQueue == onQueue, x * direction >= startDistance,
                  canStartPageSwipe(CGPoint(x: x, y: 0), onQueue: onQueue) else { return }
            activeSwipe = onQueue ? .closeQueue : .openQueue
            if !onQueue && !reduceQueueMotion { queueMounted = true }
        }
        guard !reduceQueueMotion else { return }
        let progress = min(1, max(0, (x * direction - startDistance) / width))
        queuePosition.progress = onQueue ? 1 - progress : progress
    }

    private func endPageSwipe(_ x: CGFloat, projected: CGFloat, velocity: CGFloat, width: CGFloat) {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        let opening = swipe == .openQueue
        let direction = opening ? queueDirection : -queueDirection
        let distance = x * direction
        let startDistance = opening ? pageSwipeStartDistance : closeQueueStartDistance
        let completes = distance >= startDistance + width * 0.22
            || (distance >= 34 && projected * direction > startDistance + width * 0.30)
        settleQueue(open: completes ? opening : !opening, velocity: velocity * queueDirection / max(width, 1))
    }

    private func cancelPageSwipe() {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        settleQueue(open: swipe == .closeQueue)
    }

    @ViewBuilder private func playerPanelContent(_ panel: PlayerPanel) -> some View {
        switch panel {
        case .sleepTimer:
            sleepTimerPanel
        case .speed:
            playbackSpeedPanel
        case .playerStyle:
            playerStylePanel
        case .editSubtitle(let edit):
            PlayerSubtitleEditor(edit: edit)
        case .addToPlaylist(let trackID):
            if let track = player.currentTrackForCollection, track.id == trackID {
                WorkTracksDestinationPicker(tracks: [track], usesPlayerSheetStyle: true) {}
                    .presentationDetents([.medium, .large])
            }
        }
    }

    @ViewBuilder private func playerWorkPanelContent(_ panel: PlayerWorkPanel, onClose: (() -> Void)? = nil) -> some View {
        switch panel {
        case .files(let trackID, let showsDocuments):
            PlayerWorkFilesPanel(trackID: trackID, initialRoute: showsDocuments ? .documents : nil,
                                 currentDocument: readingDocument, onClose: onClose) { url in
                readingDocument = url
                normalControlsVisible = true
                workPanel = nil
            }
        case .information(let workID):
            WorkInformationSheet(workID: workID, onClose: onClose)
        }
    }

    private func toggleControls() {
        if style == .normal { normalControlsVisible.toggle() }
        else if style.usesSubtitleLayout {
            if fullScreenControlsCanHide { subtitleControlsVisible.toggle() }
        }
        else { faceTimeControlsVisible.toggle() }
    }

    private var artworkPlacementKey: String { style.rawValue + (landscape ? ".landscape" : ".portrait") }
    private var savedArtworkPlacement: PlayerArtworkPlacement {
        player.artworkPlacement(for: artworkPlacementKey, defaultSource: style == .normal ? .cover : .character)
    }

    private var artworkCharacterRequest: HomeGreetingCatalog.Snapshot? {
        guard player.videoPlayer == nil || artworkDraft != nil || savedArtworkPlacement.selectedSource == .character else { return nil }
        return player.artworkSourceRequest
    }

    private var artworkCharacters: [PlayerArtworkCharacter] {
        guard let artworkCharacterSelection, artworkCharacterSelection.workID == player.currentTrack?.workID else { return [] }
        return artworkCharacterSelection.characters
    }

    private var selectedArtworkCharacter: PlayerArtworkCharacter? {
        let id = (artworkDraft ?? savedArtworkPlacement).characterID
        return artworkCharacters.first { $0.id == id } ?? artworkCharacters.first
    }

    private struct LocalArtworkReference: Hashable, Sendable {
        let workID: UUID
        let directory: String
        let path: String
        let mediaRevision: UInt64
    }

    private var localArtworkReference: LocalArtworkReference? {
        let placement = artworkDraft ?? savedArtworkPlacement
        guard placement.selectedSource == .local, let path = placement.localImagePath,
              let source = player.artworkSourceRequest, !source.directory.isEmpty else { return nil }
        return LocalArtworkReference(workID: source.id, directory: source.directory,
                                     path: path, mediaRevision: source.mediaRevision)
    }

    private var selectedArtworkURL: URL? {
        let cover = player.currentTrack?.coverURL
        switch (artworkDraft ?? savedArtworkPlacement).selectedSource {
        case .cover: return cover ?? player.fallbackArtworkURL
        case .character: return selectedArtworkCharacter?.url ?? cover ?? player.fallbackArtworkURL
        case .local:
            guard let reference = localArtworkReference, let resolvedLocalArtwork,
                  resolvedLocalArtwork.request == reference else { return cover ?? player.fallbackArtworkURL }
            return resolvedLocalArtwork.url ?? cover ?? player.fallbackArtworkURL
        }
    }

    private var artworkFallbackURLs: [URL] {
        [player.currentTrack?.coverURL, player.fallbackArtworkURL].compactMap { $0 }
    }

    private func beginArtworkEditing() {
        guard let workID = player.currentTrack?.workID else { return }
        editingArtworkWorkID = workID
        editingArtworkKey = artworkPlacementKey
        artworkDraft = savedArtworkPlacement
        faceTimeControlsVisible = true
        playerMenuPresentation.wrappedValue = false
        guard style != .normal else { return }
        let request = player.artworkSourceRequest
        Task {
            let characters = await player.playerArtworkCharacters()
            guard player.currentTrack?.workID == workID, player.artworkSourceRequest == request, artworkDraft != nil else { return }
            artworkCharacterSelection = (workID, characters)
        }
    }

    private func cancelArtworkEditing() {
        artworkDraft = nil
        editingArtworkWorkID = nil
        editingArtworkKey = nil
    }

    private func saveArtworkEditing() {
        guard let artworkDraft, let editingArtworkWorkID, let editingArtworkKey else { return }
        do {
            try player.saveArtworkPlacement(artworkDraft, workID: editingArtworkWorkID, key: editingArtworkKey)
            cancelArtworkEditing()
        } catch { artworkSaveError = error.localizedDescription }
    }

    @ViewBuilder private var closeButton: some View {
        if landscape {
            PlayerRotationButton(windowScene: windowScene, symbolColor: coverToolbarInk, usesSubtitleGlass: true)
        } else {
            Button(action: closePlayer) { subtitleGlassIcon("chevron.down") }
                .accessibilityLabel("收起播放器")
        }
    }

    private let subtitlePlaybackButtonHeight: CGFloat = 44
    private let subtitlePlaybackVerticalPadding: CGFloat = 4

    @ViewBuilder private func subtitleGlassIcon(_ symbol: String, size: CGFloat = 52, sharedGlass: Bool = false,
                                   matchesPlaybackHeight: Bool = false) -> some View {
        let size = matchesPlaybackHeight
            ? subtitlePlaybackButtonHeight + 2 * subtitlePlaybackVerticalPadding
            : (landscape ? 44 : size)
        let icon = Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
        let ink = symbol == "chevron.down" && usesRoseBackdrop ? DaytimePlayerColors.primary : playerAccent
        if sharedGlass {
            icon.frame(maxWidth: .infinity)
                .frame(height: size)
                .foregroundStyle(ink)
                .contentShape(Rectangle())
        } else {
            icon.frame(width: size, height: size)
                .homeGlass(radius: size / 2, showsFlowers: false)
                .foregroundStyle(ink)
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Rectangle())
        }
    }

    private var subtitleBackgroundTint: some View {
        let colors = [Color(red: 0.16, green: 0.17, blue: 0.32),
                      Color(red: 0.16, green: 0.17, blue: 0.28),
                      Color(red: 0.09, green: 0.09, blue: 0.17)]
        let opacities = [0.70, 0.66, 0.86]
        return Group {
            if !coverColors.isEmpty {
                PlayerPickColorField(samples: coverColors)
                    .mask {
                        LinearGradient(colors: opacities.map { Color.white.opacity($0) },
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
            } else {
                LinearGradient(colors: zip(colors, opacities).map { $0.0.opacity($0.1) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .overlay { VioletNightBackground.subtleOverlay }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var daytimeArtworkTint: some View {
        let tint = Color(red: 137 / 255, green: 116 / 255, blue: 134 / 255)
        return Group {
            if style == .subtitlesB {
                Group {
                    if !coverColors.isEmpty {
                        PlayerPickColorField(samples: coverColors)
                    } else {
                        DaytimePlayerColors.background(landscape: landscape)
                    }
                }
                .opacity(0.48)
            } else {
                LinearGradient(stops: [
                    .init(color: tint.opacity(0.12), location: 0),
                    .init(color: tint.opacity(0.14), location: 0.45),
                    .init(color: Color(red: 115 / 255, green: 78 / 255, blue: 100 / 255).opacity(0.30), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var subtitleGlowScale: Float {
        guard style == .subtitlesB || style == .call else { return 1 }
        return 1.45
    }

    private func subtitleLayout(geometry: GeometryProxy) -> some View {
        let isStyleB = style == .subtitlesB
        let isPortraitB = isStyleB && !landscape
        let isLandscapeB = isStyleB && landscape
        let centersMultiline = isLandscapeB || (isPortraitB && activeSubtitleLayout == .centeredMultiple)
        let usesSideColumn = landscape && !isStyleB
        let screenHeight = geometry.size.height
        let portraitArtworkBoundary = screenHeight * 0.38
        let portraitReadingHeight = max(0, screenHeight - portraitArtworkBoundary - 64)
        let readingTop: CGFloat = isStyleB
            ? (isPortraitB ? min(184, max(0, (screenHeight - 280) / 2)) : 68)
            : (landscape ? 0 : portraitArtworkBoundary + max(0, portraitReadingHeight * 0.26 - 12))
        let sideInset: CGFloat = isLandscapeB ? 128 : 16
        let showsReading = isStyleB ? showsInlineSubtitles : showSubtitles
        let usesSingleCaption = isStyleB && !usesMultilineSubtitles
        let currentFocus = screenHeight * (landscape ? 0.78 : 0.75)
        let lineHeight = UIFont.systemFont(ofSize: subtitleFontSize, weight: .medium).lineHeight
        let lastReadableCenter = screenHeight - AppLayout.browserToolHitSize - lineHeight / 2
        let landscapeCaptionDrop = (screenHeight + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom) * 0.036
        let bottomFocus = landscape ? min(currentFocus + 46 + landscapeCaptionDrop, screenHeight - 24)
            : min(currentFocus + 28, max(currentFocus, lastReadableCenter))
        let centersSingleCaption = activeSubtitleLayout == .centeredSingle
        let captionFocus = centersSingleCaption ? screenHeight / 2 : bottomFocus
        let landscapeSingleTop: CGFloat = isLandscapeB && usesSingleCaption ? 64 : 0
        let captionBottom = isLandscapeB && !centersSingleCaption ? bottomFocus + lineHeight / 2 - landscapeSingleTop : nil
        let inactiveOpacityScale = 0.9 * 0.95 * (landscape ? 0.95 : 1)
        return ZStack {
            ZStack {
                if usesSingleCaption {
                    SubtitleCaption(isVisible: showsReading, verticallyCentered: true,
                                    horizontalInsetCharacters: 1, textAlignment: .center,
                                    focusY: captionFocus - landscapeSingleTop,
                                    extraHorizontalInset: sideInset, onToggleControls: toggleControls,
                                    locatorBottomInset: landscape ? 16 : 64, reservesControls: true,
                                    usesLightInk: usesRoseBackdrop, usesSoftSubtitleGlow: true, scaledFontSize: subtitleFontSize,
                                    subtitleGlowScale: subtitleGlowScale,
                                    reservedBottom: landscape ? 16 : nil,
                                    singleTopInset: isLandscapeB ? 4 : 68,
                                    singleCaptionBottomY: captionBottom)
                        .modifier(CoverSpeedHold(allowsPageSwipe: true))
                        .id(centersSingleCaption)
                        .transition(.opacity)
                } else {
                    FullScreenSubtitles(locatorTrailingInset: usesSideColumn ? max(0, geometry.safeAreaInsets.trailing - 8) : 0,
                                        onToggleControls: toggleControls,
                                        centersReadingPosition: isStyleB,
                                        captionAlignment: isStyleB ? (centersMultiline ? .center : .left) : nil,
                                        threeSegments: isLandscapeB,
                                        fontSizeOverride: subtitleFontSize,
                                        focusY: isPortraitStyleA ? 12 : nil,
                                        topAlignedFocus: isPortraitStyleA,
                                        usesLightInk: usesRoseBackdrop, usesSoftSubtitleGlow: true,
                                        inactiveTextOpacityScale: inactiveOpacityScale,
                                        keepsReadingMaskWhileBrowsing: !isStyleB,
                                        subtitleGlowScale: subtitleGlowScale)
                        .transition(.opacity)
                }
            }
                .animation(reduceMotion ? nil : .easeInOut(duration: SubtitleReadingList.transitionDuration), value: activeSubtitleLayout)
                .opacity(showsReading ? 1 : 0).allowsHitTesting(showsReading)
                .padding(.top, usesSingleCaption ? landscapeSingleTop : readingTop)
                .padding(.bottom, isStyleB ? (usesSingleCaption ? 0 : readingTop) : (landscape ? 0 : 64))
                .padding(.leading, usesSingleCaption ? 0 : (usesSideColumn ? geometry.size.width * 0.57 : sideInset))
                // 横屏只把阅读区延伸至右侧安全区，文字仍离物理屏幕边缘16点。
                .padding(.trailing, usesSingleCaption ? 0 : (usesSideColumn ? 8 - geometry.safeAreaInsets.trailing : sideInset))
                .zIndex(isLandscapeB ? 1 : 0)
            if isLandscapeB && showsReading && !usesSingleCaption {
                HStack(spacing: 0) {
                    subtitleToggleZone(width: sideInset, height: geometry.size.height)
                    Spacer(minLength: 0)
                    subtitleToggleZone(width: sideInset, height: geometry.size.height)
                }
            }
            // 图片点击层位于字幕上方、控制下方，避免透明字幕容器挡住单击。
            if !usesSingleCaption || !showsReading {
                Button(action: toggleControls) {
                    Color.clear.contentShape(Rectangle())
                        .frame(width: usesSideColumn ? geometry.size.width * 0.57 : geometry.size.width,
                               height: usesSideColumn || !showsReading ? screenHeight : readingTop)
                }.buttonStyle(.plain)
                    .modifier(CoverSpeedHold(allowsPageSwipe: isStyleB))
                    .accessibilityLabel(subtitleControlsVisible ? "隐藏标题和播放栏" : "显示标题和播放栏")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if isPortraitB && showsReading && !usesSingleCaption {
                subtitleToggleZone(width: geometry.size.width, height: readingTop)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if isLandscapeB, let track = player.currentTrack {
                landscapeSubtitleTools(track, width: geometry.size.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
                .zIndex(2)
            } else {
                VStack {
                    Group {
                        if let track = player.currentTrack {
                            if usesSideColumn { landscapeSubtitleATools(track) }
                            else { subtitleTopBar(workID: track.workID) }
                        }
                    }
                    .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                    .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
                    Spacer(minLength: 0)
                    subtitlePlaybackRow()
                        .opacity(artworkDraft == nil && subtitleControlsVisible ? 1 : 0)
                        .allowsHitTesting(subtitleControlsVisible)
                }
                .frame(width: landscape ? geometry.size.width * 0.56 - 16 : max(0, geometry.size.width - 32))
                .frame(maxWidth: .infinity, alignment: usesSideColumn ? .leading : .center)
                .padding(.leading, usesSideColumn ? 16 : 0)
                .padding(.top, 8)
            }

        }
    }

    private func subtitleToggleZone(width: CGFloat, height: CGFloat?) -> some View {
        Button(action: toggleControls) {
            Color.clear.frame(width: width, height: height)
                .frame(maxHeight: height == nil ? .infinity : nil)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }

    private func subtitleQueueButton(sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button(action: openQueue) { subtitleGlassIcon("list.bullet", size: 44, sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight) }
            .accessibilityLabel("当前队列")
    }

    private func subtitleCoverVisibilityButton(sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button { hidesArtwork.toggle() } label: {
            subtitleGlassIcon(hidesArtwork ? "eye.slash" : "photo", size: 44, sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight)
        }
        .accessibilityLabel("隐藏封面")
        .accessibilityAddTraits(hidesArtwork ? .isSelected : [])
    }

    private func landscapeSubtitleATools(_ track: PlayingTrack) -> some View {
        HStack(spacing: 6) {
            PlayerRotationButton(windowScene: windowScene, symbolColor: coverToolbarInk, usesSubtitleGlass: true)
            HStack(spacing: 0) {
                workInformationButton(workID: track.workID, usesSubtitleGlass: true, sharedGlass: true)
                    .frame(maxWidth: subtitlePlaybackButtonHeight)
                trackPlaylistHeart(track, sharedGlass: true)
                    .frame(maxWidth: subtitlePlaybackButtonHeight)
            }
            .padding(4)
            .homeGlass(radius: 26, showsFlowers: false)
            HStack(spacing: 0) {
                subtitleCoverVisibilityButton(sharedGlass: true)
                    .frame(maxWidth: subtitlePlaybackButtonHeight)
                appearanceButton(usesSubtitleGlass: true, sharedGlass: true)
                    .frame(maxWidth: subtitlePlaybackButtonHeight)
            }
            .padding(4)
            .homeGlass(radius: 26, showsFlowers: false)
            moreMenu(matchesPlaybackHeight: true)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func landscapeSubtitleTools(_ track: PlayingTrack, width: CGFloat) -> some View {
        ZStack(alignment: .top) {
            subtitlePlaybackRow()
                .frame(width: min(520, max(0, width - 152)))
            VStack(spacing: 4) {
                if style != .call {
                    PlayerRotationButton(windowScene: windowScene, symbolColor: coverToolbarInk, usesSubtitleGlass: true)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandsLandscapeTools.toggle()
                    }
                } label: {
                    subtitleGlassIcon(expandsLandscapeTools ? "chevron.up" : "chevron.down",
                                      matchesPlaybackHeight: true)
                }
                .accessibilityLabel(expandsLandscapeTools ? "收起工具栏" : "展开工具栏")
                if expandsLandscapeTools {
                    VStack(spacing: 0) {
                        workInformationButton(workID: track.workID, usesSubtitleGlass: true, sharedGlass: true)
                        if style == .subtitlesC {
                            trackPlaylistHeart(track, sharedGlass: true)
                        }
                        subtitleCoverVisibilityButton(sharedGlass: true)
                        appearanceButton(usesSubtitleGlass: true, sharedGlass: true)
                    }
                    .frame(width: 52)
                    .homeGlass(radius: 26, showsFlowers: false)
                }
            }
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            moreMenu(matchesPlaybackHeight: true)
                .padding(.trailing, 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }

    private enum SubtitleStudySpace: Hashable { case portraitPage }

    @ViewBuilder private func subtitleStudyLayout(_ track: PlayingTrack) -> some View {
        if landscape {
            GeometryReader { geometry in
                let readingWidth = min(540, max(0, geometry.size.width - 224))
                VStack(spacing: 12) {
                    if !subtitleCTitleHidden {
                        subtitleStudyHeader(track).frame(width: readingWidth)
                    }
                    HStack(spacing: 0) {
                        subtitleToggleZone(width: max(0, (geometry.size.width - 32 - readingWidth) / 2), height: nil)
                        subtitleStudyReading().frame(width: readingWidth)
                        subtitleToggleZone(width: max(0, (geometry.size.width - 32 - readingWidth) / 2), height: nil)
                    }
                    .frame(maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 72)
                .overlay(alignment: .top) {
                    landscapeSubtitleTools(track, width: geometry.size.width)
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                }
            }
        } else {
            GeometryReader { page in
                let lineHeight = UIFont.systemFont(ofSize: subtitleFontSize, weight: .semibold).lineHeight
                VStack(spacing: 12) {
                    subtitleTopBar(workID: track.workID)
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                    if !subtitleCTitleHidden {
                        subtitleStudyHeader(track)
                    }
                    VStack(spacing: 0) {
                        GeometryReader { reading in
                            let readingTop = reading.frame(in: .named(SubtitleStudySpace.portraitPage)).minY
                            let focusY = page.size.height / 2 - lineHeight - readingTop
                            subtitleStudyReading(focusY: focusY)
                        }
                        Button(action: toggleControls) {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: 44 + lineHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(fullScreenControlsCanHide)
                        .accessibilityHidden(!fullScreenControlsCanHide)
                        .accessibilityLabel(controlsVisible ? "隐藏工具栏" : "显示工具栏")
                    }
                    subtitlePlaybackRow()
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .coordinateSpace(name: SubtitleStudySpace.portraitPage)
        }
    }

    @ViewBuilder private func subtitleStudyReading(focusY: CGFloat? = nil) -> some View {
        if showsInlineSubtitles {
            FullScreenSubtitles(onToggleControls: toggleControls,
                                captionAlignment: activeSubtitleLayout == .centeredSingle ? .center : .left,
                                fontSizeOverride: subtitleFontSize, horizontalInset: 8,
                                focusY: focusY, centersCueAtFocus: focusY != nil,
                                readingAnchorOverride: landscape ? 0.42 : nil,
                                usesLightInk: usesRoseBackdrop, usesSoftSubtitleGlow: true, inactiveTextOpacityScale: 0.85,
                                tracksBrowseFocus: true)
                .frame(maxWidth: .infinity)
        } else {
            Button(action: toggleControls) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controlsVisible ? "隐藏工具栏" : "显示工具栏")
        }
    }

    private func subtitleStudyHeader(_ track: PlayingTrack) -> some View {
        let coverSize: CGFloat = landscape ? 44 : 62
        return HStack(spacing: 12) {
            LocalArtwork(url: track.coverURL)
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Button(action: toggleControls) {
                defaultTitleText(track)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(controlsVisible ? "隐藏工具栏" : "显示工具栏")
        }
        .frame(maxWidth: .infinity)
    }

    private let trackPlaylistHeartSize: CGFloat = 44

    private func trackPlaylistHeart(_ track: PlayingTrack, inToolbar: Bool = false,
                                    toolHitWidth: CGFloat? = nil, sharedGlass: Bool = false) -> some View {
        let saved = player.currentTrackForCollection?.collectionItems.contains { $0.collection != nil } == true
        return Button {
            panel = .addToPlaylist(track.id)
        } label: {
            let symbol = saved ? "heart.fill" : "heart"
            if sharedGlass {
                subtitleGlassIcon(symbol, sharedGlass: true)
            } else if inToolbar {
                RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(playerAccent)
                    .frame(width: trackPlaylistHeartSize, height: trackPlaylistHeartSize)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("将当前音轨加入播放列表")
        .accessibilityValue(saved ? "已加入播放列表" : "未加入播放列表")
        .disabled(player.currentTrackForCollection == nil)
    }

    @ViewBuilder private func playerStyleButton(toolHitWidth: CGFloat? = nil) -> some View {
        let modes = PlayerStyle.allCases
        let next = modes[((modes.firstIndex(of: style) ?? 0) + 1) % modes.count]
        let unavailable = player.videoPlayer != nil || readingDocument != nil
        let button = Button {
            guard panel != .playerStyle else { return }
            selectLayout(next)
        } label: {
            if let toolHitWidth {
                RosterToolIcon(symbol: "photo.on.rectangle", active: true, subdued: true,
                               enlarged: true, hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            } else {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 17, weight: .medium))
                    .frame(minWidth: 44, maxWidth: style == .normal ? 44 : .infinity)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
        }
        .disabled(unavailable)
        .accessibilityLabel("切换播放器模式")
        .accessibilityValue(style.title)

        if style == .subtitlesB || style == .subtitlesC {
            button.accessibilityHint("切换到\(next.title)")
        } else {
            button
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                    guard !unavailable, style == activeStyle, !settlingMode, activeSwipe == nil else { return }
                    panel = .playerStyle
                })
                .accessibilityHint("轻点切换到\(next.title)，长按选择模式")
                .accessibilityAction(named: Text("选择播放器模式")) {
                    guard !unavailable else { return }
                    panel = .playerStyle
                }
        }
    }

    private func selectLayout(_ target: PlayerStyle) {
        guard target != style, !settlingMode, activeSwipe == nil,
              player.currentTrack != nil, player.videoPlayer == nil, readingDocument == nil else { return }
        subtitleVisibilityOverride = showSubtitles
        if reduceQueueMotion {
            player.selectPlayerStyle(target)
        } else {
            settlingMode = true
            fadingStyle = target
        }
    }

    private func fadeInStyle(_ target: PlayerStyle) {
        withAnimation(.easeInOut(duration: 0.22), completionCriteria: .logicallyComplete) {
            styleFadeOpacity = 1
        } completion: {
            withTransaction(playerPopupTransaction) {
                if player.videoPlayer == nil, player.currentTrack != nil {
                    player.selectPlayerStyle(target)
                }
                fadingStyle = nil
                styleFadeOpacity = 0
                settlingMode = false
            }
        }
    }

    private func subtitlePlaybackRow() -> some View {
        let usesFullScreenControls = style.usesSubtitleLayout || style == .call
        return HStack(spacing: 0) {
            if landscape {
                subtitleQueueButton(sharedGlass: true)
            } else {
                PlayerRotationButton(windowScene: windowScene)
                    .frame(maxWidth: .infinity)
            }
            if usesFullScreenControls {
                PlayerSleepTimerButton { panel = .sleepTimer }
                    .frame(maxWidth: .infinity)
            }
            subtitleControl("backward.end.fill", label: "上一轨", disabled: !player.canPlayPrevious) { player.playPrevious() }
            if !usesFullScreenControls {
                subtitleControl("gobackward.\(backwardSeconds)", label: "后退 \(backwardSeconds) 秒") {
                    player.seek(to: player.currentTime - Double(backwardSeconds))
                }
            }
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18)).frame(width: 36, height: 36)
                    .foregroundStyle(usesRoseBackdrop ? DaytimePlayerColors.controlInk : (coverToolbarInk != nil ? Color.white : theme.palette.surface))
                    .background(usesRoseBackdrop ? DaytimePlayerColors.playButtonFill : playerAccent, in: Circle())
                    .frame(maxWidth: .infinity).frame(height: subtitlePlaybackButtonHeight).contentShape(Rectangle())
            }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !usesFullScreenControls {
                subtitleControl("goforward.\(forwardSeconds)", label: "快进 \(forwardSeconds) 秒") {
                    player.seek(to: player.currentTime + Double(forwardSeconds))
                }
            }
            subtitleControl("forward.end.fill", label: "下一轨", disabled: !player.canPlayNext) { player.playNext() }
            if style == .subtitlesB || style == .subtitlesC {
                let mode = inlineSubtitleMode
                subtitleControl(subtitleModeSymbol(mode), label: "切换字幕") { advanceSubtitleMode(from: mode) }
                    .accessibilityValue(floatingSubtitlesEnabled ? "悬浮字幕" : style.subtitleTitle(for: mode))
            } else if usesFullScreenControls {
                subtitleControl(showSubtitles ? "captions.bubble" : "eye.slash",
                                label: showSubtitles ? "关闭字幕" : "开启字幕") { showSubtitles.toggle() }
            }
            playerStyleButton()
        }
        .font(.system(size: 17)).foregroundStyle(playerAccent).buttonStyle(.plain)
        .padding(.horizontal, 4)
        .padding(.vertical, subtitlePlaybackVerticalPadding)
        .homeGlass(radius: 26, showsFlowers: false)
    }

    private func subtitleControl(_ icon: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(maxWidth: .infinity).frame(height: subtitlePlaybackButtonHeight).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(disabled)
    }

    private func appearanceButton(toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false, sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button { appearance = theme == .day ? .night : .day } label: {
            let symbol = theme == .day ? "moon.stars" : "sun.max"
            if usesSubtitleGlass { subtitleGlassIcon(symbol, sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight) }
            else {
                RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true,
                               hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme == .day ? "切换夜间" : "切换日间")
    }

    private var playerMenuRowCount: Int {
        switch playerMenuPage {
        case .main:
            (player.videoPlayer == nil && style != .subtitlesC ? 5 : 4)
                + (!landscape && player.canEditSubtitles ? 1 : 0)
                + (style == .subtitlesC ? 1 : 0)
        case .subtitleSizes:
            PlaybackDefaultPreferences.subtitleFontSizeOptions.count + 1
        }
    }

    private func moreMenu(size: CGFloat = 52, toolHitWidth: CGFloat? = nil, usesRosterIcon: Bool = false, sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button {
            playerMenuPage = .main
            playerMenuPresentation.wrappedValue.toggle()
        } label: {
            if usesRosterIcon || style == .normal {
                RosterToolIcon(symbol: "gearshape", active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            } else {
                subtitleGlassIcon(style == .call ? "ellipsis" : "gearshape", size: size, sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight)
            }
        }.accessibilityLabel("播放器设置").accessibilityValue(style.title)
            .popover(isPresented: playerMenuPresentation, arrowEdge: .top) {
                CompactOptionPopover(rowCount: playerMenuRowCount,
                                     dividerCount: 0, width: 192) {
                    switch playerMenuPage {
                    case .subtitleSizes:
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .main }
                        ForEach(PlaybackDefaultPreferences.subtitleFontSizeOptions, id: \.self) { size in
                            CompactOptionRow(title: size == 0 ? "默认字号" : "\(size) pt",
                                             selected: size == PlaybackDefaultPreferences.normalizedSubtitleFontSize(savedSubtitleFontSize)) {
                                savedSubtitleFontSize = size
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                    case .main:
                        if player.videoPlayer == nil && style != .subtitlesC { artworkEditingOption }
                        if !landscape && player.canEditSubtitles {
                            CompactOptionRow(title: "字幕修改", symbol: "pencil") {
                                guard let edit = player.beginSubtitleEdit() else { return }
                                panelAfterMenu = .editSubtitle(edit)
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                        visibilityOption
                        if style == .subtitlesC {
                            CompactOptionRow(title: "隐藏标题", symbol: "eye.slash", selected: subtitleCTitleHidden) {
                                subtitleCTitleHidden.toggle()
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                        floatingSubtitleOption
                        CompactOptionRow(title: "倍速设置", symbol: "speedometer") {
                            panelAfterMenu = .speed
                            playerMenuPresentation.wrappedValue = false
                        }
                        CompactOptionRow(title: "字幕字号", symbol: "textformat.size") { playerMenuPage = .subtitleSizes }
                    }
                }
                .preferredColorScheme(theme.colorScheme)
                .onDisappear {
                    if let pendingPanel = panelAfterMenu {
                        panelAfterMenu = nil
                        Task { @MainActor in
                            guard panel == nil else { return }
                            withAnimation(.easeInOut(duration: 0.18)) { panel = pendingPanel }
                        }
                    }
                    if let pending = pendingFloatingSubtitles {
                        pendingFloatingSubtitles = nil
                        if pending != floatingSubtitlesEnabled { showFloatingSubtitles() }
                    }
                }
            }
    }

    private func resetStyleControls() {
        showingPlayerMenu = false
        expandsLandscapeTools = false
        cancelArtworkEditing()
        faceTimeControlsVisible = true
        normalControlsVisible = true
        subtitleControlsVisible = true
    }

    private var showsInlineSubtitles: Bool { showSubtitles && !floatingSubtitlesEnabled }

    @ViewBuilder private var visibilityOption: some View {
        if style == .call {
            CompactOptionRow(title: landscape ? "通话键可隐藏" : "题头可隐藏", symbol: "eye.slash",
                             selected: landscape ? faceTimeButtonsFollowControls : faceTimeHeaderFollowsControls) {
                if landscape { faceTimeButtonsFollowControls.toggle() }
                else { faceTimeHeaderFollowsControls.toggle() }
                playerMenuPresentation.wrappedValue = false
            }
        } else if style == .normal {
            CompactOptionRow(title: "标题可隐藏", symbol: "eye.slash", selected: defaultTitleFollowsControls) {
                defaultTitleFollowsControls.toggle()
                playerMenuPresentation.wrappedValue = false
            }
        } else {
            CompactOptionRow(title: "工具栏可隐藏", symbol: "eye.slash", selected: fullScreenControlsCanHide) {
                fullScreenControlsCanHide.toggle()
                if !fullScreenControlsCanHide { subtitleControlsVisible = true }
                playerMenuPresentation.wrappedValue = false
            }
        }
    }

    private var artworkEditingOption: some View {
        CompactOptionRow(title: "调整封面", symbol: "crop.rotate", action: beginArtworkEditing)
            .disabled(selectedArtworkURL == nil)
    }

    private var floatingSubtitleOption: some View {
        CompactOptionRow(title: "悬浮字幕", symbol: "pip", selected: floatingSubtitlesEnabled) {
            pendingFloatingSubtitles = !floatingSubtitlesEnabled
            playerMenuPresentation.wrappedValue = false
        }
    }

    private func openQueue() {
        guard !queueMounted, !settlingMode, activeSwipe == nil else { return }
        if landscape || reduceQueueMotion { finishQueuePresentation(open: true) }
        else {
            queueOpensOnAppear = true
            queueMounted = true
        }
    }

    private func closeQueue() {
        if landscape { finishQueuePresentation(open: false) }
        else { settleQueue(open: false) }
    }

    private func settleQueue(open: Bool, velocity: CGFloat? = nil) {
        let target: CGFloat = open ? 1 : 0
        guard !reduceQueueMotion, queueMounted, queuePosition.progress != target else {
            finishQueuePresentation(open: open)
            return
        }
        settlingQueue = true
        withAnimation(pageSlide(remaining: target - queuePosition.progress, velocity: velocity),
                      completionCriteria: .removed) {
            queuePosition.progress = target
        } completion: {
            guard settlingQueue, queuePosition.progress == target else { return }
            finishQueuePresentation(open: open)
        }
    }

    private func pageSlide(remaining: CGFloat, velocity: CGFloat?) -> Animation {
        let duration = 0.28 + 0.18 * Double(abs(remaining))
        // 延续松手时朝目标的速度，接近终点时逐渐减速。
        let firstControlY = velocity.map {
            min(0.55, max(0, 0.30 * Double($0) * duration / Double(remaining)))
        } ?? 0.18
        return .timingCurve(0.30, firstControlY, 0.52, 1, duration: duration)
    }

    private func finishQueuePresentation(open: Bool) {
        showingQueue = open
        queueMounted = open
        queuePosition.progress = open ? 1 : 0
        settlingQueue = false
    }

    private func workFilesButton(toolHitWidth: CGFloat? = nil) -> some View {
        Button {
            if let id = player.currentTrack?.id { workPanel = .files(id, showsDocuments: false) }
        } label: {
            if style == .normal && landscape {
                RosterToolIcon(symbol: "folder", active: true, subdued: true,
                               enlarged: toolHitWidth != nil, hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            } else {
                Image(systemName: "folder").frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }.accessibilityLabel("作品文件").accessibilityHint("选择字幕或打开文档")
    }

    @ViewBuilder private func subtitleTopBar(workID: UUID) -> some View {
        if landscape {
            HStack(spacing: 4) {
                closeButton
                workInformationButton(workID: workID, usesSubtitleGlass: true)
                Spacer(minLength: 0)
                appearanceButton(usesSubtitleGlass: true)
                moreMenu()
            }
            .buttonStyle(.plain)
        } else {
            portraitTopBar(workID: workID)
        }
    }

    private func portraitTopBar(workID: UUID) -> some View {
        let hitWidth = AppLayout.browserToolHitSize
        return HStack(spacing: 4) {
            Button(action: closePlayer) {
                RosterToolIcon(symbol: "chevron.down", active: true, subdued: true, enlarged: true, hitWidth: hitWidth,
                               symbolColor: coverToolbarInk ?? (usesRoseBackdrop ? DaytimePlayerColors.primary : nil), outlineColor: playerToolOutline)
            }.accessibilityLabel("收起播放器")
            workInformationButton(workID: workID, toolHitWidth: hitWidth)
            if let track = player.currentTrack {
                trackPlaylistHeart(track, inToolbar: true, toolHitWidth: hitWidth)
            }
            Spacer(minLength: 0)
            Button { hidesArtwork.toggle() } label: {
                RosterToolIcon(symbol: hidesArtwork ? "eye.slash" : "photo", active: true,
                               subdued: true, enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
            .accessibilityLabel("隐藏封面")
            .accessibilityAddTraits(hidesArtwork ? .isSelected : [])
            appearanceButton(toolHitWidth: hitWidth)
            moreMenu(toolHitWidth: hitWidth, usesRosterIcon: true)
        }
        .buttonStyle(.plain)
        .offset(y: (AppLayout.interactionHeight - AppLayout.browserToolHitSize) / 2 - 8)
    }

    private func workInformationButton(workID: UUID, toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false, sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button {
            workPanel = .information(workID)
        } label: {
            if usesSubtitleGlass { subtitleGlassIcon("book", sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight) }
            else {
                RosterToolIcon(symbol: "book", active: true, subdued: true, enlarged: true,
                               hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
        }
        .accessibilityLabel("打开正在播放的作品资料")
    }

    private func defaultTitle(_ track: PlayingTrack) -> some View {
        defaultTitleText(track)
            .padding(.trailing, landscape ? trackPlaylistHeartSize + 12 : 0)
            .frame(maxWidth: .infinity, maxHeight: landscape ? .infinity : nil, alignment: .leading)
            .overlay(alignment: .trailing) { if landscape { trackPlaylistHeart(track) } }
            .opacity(showsDefaultTitle ? 1 : 0).allowsHitTesting(showsDefaultTitle).accessibilityHidden(!showsDefaultTitle)
    }

    private func defaultTitleText(_ track: PlayingTrack) -> some View {
        VStack(alignment: .leading, spacing: landscape ? 1 : 4) {
            Text(track.title)
                .font(.system(size: defaultTrackTitleFontSize, weight: .bold))
                .foregroundStyle(coverToolbarInk != nil ? DaytimePlayerColors.coverPrimaryInk : (usesRoseBackdrop ? DaytimePlayerColors.primary : theme.palette.accent))
                .shadow(color: usesRoseBackdrop ? DaytimePlayerColors.glow.opacity(0.24) : .clear, radius: 4)
            if let workTitle = defaultPlayerWorkTitle(track) {
                PlayerWorkTitle(text: workTitle,
                                color: (coverToolbarInk != nil ? DaytimePlayerColors.coverSecondaryInk : (usesRoseBackdrop ? DaytimePlayerColors.secondary : theme.palette.secondaryText)),
                                pointSize: 15, weight: .regular, scrollSpeed: 20, scrollPause: 10)
            }
        }
        .lineLimit(1)
    }

    private func defaultPlayerWorkTitle(_ track: PlayingTrack) -> String? {
        if hideWorkNames { return player.isBuffering ? "缓冲中" : nil }
        let title = player.presentedWorkTitle(for: track, showCode: showWorkCodes)
        return title + (player.isBuffering ? " · 缓冲中" : "")
    }

    private func normalPortraitLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let topInset: CGFloat = 8
        let artworkHeight = max(0, geometry.size.height - 388)
        let artworkWidth = min(max(0, geometry.size.width - 48), 396, artworkHeight * 4 / 3)
        return VStack(spacing: 8) {
            portraitTopBar(workID: track.workID)
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            if let readingDocument {
                documentReader(readingDocument, trackID: track.id)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    defaultTitle(track)
                    defaultArtwork(width: artworkWidth)
                }
                .frame(width: artworkWidth)
                .padding(.top, 8)
                // 字幕只在预留区内排版，切换模式不重新分配封面的位置和尺寸。
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        defaultSubtitleRegion
                            .padding(.top, -19)
                            .opacity(artworkDraft == nil ? 1 : 0)
                    }
            }
            tools.opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            PlaybackControls(thinProgress: true, reservesPortraitCorners: true, usesLightInk: usesRoseBackdrop,
                             accentOverride: coverToolbarInk, onScrubbing: { scrubbingPlayerProgress = $0 })
                .overlay(alignment: .bottom) {
                    HStack(spacing: 0) {
                        PlayerRotationButton(windowScene: windowScene)
                            .font(.system(size: 17, weight: .medium))
                        Spacer(minLength: 0)
                        playerStyleButton()
                    }
                    .frame(height: 56)
                    .foregroundStyle(playerAccent)
                    .buttonStyle(.plain)
                }
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
        }
        .padding(.horizontal, 16)
        .padding(.top, topInset)
    }

    private func normalLandscapeLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let columnWidth = max(0, (geometry.size.width - 48) / 2)
        let contentHeight = max(0, geometry.size.height - 16)
        let rowHeight = AppLayout.browserToolHitSize
        let rowSpacing: CGFloat = 8
        let contentInset: CGFloat = 16
        let minimumToolbarWidth = 6 * AppLayout.browserToolDiameter
        let availableWidth = min(columnWidth, max(columnWidth - 2 * contentInset, minimumToolbarWidth))
        let coverHeight = max(0, contentHeight - 2 * (rowHeight + rowSpacing))
        let coverWidth = min(availableWidth, coverHeight * 4 / 3)
        let toolbarWidth = max(coverWidth, min(availableWidth, minimumToolbarWidth))
        return HStack(spacing: 16) {
            VStack(spacing: rowSpacing) {
                defaultTitle(track)
                    .frame(width: coverWidth, height: rowHeight)
                defaultArtwork(width: coverWidth)
                    .frame(height: coverHeight)
                PlaybackControls(progressOnly: true, compactProgress: true, usesLightInk: usesRoseBackdrop,
                                 accentOverride: coverToolbarInk, onScrubbing: { scrubbingPlayerProgress = $0 })
                    .frame(width: coverWidth, height: rowHeight)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            }
                .frame(width: columnWidth, height: contentHeight, alignment: .top)
            VStack(spacing: rowSpacing) {
                landscapeTopBar(workID: track.workID, width: toolbarWidth)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
                if let readingDocument {
                    documentReader(readingDocument, trackID: track.id)
                } else {
                    defaultSubtitleRegion.opacity(artworkDraft == nil ? 1 : 0)
                }
                landscapePlaybackControls(width: toolbarWidth)
                    .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            }
            .frame(width: columnWidth, height: contentHeight)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func documentReader(_ url: URL, trackID: UUID) -> some View {
        PlayerDocumentReader(url: url) {
            workPanel = .files(trackID, showsDocuments: true)
        } close: {
            readingDocument = nil
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var defaultSubtitleRegion: some View {
        let multiline = showsInlineSubtitles && usesMultilineSubtitles
        let topInset: CGFloat = landscape ? 0 : 4
        return ZStack(alignment: .top) {
            if multiline {
                FullScreenSubtitles(onToggleControls: toggleControls, inline: true,
                                    inlineFocusY: landscape ? nil : 12,
                                    fontSizeOverride: subtitleFontSize,
                                    topAlignedFocus: !landscape,
                                    usesDefaultPlayerStyling: true, usesLightInk: usesRoseBackdrop)
                    .padding(.top, topInset)
                    .transition(.opacity)
                    .zIndex(1)
            } else {
                SubtitleCaption(isVisible: showsInlineSubtitles, verticallyCentered: landscape,
                                onToggleControls: toggleControls, locatorBelowCaption: true,
                                usesDefaultPlayerStyling: true, usesLightInk: usesRoseBackdrop,
                                scaledFontSize: subtitleFontSize)
                    .padding(.top, topInset)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: SubtitleReadingList.transitionDuration), value: multiline)
    }

    private func landscapeToolMetrics(width: CGFloat) -> (spacing: CGFloat, hitWidth: CGFloat) {
        let spacing = min(8, max(0, (width - 7 * AppLayout.interactionHeight) / 6))
        return (spacing, (width - 6 * spacing) / 7)
    }

    private func landscapeTopBar(workID: UUID, width: CGFloat) -> some View {
        let (spacing, hitWidth) = landscapeToolMetrics(width: width)
        return HStack(spacing: spacing) {
            PlayerRotationButton(windowScene: windowScene, outlined: true, toolHitWidth: hitWidth,
                                 symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            Button { hidesArtwork.toggle() } label: {
                RosterToolIcon(symbol: hidesArtwork ? "eye.slash" : "photo", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
            .accessibilityLabel("隐藏封面")
            .accessibilityAddTraits(hidesArtwork ? .isSelected : [])
            appearanceButton(toolHitWidth: hitWidth)
            workInformationButton(workID: workID, toolHitWidth: hitWidth)
            Button(action: openQueue) {
                RosterToolIcon(symbol: "list.bullet", active: true, subdued: true, enlarged: true,
                               hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
            .accessibilityLabel("当前队列")
            moreMenu(toolHitWidth: hitWidth)
        }
        .buttonStyle(.plain)
        .frame(width: width, height: AppLayout.browserToolHitSize, alignment: .trailing)
    }

    private func landscapePlaybackControls(width: CGFloat) -> some View {
        let (spacing, hitWidth) = landscapeToolMetrics(width: width)
        return HStack(spacing: spacing) {
            Button { player.togglePlayback() } label: {
                RosterToolIcon(symbol: player.isPlaying ? "pause.fill" : "play.fill",
                               active: true, subdued: true, enlarged: true, hitWidth: hitWidth,
                               filled: true, symbolColor: coverToolbarInk == nil ? playerSymbolColor : nil,
                               outlineColor: playerToolOutline, fillColor: coverToolbarInk)
            }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            Button { player.playPrevious() } label: {
                RosterToolIcon(symbol: "backward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }.accessibilityLabel("上一轨").disabled(!player.canPlayPrevious)
            Button { player.playNext() } label: {
                RosterToolIcon(symbol: "forward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }.accessibilityLabel("下一轨").disabled(!player.canPlayNext)
            PlayerSleepTimerButton(toolHitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline) { panel = .sleepTimer }
            defaultSubtitleButton(toolHitWidth: hitWidth)
            workFilesButton(toolHitWidth: hitWidth)
            playerStyleButton(toolHitWidth: hitWidth)
        }
        .buttonStyle(.plain)
        .frame(width: width)
        .frame(height: AppLayout.browserToolHitSize)
    }

    @ViewBuilder private func defaultArtwork(width: CGFloat) -> some View {
        if let video = player.videoPlayer {
            ZStack(alignment: .bottomTrailing) {
                if !showsFullScreenVideo {
                    VideoSurface(player: video)
                        .allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle())
                    .modifier(CoverSpeedHold(onTap: toggleControls))
                Button {
                    showsVideoControls = true
                    showsFullScreenVideo = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("全屏播放视频")
                .padding(6)
            }
            .frame(width: width, height: width * 3 / 4)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            defaultCoverArtwork(width: width)
        }
    }

    private func fullScreenVideo(_ video: AVPlayer) -> some View {
        ZStack {
            PlayerBackdrop(style: .normal, landscape: landscape, coverColors: coverColors)
            VideoSurface(player: video).ignoresSafeArea().allowsHitTesting(false)
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsVideoControls.toggle() }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .ignoresSafeArea()
            .accessibilityLabel(showsVideoControls ? "隐藏视频控制" : "显示视频控制")
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showsFullScreenVideo = false
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .accessibilityLabel("退出视频全屏")
                }
                Spacer()
                VStack(spacing: 6) {
                    if showsInlineSubtitles, !player.subtitles.cues.isEmpty {
                        defaultSubtitleRegion.frame(height: usesMultilineSubtitles ? 100 : 54)
                    }
                    PlaybackControls(compact: true)
                }
                .padding(12)
                .frame(maxWidth: 450)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                .environment(\.appTheme, .night)
            }
            .padding(12)
            .opacity(showsVideoControls ? 1 : 0)
            .allowsHitTesting(showsVideoControls)
            .accessibilityHidden(!showsVideoControls)
        }
    }

    private func defaultCoverArtwork(width: CGFloat) -> some View {
        let placement = artworkDraft ?? savedArtworkPlacement
        return LocalArtwork(url: selectedArtworkURL, placement: placement == placement.defaultComposition ? nil : placement,
                            hidesPlaceholderWhileLoading: true, fallbackURLs: artworkFallbackURLs)
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                .init(color: .white, location: 0.75), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom))
            .contentShape(Rectangle())
            .modifier(CoverSpeedHold(onTap: toggleControls))
            .overlay(alignment: .top) {
                if player.isHoldingTemporaryDoubleSpeed && artworkDraft == nil && style == activeStyle {
                    CoverSpeedBadge().padding(.top, 10)
                }
            }
            .accessibilityLabel(controlsVisible ? "作品封面，隐藏播放控制" : "作品封面，显示播放控制")
            .accessibilityHint("长按临时二倍速")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggleControls() }
            .frame(width: width, height: width * 3 / 4)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { defaultArtworkSize = $0 }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            PlayerSleepTimerButton { panel = .sleepTimer }
            Spacer(minLength: 0)
            defaultSubtitleButton()
            Spacer(minLength: 0)
            workFilesButton()
            Spacer(minLength: 0)
        }
        .foregroundStyle(playerAccent)
        .buttonStyle(.plain)
    }

    private func defaultSubtitleButton(toolHitWidth: CGFloat? = nil) -> some View {
        let mode = inlineSubtitleMode
        let symbol = subtitleModeSymbol(mode)
        return Button {
            advanceSubtitleMode(from: mode)
        } label: {
            if let toolHitWidth {
                RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("切换字幕")
        .accessibilityValue(floatingSubtitlesEnabled ? "悬浮字幕" : mode.title)
    }

    private var inlineSubtitleMode: PlaybackSubtitlePreference {
        showsInlineSubtitles ? activeSubtitleLayout : .off
    }

    private func subtitleModeSymbol(_ mode: PlaybackSubtitlePreference) -> String {
        if floatingSubtitlesEnabled { return "pip" }
        switch mode {
        case .single: return "captions.bubble"
        case .centeredSingle, .centeredMultiple: return "text.aligncenter"
        case .multiple: return "text.alignleft"
        default: return "eye.slash"
        }
    }

    private func advanceSubtitleMode(from mode: PlaybackSubtitlePreference) {
        let options = style.subtitleOptions.filter { !landscape || $0 != .centeredMultiple }
        guard let index = options.firstIndex(of: mode) else { return }
        let next = options[(index + 1) % options.count]
        showSubtitles = next != .off
        if next != .off { subtitleLayoutOverrides[style] = next }
        if floatingSubtitlesEnabled { showFloatingSubtitles() }
    }

    private var playbackSpeedPanel: some View {
        PlayerOptionsSheet(title: "播放速度") {
            HStack(spacing: 8) {
                ForEach(PlaybackStore.supportedRates, id: \.self) { rate in
                    PlayerOptionTile(title: "\(rate.formatted())×", selected: rate == player.playbackRate) {
                        player.setPlaybackRate(rate)
                        panel = nil
                    }
                }
            }
        }
    }

    private var playerStylePanel: some View {
        PlayerOptionsSheet(title: "切换播放器模式") {
            HStack(spacing: 8) {
                ForEach(PlayerStyle.allCases) { mode in
                    let lines = styleTileLines(mode)
                    PlayerOptionTile(title: lines.0, detail: lines.1,
                                     selected: mode == activeStyle, usesUniformText: true) {
                        panel = nil
                        selectLayout(mode)
                    }
                    .accessibilityLabel(mode.title)
                }
            }
        }
    }

    private func styleTileLines(_ mode: PlayerStyle) -> (String, String) {
        switch mode {
        case .normal: ("默认", "样式")
        case .subtitles: ("全屏", "字幕a")
        case .subtitlesB: ("全屏", "字幕b")
        case .subtitlesC: ("全屏", "字幕c")
        case .call: ("Face", "time")
        }
    }

    private var sleepTimerPanel: some View {
        let hasTimer = player.sleepTimerRemaining != nil || player.stopsAtTrackEnd
        return PlayerOptionsSheet(title: "睡眠倒计时", additionalRows: hasTimer ? 1 : 0, showsStatus: hasTimer) {
            HStack(spacing: 8) {
                ForEach(PlaybackStore.sleepTimerMinutes, id: \.self) { minutes in
                    PlayerOptionTile(title: "\(minutes)", detail: "分钟") {
                        player.setSleepTimer(seconds: Double(minutes * 60))
                        panel = nil
                    }
                }
                PlayerOptionTile(title: "曲末", detail: "停止", selected: player.stopsAtTrackEnd) {
                    player.stopAfterCurrentTrack()
                    panel = nil
                }
            }
            if hasTimer {
                CompactOptionRow(title: "取消定时停止", symbol: "xmark.circle") {
                    player.cancelSleepTimer()
                    panel = nil
                }
                .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: 8))
                Text(SleepTimerIndicator.status(for: player))
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
            }
        }
    }

    private func callLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        ZStack {
            if landscape {
                faceTimeLandscapeLayout(track, geometry: geometry)
            } else {
                faceTimePortraitLayout(track, geometry: geometry)
            }
        }
    }

    private func faceTimeLandscapeLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let panelWidth = min(geometry.size.width - 32, geometry.size.width * 0.86)
        let captionWidth = max(180, panelWidth - 144)
        let showCallButtons = artworkDraft == nil && (faceTimeControlsVisible || !faceTimeButtonsFollowControls)
        return ZStack {
            Button { faceTimeControlsVisible.toggle() } label: {
                Color.clear.contentShape(Rectangle())
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }.buttonStyle(.plain).modifier(CoverSpeedHold())
                .accessibilityLabel(faceTimeControlsVisible ? "隐藏播放栏" : "显示播放栏")
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 12) {
                    PlayerRotationButton(windowScene: windowScene, circular: true)
                        .opacity(showCallButtons ? 1 : 0)
                        .allowsHitTesting(showCallButtons)
                    if showSubtitles {
                        faceTimeCaption(height: max(74, faceTimeSubtitleLineHeight * 2 + 24))
                            .frame(maxWidth: captionWidth)
                    } else {
                        Spacer(minLength: 0).frame(maxWidth: captionWidth)
                            .overlay(alignment: .top) { faceTimeSpeedBadge }
                    }
                    faceTimeCallButton(ending: false)
                        .opacity(showCallButtons ? 1 : 0)
                        .allowsHitTesting(showCallButtons)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
                .opacity(artworkDraft == nil ? 1 : 0)
            }.frame(width: panelWidth)
                .frame(maxWidth: .infinity)
                .padding(.top, 8).padding(.bottom, 8)
        }
        .overlay(alignment: .top) {
            landscapeSubtitleTools(track, width: geometry.size.width)
                .opacity(faceTimeControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(faceTimeControlsVisible && artworkDraft == nil)
                .accessibilityHidden(!faceTimeControlsVisible || artworkDraft != nil)
        }
    }

    private func faceTimeCallButton(ending: Bool) -> some View {
        Button {
            if ending {
                closePlayer()
            } else { player.togglePlayback() }
        } label: {
            Image(systemName: ending ? "phone.down.fill" : "phone.fill")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(ending ? Color.red : Color.green, in: Circle())

        }.buttonStyle(.plain)
            .accessibilityLabel(ending ? "拒接，退出播放器" : (player.isPlaying ? "接通，暂停" : "接通，播放"))
    }

    private var faceTimeName: String? {
        if (artworkDraft ?? savedArtworkPlacement).selectedSource == .character,
           let character = selectedArtworkCharacter { return character.name }
        guard let id = player.currentTrack?.id,
              let work = player.queue.first(where: { $0.id == id })?.track.work else { return nil }
        return artworkCharacters.first?.name ?? (hideWorkNames ? nil : work.presentedTitle(showCode: showWorkCodes))
    }

    private func faceTimePortraitLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let circleSize = min(52, max(36, (geometry.size.width - 32) / 5 - 8))
        let showHeader = artworkDraft == nil && (faceTimeControlsVisible || !faceTimeHeaderFollowsControls)
        return ZStack {
            // 上半屏接收长按提速，下半屏的空白区仍可轻点显示或隐藏控件。
            VStack(spacing: 0) {
                Button { faceTimeControlsVisible.toggle() } label: {
                    Color.clear.contentShape(Rectangle())
                        .frame(width: geometry.size.width, height: geometry.size.height / 2)
                }
                .modifier(CoverSpeedHold())
                .accessibilityLabel(faceTimeControlsVisible ? "隐藏进度和播放栏" : "显示进度和播放栏")
                .accessibilityHint("长按临时二倍速")
                Button { faceTimeControlsVisible.toggle() } label: {
                    Color.clear.contentShape(Rectangle())
                        .frame(width: geometry.size.width, height: geometry.size.height / 2)
                }
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Group {
                        if let initials = faceTimeName {
                            Text(String(initials.prefix(2))).font(.system(size: 22, weight: .semibold))
                        } else {
                            Image(systemName: "heart.fill").font(.system(size: 22))
                        }
                    }.foregroundStyle(theme.palette.surface)
                        .frame(width: circleSize, height: circleSize)
                        .background(coverToolbarInk ?? theme.palette.accent, in: Circle()).allowsHitTesting(false)
                    Button { workPanel = .information(track.workID) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(faceTimeName ?? "心动").workNamePrivacy(applies: faceTimeName == nil).font(.title3.weight(.semibold))
                            Label("FaceTime 视频", systemImage: "video.fill").font(.subheadline)
                        }
                        .foregroundStyle(usesRoseBackdrop ? DaytimePlayerColors.primary : .white)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开作品资料")
                    Spacer(minLength: 4)
                    moreMenu(size: 32)
                }
                .frame(height: 52).padding(.bottom, 4)
                .opacity(showHeader ? 1 : 0).allowsHitTesting(showHeader)
                HStack(alignment: .top, spacing: 0) {
                    faceTimeDecoration(player.isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.3.fill",
                                       title: "扬声器", size: circleSize, whiteBackground: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("设备扬声器静音保护")
                        .accessibilityValue(player.isSpeakerMuted ? "扬声器已静音" : (protectsDeviceSpeaker ? "已开启" : "已关闭"))
                        .allowsHitTesting(false)
                    Spacer(minLength: 0)
                    faceTimeDecoration("video.fill", title: "相机", size: circleSize)
                        .accessibilityHidden(true).allowsHitTesting(false)
                    Spacer(minLength: 0)
                    Button { appearance = theme == .day ? .night : .day } label: {
                        faceTimeDecoration(theme == .night ? "mic.slash.fill" : "mic.fill",
                                           title: theme == .night ? "静音" : "麦克风",
                                           size: circleSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme == .day ? "切换夜间" : "切换日间")
                    Spacer(minLength: 0)
                    faceTimeDecoration("rectangle.inset.filled.and.person.filled", title: "共享", size: circleSize)
                        .accessibilityHidden(true).allowsHitTesting(false)
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Button {
                            closePlayer()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: circleSize * 0.42, weight: .medium))
                                .foregroundStyle(.white).frame(width: circleSize, height: circleSize)
                                .background(Color.red, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("结束，退出播放器")
                        Text("结束").font(.caption).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    }.frame(width: circleSize)
                }
                .opacity(showHeader ? 1 : 0).allowsHitTesting(showHeader)
                Spacer(minLength: 12)
                if showSubtitles {
                    faceTimeCaption(height: max(min(120, max(98, geometry.size.height * 0.15)), faceTimeSubtitleLineHeight * 3 + 20))
                        .padding(.bottom, 72)
                        .opacity(artworkDraft == nil ? 1 : 0)
                }
                subtitlePlaybackRow()
                    .opacity(faceTimeControlsVisible && artworkDraft == nil ? 1 : 0)
                    .allowsHitTesting(faceTimeControlsVisible && artworkDraft == nil)
                    .overlay(alignment: .top) {
                        if !showSubtitles { faceTimeSpeedBadge }
                    }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 0)
        }
    }

    private var faceTimeSubtitleLineHeight: CGFloat {
        ceil(UIFont.systemFont(ofSize: subtitleFontSize, weight: .medium).lineHeight)
    }

    private func faceTimeCaption(height: CGFloat) -> some View {
        SubtitleCaption(isVisible: true, verticallyCentered: true,
                        extraHorizontalInset: 24, onToggleControls: toggleControls,
                        usesLightInk: usesRoseBackdrop, usesSoftSubtitleGlow: true, scaledFontSize: subtitleFontSize,
                        subtitleGlowScale: subtitleGlowScale, singleCaptionPadding: 10)
            .frame(height: height)
            .padding(.vertical, 4)
            .background { Color.clear.homeGlass(radius: 24, showsFlowers: false).opacity(0.78) }
            .overlay(alignment: .top) { faceTimeSpeedBadge }
    }

    @ViewBuilder private var faceTimeSpeedBadge: some View {
        if style == activeStyle && artworkDraft == nil && player.isHoldingTemporaryDoubleSpeed {
            CoverSpeedBadge()
                .fixedSize()
                .visualEffect { badge, geometry in
                    badge.offset(y: -geometry.size.height - 8)
                }
        }
    }

    private func faceTimeDecoration(_ icon: String, title: String, size: CGFloat, whiteBackground: Bool = false) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: size * 0.40))
                .foregroundStyle(whiteBackground ? Color.black : (coverToolbarInk ?? theme.palette.accent))
                .frame(width: size, height: size)
                .background { if whiteBackground { Circle().fill(.white) } }
                .background { if !whiteBackground { Color.clear.homeGlass(radius: size / 2, showsFlowers: false) } }
            Text(title).font(.caption).foregroundStyle(usesRoseBackdrop ? DaytimePlayerColors.primary : .white)
                .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
        }.frame(width: size)
    }

}

/// 只识别横向分页，纵向第一笔直接交给字幕与队列的原生滚动视图。
@available(iOS 18, *)
private struct HorizontalPlayerPan: UIGestureRecognizerRepresentable {
    let accepts: (CGPoint) -> Bool
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let cancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(accepts: accepts) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.accepts = accepts
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let x = recognizer.translation(in: recognizer.view?.window).x
        switch recognizer.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, recognizer.velocity(in: recognizer.view?.window).x)
        case .cancelled: cancelled()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var accepts: (CGPoint) -> Bool

        init(accepts: @escaping (CGPoint) -> Bool) { self.accepts = accepts }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let motion = pan.velocity(in: pan.view?.window)
            return accepts(motion)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer.name == "playerCoverSpeedHold"
        }
    }
}

enum DaytimePlayerColors {
    static let primary = Color(red: 250 / 255, green: 241 / 255, blue: 246 / 255)
    static let icon = Color(red: 252 / 255, green: 232 / 255, blue: 242 / 255)
    static let coverToolbarInk = Color(white: 64 / 255)
    static let coverPrimaryInk = Color(white: 48 / 255)
    static let coverSecondaryInk = Color(white: 101 / 255)
    static let coverToolOutline = Color(white: 0.40).opacity(0.40)
    static let coverToolFill = Color.white.opacity(0.58)
    static let secondary = Color(red: 241 / 255, green: 218 / 255, blue: 229 / 255)
    static let glow = Color(red: 246 / 255, green: 187 / 255, blue: 218 / 255)
    static let controlInk = Color(red: 103 / 255, green: 65 / 255, blue: 83 / 255)
    static let controlFill = Color(red: 126 / 255, green: 80 / 255, blue: 99 / 255).opacity(0.72)
    static var playButtonFill: Color { icon.opacity(0.94) }
    static var toolOutline: Color { icon.opacity(0.50) }

    // 沿参考图两侧留白取色，保留封面高度附近的提亮及下半屏的缓降。
    private static let daytimeRoseStops: [Gradient.Stop] = [
        .init(color: Color(red: 149 / 255, green: 103 / 255, blue: 122 / 255), location: 0),
        .init(color: Color(red: 165 / 255, green: 136 / 255, blue: 148 / 255), location: 0.26),
        .init(color: Color(red: 158 / 255, green: 125 / 255, blue: 141 / 255), location: 0.36),
        .init(color: Color(red: 142 / 255, green: 101 / 255, blue: 120 / 255), location: 0.50),
        .init(color: Color(red: 129 / 255, green: 83 / 255, blue: 103 / 255), location: 0.60),
        .init(color: Color(red: 126 / 255, green: 80 / 255, blue: 99 / 255), location: 1)
    ]

    private static let landscapeRoseStops: [Gradient.Stop] = [
        .init(color: Color(red: 149 / 255, green: 107 / 255, blue: 126 / 255), location: 0),
        .init(color: Color(red: 160 / 255, green: 129 / 255, blue: 146 / 255), location: 0.29),
        .init(color: Color(red: 149 / 255, green: 113 / 255, blue: 133 / 255), location: 0.49),
        .init(color: Color(red: 136 / 255, green: 94 / 255, blue: 116 / 255), location: 0.69),
        .init(color: Color(red: 128 / 255, green: 84 / 255, blue: 105 / 255), location: 0.87),
        .init(color: Color(red: 123 / 255, green: 78 / 255, blue: 99 / 255), location: 1)
    ]

    static func background(landscape: Bool) -> LinearGradient {
        LinearGradient(stops: landscape ? landscapeRoseStops : daytimeRoseStops,
                       startPoint: .top, endPoint: .bottom)
    }
}

private struct PlayerPickColorField: View {
    let samples: [Color]
    @Environment(\.appTheme) private var theme

    private var colors: [Color] {
        let day = theme == .day
        let base = day ? theme.palette.surface : theme.palette.backgroundTop
        var baseRed: CGFloat = 0, baseGreen: CGFloat = 0, baseBlue: CGFloat = 0
        UIColor(base).getRed(&baseRed, green: &baseGreen, blue: &baseBlue, alpha: nil)
        return samples.enumerated().map { index, sample in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor(sample).getRed(&red, green: &green, blue: &blue, alpha: nil)
            let softness: CGFloat = day ? [0.35, 0.53, 0.72][index / 3] : [0.58, 0.68, 0.76][index / 3]
            return Color(red: Double(red * (1 - softness) + baseRed * softness),
                         green: Double(green * (1 - softness) + baseGreen * softness),
                         blue: Double(blue * (1 - softness) + baseBlue * softness))
        }
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                MeshGradient(width: 3, height: 3, points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.5, 0.5], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1]
                ], colors: colors)
            } else {
                LinearGradient(colors: Array(colors[3..<6]), startPoint: .leading, endPoint: .trailing)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PlayerBackdrop: View {
    let style: PlayerStyle
    var landscape = false
    var coverColors: [Color] = []
    @Environment(\.appTheme) private var theme

    var body: some View {
        if coverColors.count == 9 {
            PlayerPickColorField(samples: coverColors)
        } else if theme == .day {
            DaytimePlayerColors.background(landscape: landscape)
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        } else {
            HomeAtmosphere()
                .overlay {
                    if style == .normal || style == .subtitlesC {
                        let lavender = Color(red: 188 / 255, green: 171 / 255, blue: 211 / 255)
                        LinearGradient(stops: [
                            .init(color: lavender.opacity(0.03), location: 0),
                            .init(color: lavender.opacity(0.16), location: 0.26),
                            .init(color: lavender.opacity(0.09), location: 0.42),
                            .init(color: .clear, location: 0.66)
                        ], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
    }
}

private struct PlayerOptionTile: View {
    let title: String
    var detail: String? = nil
    var selected = false
    var usesUniformText = false
    let action: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @ScaledMetric(relativeTo: .body) private var tileHeight = 80.0

    private var primaryInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverPrimaryInk : theme.palette.primaryText }
    private var secondaryInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverSecondaryInk : theme.palette.secondaryText }
    private var selectionInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverToolbarInk : theme.palette.accent }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title)
                    .font(usesUniformText ? .subheadline : .system(.body, design: .rounded).weight(.bold))
                    .monospacedDigit()
                if let detail {
                    Text(detail)
                        .font(usesUniformText ? .subheadline : .caption)
                        .foregroundStyle(usesUniformText
                                         ? (selected ? selectionInk : primaryInk)
                                         : secondaryInk)
                }
            }
            .foregroundStyle(selected ? selectionInk : primaryInk)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: tileHeight)
            .background(usesNeutralPlayerControls ? DaytimePlayerColors.coverToolFill : PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(selectionInk.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(detail.map { "\(title) \($0)" } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PlayerOptionsSheet<Content: View>: View {
    let title: String
    var additionalRows = 0
    var showsStatus = false
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @ScaledMetric(relativeTo: .body) private var presetAreaHeight = 84.0
    @ScaledMetric(relativeTo: .title3) private var titleHeight = 28.0
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = 44.0
    @ScaledMetric(relativeTo: .caption) private var statusHeight = 20.0

    private var sheetHeight: CGFloat {
        56 + titleHeight + presetAreaHeight + CGFloat(additionalRows) * (rowHeight + 8)
            + (showsStatus ? statusHeight + 8 : 0)
    }

    var body: some View {
        VStack(spacing: 24) {
            Text(title).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 8, content: content)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .font(.subheadline)
        .foregroundStyle(usesNeutralPlayerControls ? DaytimePlayerColors.coverPrimaryInk : theme.palette.primaryText)
        .buttonStyle(.plain)
        .presentationDetents([.height(sheetHeight)])
    }
}

extension EnvironmentValues {
    @Entry var usesPlayerPanelGlass = false
}

private struct PlayerSubtitleEditor: View {
    private struct TimingDraft: Equatable {
        var start: String
        var end: String
    }

    private struct TimingSelection {
        let cueID: Int
        let isStart: Bool
    }

    private enum RowOperation {
        case inserted(Int)
        case deleted(SubtitleCue, at: Int)
    }

    let edit: PlaybackStore.SubtitleEdit
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [Int: String] = [:]
    @State private var timingDrafts: [Int: TimingDraft] = [:]
    @State private var rows: [SubtitleCue]
    @State private var operations: [RowOperation] = []
    @State private var nextID = -1
    @State private var scrollTarget: Int?
    @State private var timingSelection: TimingSelection?
    @State private var timingMessage: String?
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focusedField: Int?

    init(edit: PlaybackStore.SubtitleEdit) {
        self.edit = edit
        _rows = State(initialValue: edit.cues)
    }

    private var current: Bool { player.isCurrentSubtitleEdit(edit) }
    private var currentTrack: Bool {
        player.subtitleTimingTrack?.id == edit.track.id && player.subtitleTimingTrack?.fileURL == edit.track.fileURL
    }

    private var hasChanges: Bool { !drafts.isEmpty || !timingDrafts.isEmpty || !operations.isEmpty }

    var body: some View {
        let playingCueID = current ? player.currentSubtitle?.id : nil
        LibraryNavigationStack {
            SubtitleEditorPage(
                track: edit.track, rows: rows, focus: $focusedField, scrollTarget: $scrollTarget,
                playingCueID: playingCueID, initialCueID: edit.startCueID, followsPlayback: timingSelection == nil,
                current: current, saving: saving, unavailableMessage: "音轨或字幕已切换，请重新打开字幕修改。",
                timingMessage: timingMessage,
                captureTitle: timingSelection.map { $0.isStart ? "取起点" : "取终点" } ?? "取时间",
                canCapture: timingSelection != nil, capture: captureTime,
                canUndo: !operations.isEmpty, undo: undo,
                resetTimingSelection: clearTimingSelection, insertFirst: { insert(after: nil) }
            ) { index, cue in
                let timing = timingDrafts[cue.id] ?? originalTiming(for: cue)
                let start = timing.flatMap { SRTDocument.CueTiming.parse($0.start) }
                let end = timing.flatMap { SRTDocument.CueTiming.parse($0.end) }
                SubtitleEditableCueRow(index: index, start: start, end: end,
                                       showsEnd: !edit.usesStartTimeOnly,
                                       highlighted: timingSelection?.cueID == cue.id,
                                       isPlayingCue: playingCueID == cue.id,
                                       selectedBoundaryIsStart: timingSelection?.cueID == cue.id ? timingSelection?.isStart : nil,
                                       selectCue: {
                    selectTime(cueID: cue.id, isStart: true, seekTo: start)
                }, editTime: { isStart in
                    let target = timingSelection?.cueID == cue.id ? nil : (isStart ? start : end)
                    selectTime(cueID: cue.id, isStart: isStart, seekTo: target)
                }, insert: { insert(after: index) }, delete: {
                    operations.append(.deleted(rows.remove(at: index), at: index))
                    if focusedField == cue.id { focusedField = nil }
                    if timingSelection?.cueID == cue.id { clearTimingSelection() }
                }) {
                    SubtitleEditorCaption(index: index, id: cue.id, text: text(for: cue), focus: $focusedField)
                }
            } footer: {
                EmptyView()
            }
            .styledNavigationTitle("字幕修改")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存", action: save)
                        .disabled(saving || !hasChanges || !current)
                }
            }
            .alert("字幕保存失败", isPresented: Binding(
                get: { error != nil },
                set: { if !$0 { error = nil } }
            )) {
                Button("好", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
        .onAppear {
            if current { player.setSubtitleTimingTrack(edit.track.id) }
        }
        .onDisappear {
            if currentTrack && player.isPlaying { player.pause() }
            player.setSubtitleTimingTrack(nil)
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(saving || hasChanges)
    }

    private func text(for cue: SubtitleCue) -> Binding<String> {
        Binding(get: { drafts[cue.id] ?? cue.text }, set: { text in
            drafts[cue.id] = text == cue.text ? nil : text
        })
    }

    private func originalTiming(for cue: SubtitleCue) -> TimingDraft? {
        guard let start = SRTDocument.CueTiming.milliseconds(cue.start) else { return nil }
        let startLabel = SRTDocument.CueTiming.label(start)
        if edit.usesStartTimeOnly { return TimingDraft(start: startLabel, end: "") }
        guard let end = SRTDocument.CueTiming.milliseconds(cue.end) else { return nil }
        return TimingDraft(start: startLabel, end: SRTDocument.CueTiming.label(end))
    }

    private func selectTime(cueID: Int, isStart: Bool, seekTo position: Int?) {
        guard current else { return }
        focusedField = nil
        timingMessage = nil
        timingSelection = TimingSelection(cueID: cueID, isStart: isStart)
        if let position {
            player.seek(to: SRTDocument.CueTiming.seconds(position))
        }
    }

    private func clearTimingSelection() {
        timingSelection = nil
        timingMessage = nil
    }

    private func captureTime() {
        guard current, let selection = timingSelection,
              let position = player.subtitleTimingPosition(trackID: edit.track.id) else { return }
        guard isValidTime(position, for: selection) else {
            timingMessage = selection.isStart ? "起点必须早于终点。" : "终点必须晚于起点。"
            return
        }
        applyTime(position, for: selection)
        timingMessage = nil
    }

    private func isValidTime(_ value: Int, for selection: TimingSelection) -> Bool {
        guard current, value >= 0,
              let cue = rows.first(where: { $0.id == selection.cueID }),
              let timing = timingDrafts[cue.id] ?? originalTiming(for: cue) else { return false }
        if edit.usesStartTimeOnly { return selection.isStart }
        if selection.isStart {
            return SRTDocument.CueTiming.parse(timing.end).map { value < $0 } ?? false
        }
        return SRTDocument.CueTiming.parse(timing.start).map { value > $0 } ?? false
    }

    private func applyTime(_ value: Int, for selection: TimingSelection) {
        guard isValidTime(value, for: selection),
              let cue = rows.first(where: { $0.id == selection.cueID }),
              let original = originalTiming(for: cue) else { return }
        var draft = timingDrafts[cue.id] ?? original
        let label = SRTDocument.CueTiming.label(value)
        if selection.isStart { draft.start = label }
        else { draft.end = label }
        timingDrafts[cue.id] = draft == original ? nil : draft
    }

    private func insert(after index: Int?) {
        let position = index.map { $0 + 1 } ?? 0
        let cue = index.map { rows[$0] }
        let next = rows.indices.contains(position) ? rows[position] : nil
        let previousTiming = cue.flatMap { timingDrafts[$0.id] ?? originalTiming(for: $0) }
        let nextTiming = next.flatMap { timingDrafts[$0.id] ?? originalTiming(for: $0) }
        let previousStart = previousTiming.flatMap { SRTDocument.CueTiming.parse($0.start) }
        let previousEnd = previousTiming.flatMap { SRTDocument.CueTiming.parse($0.end) }
        let nextStart = nextTiming.flatMap { SRTDocument.CueTiming.parse($0.start) }
        let limit = SRTDocument.CueTiming.milliseconds(player.duration) ?? 0
        let lower = max(0, min(previousStart ?? -1, Int.max - 2_001) + 1)
        let preferred = min(max(lower, previousEnd ?? lower), Int.max - 2_000)
        let upper = nextStart ?? limit
        let start: Int
        if edit.usesStartTimeOnly, upper > lower {
            start = lower + min(1_000, (upper - lower) / 2)
        } else {
            start = upper > preferred ? preferred : lower
        }
        let end = upper > start ? min(upper, start + 2_000) : start + 2_000
        let row = SubtitleCue(id: nextID, start: SRTDocument.CueTiming.seconds(start),
                              end: SRTDocument.CueTiming.seconds(end), text: "")
        nextID -= 1
        rows.insert(row, at: position)
        operations.append(.inserted(row.id))
        scrollTarget = row.id
    }

    private func undo() {
        guard let operation = operations.popLast() else { return }
        switch operation {
        case .inserted(let id):
            rows.removeAll { $0.id == id }
            if focusedField == id { focusedField = nil }
            if timingSelection?.cueID == id { clearTimingSelection() }
            drafts[id] = nil
            timingDrafts[id] = nil
        case .deleted(let cue, let index):
            rows.insert(cue, at: index)
            scrollTarget = cue.id
        }
    }

    private func parsedTimings() throws -> [Int: SRTDocument.CueTiming] {
        var timings: [Int: SRTDocument.CueTiming] = [:]
        for cue in rows {
            guard let draft = timingDrafts[cue.id] else { continue }
            let start = SRTDocument.CueTiming.parse(draft.start)
            let end = SRTDocument.CueTiming.parse(draft.end)
            guard let start, edit.usesStartTimeOnly || (end.map { $0 > start } ?? false) else {
                scrollTarget = cue.id
                throw SRTDocument.EditError.invalidTime
            }
            if start != SRTDocument.CueTiming.milliseconds(cue.start)
                || (!edit.usesStartTimeOnly && end != SRTDocument.CueTiming.milliseconds(cue.end)) {
                timings[cue.id] = SRTDocument.CueTiming(start: start, end: end)
            }
        }
        return timings
    }

    private func save() {
        guard !saving else { return }
        focusedField = nil
        saving = true
        let visibleIDs = Set(rows.map(\.id))
        let deletions = Set(edit.cues.map(\.id)).subtracting(visibleIDs)
        let replacements = drafts.filter { $0.key >= 0 && visibleIDs.contains($0.key) }
        Task { @MainActor in
            defer { saving = false }
            do {
                scrollTarget = nil
                let timings = try parsedTimings()
                let insertions = try rows.filter { $0.id < 0 }.map { cue in
                    let original = originalTiming(for: cue)
                    guard let start = original.flatMap({ SRTDocument.CueTiming.parse($0.start) }) else {
                        throw SRTDocument.EditError.invalidTime
                    }
                    let end = original.flatMap { SRTDocument.CueTiming.parse($0.end) }
                    let timing = timings[cue.id] ?? .init(start: start, end: end)
                    let text = drafts[cue.id] ?? cue.text
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        scrollTarget = cue.id
                        throw SRTDocument.EditError.invalidText
                    }
                    return SRTDocument.CueInsertion(timing: timing, text: text)
                }
                try await player.saveSubtitles(edit, replacements: replacements, timings: timings.filter { $0.key >= 0 },
                                               deletions: deletions, insertions: insertions)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct SubtitleCueCard<Timing: View, Caption: View>: View {
    var highlighted = false
    var compactCorners = false
    var isPlayingCue = false
    @ViewBuilder var timing: () -> Timing
    @ViewBuilder var caption: () -> Caption
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            timing()
            caption()
                .font(.body)
                .foregroundStyle(theme.palette.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: compactCorners ? 8 : 7))
                .overlay {
                    RoundedRectangle(cornerRadius: compactCorners ? 8 : 7)
                        .strokeBorder(theme.palette.border.opacity(0.55))
                        .allowsHitTesting(false)
                }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: compactCorners ? 8 : 12))
        .overlay {
            RoundedRectangle(cornerRadius: compactCorners ? 8 : 12)
                .strokeBorder(highlighted || isPlayingCue ? theme.palette.accent : theme.palette.border.opacity(0.45),
                              lineWidth: isPlayingCue ? 3 : (highlighted ? 2 : 1))
                .allowsHitTesting(false)
        }
    }
}

struct PlayerSheetBackground: ViewModifier {
    var enabled = true
    @Environment(\.appTheme) private var theme

    static func rowFill(for theme: AppTheme) -> Color {
        theme == .night ? Color.white.opacity(0.075) : theme.palette.surface.opacity(0.48)
    }

    func body(content: Content) -> some View {
        if enabled {
            content
                .scrollContentBackground(.hidden)
                // 保留系统弹窗的玻璃底板。夜间色只铺在内容层。
                .background {
                    if theme == .night {
                        HomeAtmosphere().opacity(0.10)
                    }
                }
                .background {
                    PlayerFullHeightSurface(theme: theme)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .environment(\.usesPlayerPanelGlass, true)
        } else {
            content
        }
    }
}

/// 只在全高档铺主题实底，系统继续负责各档高度、拖动和半高玻璃。
private struct PlayerFullHeightSurface: UIViewControllerRepresentable {
    let theme: AppTheme

    func makeUIViewController(context: Context) -> Controller {
        Controller(rootView: Surface(theme: theme))
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        if controller.rootView.theme != theme {
            controller.rootView = Surface(theme: theme)
        }
        controller.updateSurface()
    }

    struct Surface: View {
        let theme: AppTheme

        var body: some View {
            HomeAtmosphere().environment(\.appTheme, theme)
        }
    }

    final class Controller: UIHostingController<Surface> {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isOpaque = false
            view.isUserInteractionEnabled = false
            view.alpha = 0
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            updateSurface()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            updateSurface()
        }

        func updateSurface() {
            var ancestor = parent
            while let controller = ancestor {
                if let sheet = controller.presentationController as? UISheetPresentationController {
                    let detent = sheet.selectedDetentIdentifier ?? sheet.detents.first?.identifier
                    view.alpha = detent == .large ? 1 : 0
                    return
                }
                ancestor = controller.parent
            }
            view.alpha = 0
        }
    }
}

private struct PlayerWorkFilesPanel: View {
    enum Route {
        case subtitles, documents

        var title: String { self == .subtitles ? "选择字幕" : "打开文档" }
        var icon: String { self == .subtitles ? "captions.bubble" : "doc.text" }
    }

    let trackID: UUID
    let currentDocument: URL?
    let onClose: (() -> Void)?
    let openDocument: (URL) -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var route: Route?
    @State private var files: PlaybackStore.CurrentWorkFiles?
    @State private var loadError = false

    init(trackID: UUID, initialRoute: Route?, currentDocument: URL?, onClose: (() -> Void)?,
         openDocument: @escaping (URL) -> Void) {
        self.trackID = trackID
        self.currentDocument = currentDocument
        self.onClose = onClose
        self.openDocument = openDocument
        _route = State(initialValue: initialRoute)
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Group {
                    if let route {
                        if let files {
                            fileRows(files, route: route)
                        } else if loadError {
                            Text("无法读取作品文件").foregroundStyle(theme.palette.secondaryText)
                        } else {
                            ProgressView("正在读取作品文件…")
                        }
                    } else {
                        routeButton(.subtitles)
                        routeButton(.documents)
                    }
                }
                .listRowBackground(PlayerSheetBackground.rowFill(for: theme))
            }
            .id(route)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .styledNavigationTitle(route?.title ?? "作品文件")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") {
                        if route != nil { show(nil) }
                        else { closePanel() }
                    }
                }
                if route != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { closePanel() }
                    }
                }
            }
        }
        .task {
            do {
                files = try await player.currentWorkFiles(trackID: trackID)
                loadError = files == nil
            } catch is CancellationError { }
            catch { loadError = true }
        }
        .onChange(of: player.currentTrack?.id) { _, id in
            if id != trackID { closePanel() }
        }
    }

    private func closePanel() {
        if let onClose { onClose() }
        else { dismiss() }
    }

    private func show(_ destination: Route?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            route = destination
        }
    }

    private func routeButton(_ option: Route) -> some View {
        Button { show(option) } label: {
            WorkDetailFileRow(title: option.title, icon: option.icon,
                              trailingIcon: "chevron.right", titleSize: 16)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func fileRows(_ files: PlaybackStore.CurrentWorkFiles, route: Route) -> some View {
        if route == .subtitles {
            subtitleChoice("自动匹配", url: nil)
            ForEach(files.subtitles, id: \.self) { url in
                subtitleChoice(WorkDocumentOrganization.path(url, root: files.directory), url: url)
            }
            if files.subtitles.isEmpty {
                Text("这部作品没有可手动选择的本地字幕").foregroundStyle(theme.palette.secondaryText).padding(12)
            }
        } else if files.documents.isEmpty {
            Text("暂无文档").foregroundStyle(theme.palette.secondaryText).padding(12)
        } else {
            ForEach(files.documents, id: \.self) { url in
                Button { openDocument(url) } label: {
                    let kind = WorkDocumentOrganization.kind(url)
                    WorkDetailFileRow(title: url.lastPathComponent, subtitle: kind,
                                      icon: kind == "PDF" ? "doc.richtext" : "doc.text",
                                      thumbnail: kind == "图片" ? url : nil,
                                      trailingIcon: url == currentDocument ? "checkmark" : "chevron.right",
                                      titleSize: 16, titleLines: 2)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(url == currentDocument ? .isSelected : [])
            }
        }
    }

    private func subtitleChoice(_ title: String, url: URL?) -> some View {
        Button {
            Task { await player.selectSubtitleFile(url, trackID: trackID); closePanel() }
        } label: {
            WorkDetailFileRow(title: title, icon: "captions.bubble",
                              trailingIcon: player.selectedSubtitleFile == url ? "checkmark" : nil,
                              titleSize: 16, titleLines: 2)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(player.selectedSubtitleFile == url ? .isSelected : [])
    }
}

private struct PlayerDocumentReader: View {
    let url: URL
    let chooseAnother: () -> Void
    let close: () -> Void
    @AppStorage("work.documents.readerFontSize") private var fontSize = 18
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(url.lastPathComponent).font(.subheadline.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button(action: chooseAnother) {
                    Image(systemName: "folder").frame(width: 44, height: 44)
                }
                .accessibilityLabel("选择其他文档")
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭文档")
            }
            .buttonStyle(.plain)
            .padding(.leading, 12)
            Divider()
            document.id(url)
        }
        .background(theme == .night ? Color.white.opacity(0.07) : theme.palette.surface.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var document: some View {
        switch WorkDocumentOrganization.kind(url) {
        case "TXT":
            WorkTextDocumentPage(url: url, fontSize: fontSize, isSelected: true)
        case "PDF":
            PlayerPDFDocument(url: url)
        default:
            LocalArtwork(url: url, fit: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct PlayerPDFDocument: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.open(url)
        view.document = PDFDocument(url: url)
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        view.document = nil
        coordinator.close()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var url: URL?
        private var accessing = false

        func open(_ url: URL) {
            close()
            self.url = url
            accessing = url.startAccessingSecurityScopedResource()
        }

        func close() {
            if accessing { url?.stopAccessingSecurityScopedResource() }
            accessing = false
            url = nil
        }
    }
}

private struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.playerLayer.player = nil
    }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// 横屏队列沿用系统底部弹窗，宽度跟随容器安全区。
private struct LandscapePlayerSheetWidth: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.applySheetWidth() }

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applySheetWidth()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applySheetWidth()
        }

        func applySheetWidth() {
            var ancestor = parent
            while let controller = ancestor {
                if let sheet = controller.presentationController as? UISheetPresentationController {
                    sheet.prefersEdgeAttachedInCompactHeight = true
                    sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = false
                    return
                }
                ancestor = controller.parent
            }
        }
    }
}

/// 背景单独读取完整屏幕的尺寸，前景控制仍遵守安全区域。
private struct PlayerCoverBackground: View {
    let url: URL?
    var verticalOffset: CGFloat = 0
    var landscapeShift: CGFloat = 0
    var placement: PlayerArtworkPlacement? = nil
    var fallbackURLs: [URL] = []

    var body: some View {
        GeometryReader { geometry in
            LocalArtwork(url: url, placement: placement == PlayerArtworkPlacement() ? nil : placement,
                             hidesPlaceholderWhileLoading: true, fallbackURLs: fallbackURLs)
                .frame(width: geometry.size.width, height: geometry.size.height + landscapeShift * 2)
                .offset(y: verticalOffset + landscapeShift)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .mask {
                    if verticalOffset > 0 {
                        PlayerCoverEdgeFade(edge: .top, feather: geometry.size.height * 0.105,
                                            depth: 18, inset: verticalOffset)
                            .mask {
                                PlayerCoverEdgeFade(edge: .bottom, feather: geometry.size.height * 0.40,
                                                    depth: 28, inset: geometry.size.height * 0.035)
                            }
                    } else {
                    LinearGradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: 0.58),
                        .init(color: .white.opacity(0.94), location: 0.72),
                        .init(color: .white.opacity(0.55), location: 0.88),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    }
                }
        }
        .ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct CoverSpeedBadge: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text("2×")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(theme == .day ? DaytimePlayerColors.primary : theme.palette.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(theme == .day ? DaytimePlayerColors.controlFill : theme.palette.surface.opacity(0.82),
                        in: Capsule())
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 封面长按临时提速；手势取消、松开及离开页面都恢复之前速度。
private struct CoverSpeedHold: ViewModifier {
    var onTap: (() -> Void)? = nil
    var allowsPageSwipe = false
    @Environment(PlaybackStore.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @State private var previousRate: Float?

    @GestureState private var holding = false

    func body(content: Content) -> some View {
        let hold = LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onEnded { _ in restore() }
        return Group {
            if let onTap {
                content.overlay {
                    CoverTapArea(onTap: onTap, onHold: beginHold, onRelease: restore)
                        .accessibilityHidden(true)
                }
            } else if allowsPageSwipe, #available(iOS 18, *) {
                content.gesture(CoverHoldGesture(onHold: beginHold, onRelease: restore))
            } else {
                content.simultaneousGesture(hold)
            }
        }
            .onChange(of: holding) {
                if holding { beginHold() }
                else { restore() }
            }
            .onDisappear(perform: restore)
            .onChange(of: scenePhase) { if scenePhase != .active { restore() } }
    }

    private func beginHold() {
        guard player.currentTrack != nil, previousRate == nil else { return }
        previousRate = player.playbackRate
        player.setTemporaryPlaybackRate(2)
    }

    private func restore() {
        guard let rate = previousRate else { return }
        previousRate = nil
        player.restorePlaybackRate(afterTemporary: rate)
    }
}

/// 和播放器的横向分页使用同一套原生手势识别，避免单句字幕封面占用横滑手势。
@available(iOS 18, *)
private struct CoverHoldGesture: UIGestureRecognizerRepresentable {
    let onHold: () -> Void
    let onRelease: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.name = "playerCoverSpeedHold"
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 12
        return hold
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: onHold()
        case .ended, .cancelled, .failed: onRelease()
        default: break
        }
    }
}

private struct CoverTapArea: UIViewRepresentable {
    let onTap: () -> Void
    let onHold: () -> Void
    let onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(actions: self) }

    func makeUIView(context: Context) -> UIView {
        let area = UIView()
        area.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 12
        tap.require(toFail: hold)
        area.addGestureRecognizer(tap)
        area.addGestureRecognizer(hold)
        return area
    }

    func updateUIView(_ area: UIView, context: Context) { context.coordinator.actions = self }

    final class Coordinator: NSObject {
        var actions: CoverTapArea
        init(actions: CoverTapArea) { self.actions = actions }
        @objc func tapped() { actions.onTap() }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began: actions.onHold()
            case .ended, .cancelled: actions.onRelease()
            default: break
            }
        }
    }
}

private struct SubtitleCaption: View {
    let isVisible: Bool
    var verticallyCentered = false
    var fontSize: CGFloat = 20
    var horizontalInsetCharacters: CGFloat = 0
    var textAlignment: TextAlignment = .center
    var focusY: CGFloat? = nil
    var extraHorizontalInset: CGFloat = 0
    var onToggleControls: (() -> Void)? = nil
    var locatorBottomInset: CGFloat = 0
    var reservesControls = false
    var locatorBelowCaption = false
    var usesDefaultPlayerStyling = false
    var usesLightInk = false
    var usesSoftSubtitleGlow = false
    var scaledFontSize: CGFloat? = nil
    var subtitleGlowScale: Float = 1
    var reservedBottom: CGFloat? = nil
    var singleTopInset: CGFloat = 68
    var singleCaptionBottomY: CGFloat? = nil
    var singleCaptionPadding: CGFloat = 30
    @ScaledMetric(relativeTo: .title3) private var textScale: CGFloat = 1

    var body: some View {
        if isVisible {
            GeometryReader { geometry in
                let captionFontSize = scaledFontSize ?? fontSize * textScale
                FullScreenSubtitles(coveredBottom: reservedBottom ?? (reservesControls ? 64 : (locatorBelowCaption ? 56 : 0)),
                    onToggleControls: onToggleControls, inline: true,
                    captionAlignment: textAlignment == .leading ? .left : .center,
                    singleCaption: true, fontSizeOverride: captionFontSize,
                    horizontalInset: usesDefaultPlayerStyling ? nil
                        : extraHorizontalInset + captionFontSize * horizontalInsetCharacters,
                    focusY: focusY ?? (verticallyCentered ? geometry.size.height / 2 : min(30, geometry.size.height / 2)),
                    locatorBottomInset: locatorBottomInset, singleTopInset: reservesControls ? singleTopInset : 0,
                    topAlignedFocus: locatorBelowCaption && !verticallyCentered,
                    usesDefaultPlayerStyling: usesDefaultPlayerStyling,
                    usesLightInk: usesLightInk,
                    usesSoftSubtitleGlow: usesSoftSubtitleGlow,
                    subtitleGlowScale: subtitleGlowScale,
                    extendsSingleWindowPastBottom: reservedBottom != nil,
                    singleCaptionBottomY: singleCaptionBottomY, singleCaptionPadding: singleCaptionPadding)
            }
        } else { Color.clear.accessibilityHidden(true) }
    }
}

/// 使用原生滑条和小圆点进度标，保留系统拖动及辅助功能。
struct InlineProgressSlider: UIViewRepresentable {
    @Binding var value: Double
    let upperBound: Double
    let color: UIColor
    let onEditingChanged: (Bool) -> Void
    let onEditingCancelled: () -> Void
    var valueLabel: ((Double) -> String)? = nil
    var trackHeight: CGFloat? = nil
    var thumbDiameter: CGFloat = 14
    var thumbColor: UIColor = .white
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        let slider = HintProgressSlider()
        slider.trackHeight = trackHeight
        updateThumb(on: slider, coordinator: context.coordinator)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.begin(_:)), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.end(_:)), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(context.coordinator, action: #selector(Coordinator.cancel(_:)), for: .touchCancel)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    private func updateThumb(on slider: UISlider, coordinator: Coordinator) {
        guard coordinator.appliedThumbDiameter != thumbDiameter || coordinator.appliedThumbColor != thumbColor else { return }
        coordinator.appliedThumbDiameter = thumbDiameter
        coordinator.appliedThumbColor = thumbColor
        let side = thumbDiameter + 2
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            thumbColor.setFill()
            UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: thumbDiameter, height: thumbDiameter)).fill()
        }
        slider.setThumbImage(thumb, for: .normal)
        slider.setThumbImage(thumb, for: .highlighted)
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        updateThumb(on: slider, coordinator: context.coordinator)
        slider.minimumValue = 0
        slider.maximumValue = Float(upperBound)
        slider.value = Float(value)
        slider.minimumTrackTintColor = color
        slider.maximumTrackTintColor = color.withAlphaComponent(0.20)
        slider.isEnabled = isEnabled
        (slider as? HintProgressSlider)?.setHint(valueLabel?(value), visible: slider.isTracking)
    }

    final class Coordinator: NSObject {
        var parent: InlineProgressSlider
        var appliedThumbDiameter: CGFloat?
        var appliedThumbColor: UIColor?
        init(_ parent: InlineProgressSlider) { self.parent = parent }
        @objc func begin(_ slider: UISlider) {
            parent.onEditingChanged(true)
            (slider as? HintProgressSlider)?.setHint(parent.valueLabel?(parent.value), visible: true)
        }
        @objc func change(_ slider: UISlider) {
            parent.value = Double(slider.value)
            (slider as? HintProgressSlider)?.setHint(parent.valueLabel?(parent.value), visible: true)
        }
        @objc func end(_ slider: UISlider) {
            (slider as? HintProgressSlider)?.setHint(nil, visible: false)
            parent.onEditingChanged(false)
        }
        @objc func cancel(_ slider: UISlider) {
            (slider as? HintProgressSlider)?.setHint(nil, visible: false)
            parent.onEditingCancelled()
        }
    }
}

private final class HintProgressSlider: UISlider {
    private let hint = UILabel()
    var trackHeight: CGFloat?

    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let track = super.trackRect(forBounds: bounds)
        guard let trackHeight else { return track }
        return CGRect(x: track.minX, y: track.midY - trackHeight / 2, width: track.width, height: trackHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        hint.font = .systemFont(ofSize: 13, weight: .regular)
        hint.textAlignment = .center
        hint.textColor = .label
        hint.backgroundColor = .secondarySystemBackground
        hint.layer.cornerRadius = 6; hint.clipsToBounds = true
        hint.isHidden = true; hint.isUserInteractionEnabled = false
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setHint(_ text: String?, visible: Bool) {
        hint.text = text; hint.isHidden = !visible || text == nil
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !hint.isHidden else { return }
        let thumb = thumbRect(forBounds: bounds, trackRect: trackRect(forBounds: bounds), value: value)
        let width = max(44, hint.intrinsicContentSize.width + 16)
        hint.frame = CGRect(x: min(max(0, thumb.midX - width / 2), max(0, bounds.width - width)), y: -26, width: width, height: 24)
        bringSubviewToFront(hint)
    }
}

private struct PlaybackControls: View {
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var savedBackwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var savedForwardSeconds = 10
    private var backwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedBackwardSeconds) ? savedBackwardSeconds : 10 }
    private var forwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedForwardSeconds) ? savedForwardSeconds : 10 }

    var compact = false
    var progressOnly = false
    var compactProgress = false
    var thinProgress = false
    var reservesPortraitCorners = false
    var usesLightInk = false
    var accentOverride: Color? = nil
    var onScrubbing: ((Bool) -> Void)? = nil
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var isScrubbing = false
    @State private var scrubTime = 0.0
    @State private var scrubTrackID: UUID?
    @State private var showingTimeEntry = false
    private var landscape: Bool { verticalSizeClass == .compact }
    private var controlInk: Color { accentOverride ?? (usesLightInk ? DaytimePlayerColors.icon : theme.palette.accent) }
    private var smallControls: Bool { compact || landscape }

    private var progressBinding: Binding<Double> {
        Binding(get: { isScrubbing ? scrubTime : player.currentTime }, set: { value in
            guard isScrubbing, scrubTrackID == player.currentTrack?.id else { return }
            scrubTime = value
        })
    }

    private func scrubChanged(_ editing: Bool) {
        if editing {
            scrubTime = player.currentTime
            scrubTrackID = player.currentTrack?.id
            isScrubbing = true
            onScrubbing?(true)
        } else {
            guard isScrubbing, scrubTrackID == player.currentTrack?.id else { cancelScrubbing(); return }
            player.seek(to: scrubTime)
            cancelScrubbing()
        }
    }

    private func cancelScrubbing() {
        if isScrubbing { onScrubbing?(false) }
        isScrubbing = false
        scrubTrackID = nil
    }

    var body: some View {
        VStack(spacing: smallControls ? 2 : 8) {
            VStack(spacing: 2) {
                Group {
                    if thinProgress {
                        InlineProgressSlider(value: progressBinding, upperBound: max(player.duration, 1),
                                             color: UIColor(controlInk), onEditingChanged: scrubChanged,
                                             onEditingCancelled: cancelScrubbing, trackHeight: 3)
                            .frame(height: 28)
                    } else if progressOnly {
                        InlineProgressSlider(value: progressBinding, upperBound: max(player.duration, 1),
                                             color: UIColor(controlInk), onEditingChanged: scrubChanged,
                                             onEditingCancelled: cancelScrubbing)
                            .padding(.horizontal, compactProgress ? 0 : 14)
                            .frame(height: compactProgress ? 28 : 52)
                            .background {
                                if !compactProgress { Color.clear.homeGlass(radius: 26, showsFlowers: false) }
                            }
                    } else {
                        Slider(value: progressBinding, in: 0...max(player.duration, 1), onEditingChanged: scrubChanged)
                            .controlSize(smallControls ? .mini : .regular)
                            .frame(height: smallControls ? 20 : nil)
                    }
                }
                .disabled(player.duration <= 0).accessibilityLabel("播放进度")
                .accessibilityValue(WorkPresentation.timeLabel(isScrubbing ? scrubTime : player.currentTime))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: player.seek(to: player.currentTime + Double(forwardSeconds))
                    case .decrement: player.seek(to: player.currentTime - Double(backwardSeconds))
                    @unknown default: break
                    }
                    scrubTime = player.currentTime
                }
                HStack {
                    Button { showingTimeEntry = true } label: {
                        Text(WorkPresentation.timeLabel(isScrubbing ? scrubTime : player.currentTime))
                            .padding(.vertical, progressOnly ? 0 : 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("当前时间，点按精确跳转")
                    Spacer()
                    Text(WorkPresentation.timeLabel(player.duration)).accessibilityLabel("总时长")
                }.font(compactProgress ? .caption2 : .caption).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(compactProgress ? 0.7 : 1)
                    .padding(.horizontal, progressOnly && !compactProgress ? 14 : 0)
                    .foregroundStyle(accentOverride != nil ? DaytimePlayerColors.coverSecondaryInk : (usesLightInk ? DaytimePlayerColors.secondary : theme.palette.secondaryText))
            }
            if !progressOnly {
            HStack(spacing: reservesPortraitCorners ? 0 : (smallControls ? 2 : 12)) {
                Button { player.playPrevious() } label: {
                    Image(systemName: "backward.end.fill").font(.body).frame(width: reservesPortraitCorners ? nil : 44, height: 44)
                        .frame(maxWidth: reservesPortraitCorners ? .infinity : nil)
                        .contentShape(Rectangle())
                }.accessibilityLabel("上一轨").disabled(!player.canPlayPrevious)
                Button { player.seek(to: player.currentTime - Double(backwardSeconds)) } label: {
                    Image(systemName: "gobackward.\(backwardSeconds)").font(landscape ? .title3 : .title2).frame(width: reservesPortraitCorners ? nil : 44, height: 44)
                        .frame(maxWidth: reservesPortraitCorners ? .infinity : nil)
                        .contentShape(Rectangle())
                }.accessibilityLabel("后退 \(backwardSeconds) 秒")
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: smallControls ? 20 : 24)).frame(width: smallControls ? 40 : 56, height: smallControls ? 40 : 56)
                        .foregroundStyle(usesLightInk ? DaytimePlayerColors.controlInk : (accentOverride != nil ? Color.white : theme.palette.surface))
                        .background(usesLightInk ? DaytimePlayerColors.playButtonFill : controlInk, in: Circle())
                }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                Button { player.seek(to: player.currentTime + Double(forwardSeconds)) } label: {
                    Image(systemName: "goforward.\(forwardSeconds)").font(landscape ? .title3 : .title2).frame(width: reservesPortraitCorners ? nil : 44, height: 44)
                        .frame(maxWidth: reservesPortraitCorners ? .infinity : nil)
                        .contentShape(Rectangle())
                }.accessibilityLabel("快进 \(forwardSeconds) 秒")
                Button { player.playNext() } label: {
                    Image(systemName: "forward.end.fill").font(.body).frame(width: reservesPortraitCorners ? nil : 44, height: 44)
                        .frame(maxWidth: reservesPortraitCorners ? .infinity : nil)
                        .contentShape(Rectangle())
                }.accessibilityLabel("下一轨").disabled(!player.canPlayNext)
            }
            .frame(maxWidth: compact || reservesPortraitCorners ? .infinity : nil)
            .padding(.horizontal, reservesPortraitCorners ? 44 : 0)
            .padding(.vertical, compact ? 3 : 0)
            .background { if compact { Capsule().fill(theme.palette.surface.opacity(0.3)) } }
            .foregroundStyle(controlInk)
            }
        }
        .frame(maxWidth: landscape && !progressOnly ? 280 : .infinity)
        .tint(controlInk)
        .sheet(isPresented: $showingTimeEntry) {
            PlaybackTimeEntry(time: player.currentTime, duration: player.duration)
                .modifier(PlayerSheetBackground())
                .presentationDetents([.height(290)])
                .presentationDragIndicator(.visible)
        }
        .onDisappear { cancelScrubbing() }
        .onChange(of: player.currentTrack?.id) { cancelScrubbing() }
    }
}

struct MiniPlayerView: View {
    @State private var showingQueue = false
    @State private var queueStoryID: UUID?
    @Environment(\.openPlaybackStory) private var openPlaybackStory
    var embedded = false
    var expandPlaybackCard: (() -> Void)? = nil
    let showPlayer: () -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(max(player.currentTime / player.duration, 0), 1)
    }
    private var playbackStatus: String {
        player.isPlaying ? (player.isSpeakerMuted ? "静音播放" : "正在播放") : "已暂停"
    }

    var body: some View {
        Group {
            if embedded {
                controls
            } else {
                controls
                    .modifier(MiniPlayerGlass())
                    .frame(maxWidth: 720)
                    .padding(.horizontal, 20).padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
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
            .modifier(PlayerSheetBackground())
        }
    }

    @ViewBuilder private var controls: some View {
        if let track = player.currentTrack, player.isPlaying || player.currentTime < player.duration {
            HStack(spacing: embedded ? 0 : 8) {
                openingButton {
                    HStack(spacing: 10) {
                        LocalArtwork(url: track.coverURL).frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .bottomTrailing) {
                                if player.isSpeakerMuted {
                                    Image(systemName: "speaker.slash.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(theme.palette.primaryText)
                                        .padding(3)
                                        .background(theme.palette.backgroundBottom, in: Circle())
                                        .offset(x: 4, y: 4)
                                        .accessibilityLabel("设备扬声器已静音")
                                }
                            }
                        if embedded {
                            ScrollingTrackTitles(title: track.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            VStack(alignment: .leading, spacing: 5) {
                                ScrollingTrackTitles(title: track.title)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 8) {
                                    ProgressView(value: progress).progressViewStyle(.linear)
                                        .tint(theme.palette.accent)
                                        .scaleEffect(x: 1, y: 0.75)
                                }
                            }
                        }
                    }.contentShape(Rectangle())
                }.accessibilityLabel("打开播放器，\(track.title)")
                    .accessibilityValue("\(playbackStatus)，收听进度\(progress.formatted(.percent.precision(.fractionLength(0))))")
                trackButton(player.isPlaying ? "pause.fill" : "play.fill",
                            label: player.isPlaying ? "暂停" : "播放", width: 36, size: 15) {
                    player.togglePlayback()
                }
                trackButton("music.note.list", label: "播放列表", width: 36, size: 15) {
                    showingQueue = true
                }
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .foregroundStyle(theme.palette.primaryText)
        }
    }
    private func trackButton(_ icon: String, label: String, width: CGFloat = 36, size: CGFloat = 13,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func openingButton<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if let expandPlaybackCard {
            Button(action: showPlayer, label: label)
                .buttonStyle(.plain)
                .simultaneousGesture(LongPressGesture().onEnded { _ in expandPlaybackCard() })
                .accessibilityAction(named: Text("展开播放卡片"), expandPlaybackCard)
        } else {
            Button(action: showPlayer, label: label).buttonStyle(.plain)
        }
    }
}

/// 迷你播放器独立浮在原生菜单栏上方，让页面背景自然透入。
struct MiniPlayerGlass: ViewModifier {
    var capsule = false
    var radius: CGFloat = 22
    var backingOpacity: Double? = nil
    private var cornerRadius: CGFloat { capsule ? 100 : radius }
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var tint: Color {
        theme == .day
            ? Color(red: 0.92, green: 0.76, blue: 0.82)
            : Color(red: 0.36, green: 0.30, blue: 0.48)
    }

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        if reduceTransparency {
            content.background {
                shape.fill(theme == .day ? theme.palette.surface : Color(red: 0.22, green: 0.20, blue: 0.31))
                if theme == .night { shape.fill(NightReferenceGlass.violetTint) }
            }
        } else if #available(iOS 26, *) {
            content.glassEffect(.clear.tint(tint.opacity(theme == .day ? 0.03 : 0.05)),
                                in: RoundedRectangle(cornerRadius: cornerRadius))
                .background {
                    shape.fill((theme == .day ? Color.white : Color(red: 0.10, green: 0.08, blue: 0.16))
                        .opacity(backingOpacity ?? 0.22))
                    if theme == .night { shape.fill(NightReferenceGlass.violetTint.opacity(0.65)) }
                }
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                        .opacity(backingOpacity.map { $0 / 0.22 } ?? 1)
                    if theme == .night { shape.fill(NightReferenceGlass.violetTint.opacity(0.65)) }
                }
                .background(tint.opacity(theme == .day ? 0.03 : 0.05), in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(.white.opacity(theme == .day ? 0.45 : 0.10), lineWidth: 0.5)
                }
        }
    }
}

private struct ShowPlayerKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var showPlayer: () -> Void {
        get { self[ShowPlayerKey.self] }
        set { self[ShowPlayerKey.self] = newValue }
    }
}

/// 长作品名在自己的单行范围内匀速滚动，不占用字幕翻阅手势。
private struct PlayerWorkTitle: UIViewRepresentable {
    let text: String
    let color: Color
    var pointSize: CGFloat = 17
    var weight: UIFont.Weight = .medium
    var centersShortTitles = false
    var scrollSpeed: CGFloat = 28
    var scrollPause: Double = 1.8
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> PlayerWorkTitleSurface { PlayerWorkTitleSurface() }
    func updateUIView(_ view: PlayerWorkTitleSurface, context: Context) {
        view.update(text: text, font: .systemFont(ofSize: pointSize * scale, weight: weight),
                    color: UIColor(color), reduceMotion: reduceMotion, centersShortTitles: centersShortTitles,
                    scrollSpeed: scrollSpeed, scrollPause: scrollPause)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerWorkTitleSurface, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: ceil(uiView.title.font.lineHeight))
    }
}

private final class PlayerWorkTitleSurface: UIView {
    let title = UILabel()
    private let repeatedTitle = UILabel()
    private let strip = UIView()
    private var reduceMotion = false
    private var centersShortTitles = false
    private var scrollSpeed: CGFloat = 28
    private var scrollPause: Double = 1.8
    private var lastWidth: CGFloat = -1
    private var textWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; clipsToBounds = true
        isUserInteractionEnabled = false
        strip.isUserInteractionEnabled = false
        addSubview(strip)
        for label in [title, repeatedTitle] {
            label.backgroundColor = .clear; label.isOpaque = false
            strip.addSubview(label)
        }
        isAccessibilityElement = true
        repeatedTitle.isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, font: UIFont, color: UIColor, reduceMotion: Bool, centersShortTitles: Bool,
                scrollSpeed: CGFloat, scrollPause: Double) {
        let changed = title.text != text || title.font != font || self.reduceMotion != reduceMotion
            || self.centersShortTitles != centersShortTitles || self.scrollSpeed != scrollSpeed || self.scrollPause != scrollPause
        for label in [title, repeatedTitle] { label.text = text; label.font = font; label.textColor = color }
        accessibilityLabel = text
        self.reduceMotion = reduceMotion
        self.centersShortTitles = centersShortTitles
        self.scrollSpeed = scrollSpeed
        self.scrollPause = scrollPause
        if changed {
            textWidth = ceil(title.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: font.lineHeight)).width)
            lastWidth = -1
            invalidateIntrinsicContentSize(); setNeedsLayout()
        }
    }
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: ceil(title.font.lineHeight)) }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        strip.layer.removeAnimation(forKey: "workTitleScroll")
        strip.transform = .identity
        let scrolls = textWidth > bounds.width + 1 && !reduceMotion
        title.textAlignment = centersShortTitles && !scrolls ? .center : .left
        let distance = textWidth + 36
        strip.frame = CGRect(x: 0, y: 0, width: scrolls ? distance + textWidth : bounds.width, height: bounds.height)
        title.frame = CGRect(x: 0, y: 0, width: scrolls ? textWidth : bounds.width, height: bounds.height)
        repeatedTitle.frame = CGRect(x: distance, y: 0, width: textWidth, height: bounds.height)
        repeatedTitle.isHidden = !scrolls
        guard scrolls else { return }
        let travel = Double(distance / scrollSpeed)
        let duration = travel + scrollPause
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -distance, -distance]
        animation.keyTimes = [0, NSNumber(value: travel / duration), 1]
        animation.beginTime = strip.layer.convertTime(CACurrentMediaTime(), from: nil) + 1.8
        animation.duration = duration
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        strip.layer.add(animation, forKey: "workTitleScroll")
    }
}
