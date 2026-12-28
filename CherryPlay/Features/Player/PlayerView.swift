import SwiftUI
import UIKit
import AVFoundation
import PDFKit
import Speech
import Translation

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
    case sleepTimer, skin, subtitleAppearance, addToPlaylist(UUID), editSubtitle(PlaybackStore.SubtitleEdit)
    case translateAudio(UUID)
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

private enum PlayerSidePage: CGFloat {
    case information = 1, queue = -1
}

private enum PlayerSwipe {
    case openSide, closeSide
}

// 紧凑菜单等入口使用无动画事务，原生底部面板可使用系统过渡。
var playerPopupTransaction: Transaction {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    return transaction
}

/// 同一块安全区内分配封面、字幕与控制，横屏再分配左右栏。
nonisolated struct PlayerViewportLayout {
    let size: CGSize

    var metrics: AppLayout.Metrics { .init(containerSize: size) }

    func portraitSpace(_ points: CGFloat) -> CGFloat {
        // 安全区与导航容器可额外占用一行高度；基准附近先由弹性留白吸收差异。
        let referenceHeight = AppLayout.Metrics.referenceSafeHeight - AppLayout.interactionHeight
        let heightScale = min(1, max(0.70, size.height / referenceHeight))
        return points * min(metrics.visualScale, heightScale)
    }

    var portraitSideInset: CGFloat { metrics.visual(16) }
    var portraitContentWidth: CGFloat { max(0, size.width - 2 * portraitSideInset) }
    var portraitSubtitleReserve: CGFloat { AppLayout.interactionHeight + portraitSpace(20) }

    func portraitCoverWidth(titleHeightGrowth: CGFloat) -> CGFloat {
        // 旧版预留的 388pt 中，控制和文字占固定预算，其余留白可随高度缩减。
        let coverHeight = max(0, size.height - 260 - portraitSpace(128) - titleHeightGrowth)
        return min(max(0, size.width - 2 * metrics.visual(24)), 396, coverHeight * 4 / 3)
    }

    var subtitleAReadingTop: CGFloat {
        let artworkBoundary = size.height * 0.38
        let readingHeight = max(0, size.height - artworkBoundary - portraitSubtitleReserve)
        return artworkBoundary + max(0, readingHeight * 0.26 - portraitSpace(12))
    }

    var subtitleBReadingInset: CGFloat {
        min(portraitSpace(184), max(0, (size.height - 280) / 2))
    }

    func portraitBottomCaptionFocus(lineHeight: CGFloat) -> CGFloat {
        let lastReadableCenter = size.height - portraitSubtitleReserve - lineHeight / 2
        return max(lineHeight / 2, min(size.height * 0.75 + portraitSpace(28), lastReadableCenter))
    }

    var studyReadingWidth: CGFloat {
        let horizontalReserve = min(224, max(32, size.width - 320))
        return min(540, max(0, size.width - horizontalReserve))
    }

    var normalLandscapeColumns: (artwork: CGFloat, controls: CGFloat) {
        let width = max(0, size.width - 48)
        let half = width / 2
        let minimumButtons = 7 * AppLayout.interactionHeight
        let controls = max(half, min(minimumButtons, width - min(192, half)))
        return (width - controls, controls)
    }
}

struct PlayerView: View {
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(AppTheme.storageKey) private var appearance: AppAppearance = .day
    @AppStorage(PlaybackStore.speakerProtectionKey) private var protectsDeviceSpeaker = true
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @AppStorage(PlayerCoverTint.preferenceKey) private var usesCoverColors = true
    @AppStorage(ArtworkPrivacy.key) private var hidesArtwork = false
    @AppStorage(ArtworkPrivacy.playerKey) private var hidesPlayerArtwork = false
    @AppStorage(PlaybackDefaultPreferences.hidePortraitTitleKey) private var hidesPortraitTitle = false
    var openStory: ((UUID) -> Void)? = nil
    let closePlayer: () -> Void
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var appTheme
    // 日夜切换按钮读取全局外观，固定主题只在播放器内生效。
    private var theme: AppTheme { usesCoverColors ? appTheme : .night }
    @Environment(\.appLayout) private var layout
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(PlaybackDefaultPreferences.subtitleHighlightFollowsCoverKey) private var subtitleHighlightFollowsCover = false
    @AppStorage(PlaybackDefaultPreferences.subtitleLineSpacingKey) private var subtitleLineSpacing = 0
    @AppStorage(PlayerStyle.normal.subtitleFontSizeKey) private var normalSubtitleSize = 0
    @AppStorage(PlayerStyle.subtitles.subtitleFontSizeKey) private var subtitleASize = 0
    @AppStorage(PlayerStyle.subtitlesB.subtitleFontSizeKey) private var subtitleBSize = 0
    @AppStorage(PlayerStyle.subtitlesC.subtitleFontSizeKey) private var subtitleCSize = 0
    @AppStorage(PlayerStyle.call.subtitleFontSizeKey) private var faceTimeSubtitleSize = 0
    @AppStorage(PlayerStyle.normal.subtitleAppearanceKey) private var normalSubtitleAppearance: PlayerSubtitleAppearance?
    @AppStorage(PlayerStyle.subtitles.subtitleAppearanceKey) private var subtitleAAppearance: PlayerSubtitleAppearance?
    @AppStorage(PlayerStyle.subtitlesB.subtitleAppearanceKey) private var subtitleBAppearance: PlayerSubtitleAppearance?
    @AppStorage(PlayerStyle.subtitlesC.subtitleAppearanceKey) private var subtitleCAppearance: PlayerSubtitleAppearance?
    @AppStorage(PlayerStyle.call.subtitleAppearanceKey) private var faceTimeSubtitleAppearance: PlayerSubtitleAppearance?
    private enum PlayerMenuPage: Equatable { case main, subtitleSizes, colors, floatingSubtitles, floatingAlignment(FloatingSubtitleStyle.Width), effects }
    @State private var playerMenuPage: PlayerMenuPage = .main
    @AppStorage("player.fallingPetals") private var legacyPetals = false
    @AppStorage("player.visualEffect") private var savedEffect: String?

    private var visualEffect: PlayerVisualEffect {
        if savedEffect == "rain" || savedEffect == "drizzle" || savedEffect == "lightDrizzle" {
            return .sparseRain
        }
        guard let savedEffect else { return legacyPetals ? .petals : .off }
        return PlayerVisualEffect(rawValue: savedEffect) ?? .off
    }

    private var supportsVisualEffects: Bool {
        player.videoPlayer == nil && style != .subtitlesC && readingDocument == nil
    }

    @ViewBuilder private var effectOverlay: some View {
        if visualEffect != .off && supportsVisualEffects && style == activeStyle && !showingSidePage && artworkDraft == nil {
            PlayerEffectOverlay(effect: visualEffect)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var savedSubtitleAppearance: PlayerSubtitleAppearance {
        let stored: PlayerSubtitleAppearance?
        let legacySize: Int
        switch style {
        case .normal: (stored, legacySize) = (normalSubtitleAppearance, normalSubtitleSize)
        case .subtitles: (stored, legacySize) = (subtitleAAppearance, subtitleASize)
        case .subtitlesB: (stored, legacySize) = (subtitleBAppearance, subtitleBSize)
        case .subtitlesC: (stored, legacySize) = (subtitleCAppearance, subtitleCSize)
        case .call: (stored, legacySize) = (faceTimeSubtitleAppearance, faceTimeSubtitleSize)
        }
        return stored ?? PlayerSubtitleAppearance(size: legacySize, spacing: subtitleLineSpacing,
                                                  followsCover: subtitleHighlightFollowsCover)
    }

    private func saveSubtitleAppearance(_ appearance: PlayerSubtitleAppearance, for target: PlayerStyle) {
        switch target {
        case .normal: normalSubtitleAppearance = appearance
        case .subtitles: subtitleAAppearance = appearance
        case .subtitlesB: subtitleBAppearance = appearance
        case .subtitlesC: subtitleCAppearance = appearance
        case .call: faceTimeSubtitleAppearance = appearance
        }
    }
    @ScaledMetric(relativeTo: .title2) private var fullScreenSubtitleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .title3) private var standardSubtitleScale: CGFloat = 1

    private var subtitleFontSize: CGFloat {
        renderedSubtitleSize(previewsSubtitleAppearance ? sizeDraft ?? savedSubtitleAppearance.size : savedSubtitleAppearance.size)
    }

    private func renderedSubtitleSize(_ size: Int) -> CGFloat {
        let selected = PlaybackDefaultPreferences.normalizedSubtitleFontSize(size)
        let fullScreen = style.usesSubtitleLayout
        let dynamicScale = fullScreen ? fullScreenSubtitleScale : standardSubtitleScale
        if selected != 0 { return min(style == .call ? 28 : 32, CGFloat(selected) * dynamicScale) }
        return min(28, layout.text(fullScreen ? 22 : 20, minimum: 18, dynamicScale: dynamicScale))
    }
    @ScaledMetric(relativeTo: .title2) private var trackTitleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var workTitleScale: CGFloat = 1
    private let portraitTrackTitleSize: CGFloat = 18
    private var defaultTrackTitleFontSize: CGFloat {
        layout.text(portraitTrackTitleSize, minimum: 16, dynamicScale: trackTitleScale)
    }
    private var workTitleFontSize: CGFloat { layout.text(15, minimum: 13) }
    @AppStorage(PlaybackSeekPreferences.backwardKey) private var savedBackwardSeconds = 10
    @AppStorage(PlaybackSeekPreferences.forwardKey) private var savedForwardSeconds = 10
    private var backwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedBackwardSeconds) ? savedBackwardSeconds : 10 }
    private var forwardSeconds: Int { PlaybackSeekPreferences.options.contains(savedForwardSeconds) ? savedForwardSeconds : 10 }
    @AppStorage(PlaybackDefaultPreferences.playerStyleKey) private var defaultPlayerStyle: PlayerStyle = .normal
    private var subtitleDefaults = PlayerSubtitleDefaults()
    @AppStorage(PlaybackDefaultPreferences.faceTimeHeaderFollowsControlsKey) private var faceTimeHeaderFollowsControls = false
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
    @State private var sizeDraft: Int?
    @State private var spacingDraft: Int?
    @State private var followsCoverDraft: Bool?
    @State private var workPanel: PlayerWorkPanel?
    @State private var readingDocument: URL?
    @State private var showingSidePage = false
    @State private var leavesSidePageForStory = false
    @State private var sidePageMounted = false
    @State private var sidePosition = PlayerSlidePosition()
    @State private var sidePage: PlayerSidePage = .queue
    @State private var sideInformationWorkID: UUID?
    private var sideDirection: CGFloat { sidePage.rawValue }
    private let pageSwipeStartDistance: CGFloat = 16
    private let closeSidePageStartDistance: CGFloat = 12
    @State private var fadingStyle: PlayerStyle?
    @State private var styleFadeOpacity = 0.0
    @State private var activeSwipe: PlayerSwipe?
    @State private var settlingMode = false
    @State private var sideOpensOnAppear = false
    @State private var settlingSidePage = false
    @State private var scrubbingPlayerProgress = false
    @GestureState private var pageGestureActive = false
    @Environment(\.accessibilityReduceMotion) private var reducePageMotion
    @State private var subtitleVisibilityOverride: Bool?
    @State private var subtitleLayoutOverrides: [PlayerStyle: PlaybackSubtitlePreference] = [:]
    @State private var showingPlayerMenu = false
    private var playerMenuPresentation: Binding<Bool> {
        Binding {
            style == activeStyle && showingPlayerMenu
        } set: { presented in
            guard style == activeStyle else { return }
            showingPlayerMenu = presented
        }.transaction(playerPopupTransaction)
    }
    private enum FloatingSubtitleAction { case start(FloatingSubtitleStyle), stop }
    @State private var pendingFloatingSubtitles: FloatingSubtitleAction?
    @State private var panelAfterMenu: PlayerPanel?
    @Environment(\.floatingSubtitlesEnabled) private var floatingSubtitlesEnabled
    @Environment(\.setFloatingSubtitleStyle) private var setFloatingSubtitleStyle
    @State private var windowScene: UIWindowScene?
    @State private var artworkDraft: PlayerArtworkPlacement?
    @State private var editingArtworkWorkID: UUID?
    @State private var editingArtworkKey: String?
    @State private var artworkSaveError: String?
    @State private var artworkCharacterSelection: (workID: UUID, characters: [PlayerArtworkCharacter])?
    @State private var resolvedLocalArtwork: (request: LocalArtworkReference, url: URL?)?
    @State private var defaultArtworkSize: CGSize?

    @State private var subtitleModeNotice: (id: UUID, title: String)?

    private var showSubtitles: Bool {
        get { subtitleVisibilityOverride ?? (subtitleDefaults.mode(for: activeStyle) != .off) }
        nonmutating set { subtitleVisibilityOverride = newValue }
    }
    private var activeSubtitleLayout: PlaybackSubtitlePreference {
        let mode = subtitleLayoutOverrides[style] ?? subtitleDefaults.mode(for: style)
        if landscape && (mode == .centeredMultiple || mode == .leftAlignedMultiple) { return .multiple }
        return mode == .off ? style.standardSubtitles : mode
    }
    private var usesMultilineSubtitles: Bool {
        activeSubtitleLayout == .multiple || activeSubtitleLayout == .centeredMultiple || activeSubtitleLayout == .leftAlignedMultiple
    }

    private var usesSkinPanel: Bool { !landscape }
    private var showsDefaultTitle: Bool { artworkDraft == nil && !hidesPortraitTitle }
    private var landscape: Bool { verticalSizeClass == .compact }
    private var isPortraitStyleA: Bool { style == .subtitles && !landscape }
    private var controlsVisible: Bool { style == .normal ? (normalControlsVisible || readingDocument != nil) && artworkDraft == nil : (style.usesSubtitleLayout ? subtitleControlsVisible : faceTimeControlsVisible) }

    private var sidePageStoryAction: ((UUID) -> Void)? {
        openStory.map { action in
            { workID in
                guard canOpenSideStory else { return }
                leavesSidePageForStory = true
                action(workID)
            }
        }
    }

    private var canOpenSideStory: Bool {
        showingSidePage && !settlingSidePage && !pageGestureActive && activeSwipe == nil
    }

    var body: some View {
        GeometryReader { safeGeometry in
            GeometryReader { viewport in
                playerPages(size: viewport.size, insets: safeGeometry.safeAreaInsets)
            }
            .ignoresSafeArea(.container, edges: .horizontal)
        }
        .background { playerPagingBackground }
        .playerAppearance(ink)
        .environment(\.usesNeutralPlayerControls, coverToolbarInk != nil)
        .environment(\.usesThemeColorsForSubtitleGlow, coverColors.isEmpty)
        .opacity(isReadyToPresent ? 1 : 0)
        .allowsHitTesting(isReadyToPresent)
        .accessibilityHidden(!isReadyToPresent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: isReadyToPresent)
        .task(id: subtitleModeNotice?.id) {
            guard subtitleModeNotice != nil else { return }
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            subtitleModeNotice = nil
        }
        .task(id: coverColorSource) {
            if let source = coverColorSource {
                let colors = await BoxPickArtworkGlass.spatialColors(source.url)
                guard !Task.isCancelled, source == coverColorSource else { return }
                loadedCoverColors = colors
            } else {
                loadedCoverColors = []
            }
            guard !Task.isCancelled else { return }
            isReadyToPresent = true
        }
    }

    private func playerPages(size: CGSize, insets: EdgeInsets) -> some View {
        let width = size.width
        let safeSize = CGSize(width: max(0, width - insets.leading - insets.trailing), height: size.height)
        return ZStack {
            playerScreen
                .safeAreaPadding(.leading, insets.leading)
                .safeAreaPadding(.trailing, insets.trailing)
                .frame(width: width, height: size.height)
                .background { playerPagingBackground }
                .modifier(PlayerPageOffset(position: sidePosition, width: width, pageIndex: 0, direction: sideDirection))
                .modifier(PlayerPageSwipeModifier(onSidePage: false, width: width, playerView: self))
                .allowsHitTesting(!showingSidePage && !settlingSidePage && !settlingMode)
                .accessibilityHidden(showingSidePage)
            if sidePageMounted {
                Group {
                    if sidePage == .information {
                        if let id = sideInformationWorkID {
                            WorkInformationSheet(workID: id, playerPage: PlayerInformationPage(
                                ink: ink, landscape: landscape,
                                close: closeSidePage, openStory: sidePageStoryAction
                            ))
                                .id(id)
                        } else {
                            Button("返回播放器", action: closeSidePage)
                        }
                    } else {
                        PlaybackQueueView(openStory: sidePageStoryAction, closePage: closeSidePage, allowsStoryTap: canOpenSideStory,
                           alignsWithPlayerTopBar: style == .normal && !landscape,
                           coverColors: coverColors)
                    }
                }
                .safeAreaPadding(.leading, insets.leading)
                .safeAreaPadding(.trailing, insets.trailing)
                .frame(width: width, height: size.height)
                .background { playerPagingBackground }
                .modifier(PlayerPageOffset(position: sidePosition, width: width, pageIndex: 1, direction: sideDirection))
                .modifier(PlayerPageSwipeModifier(onSidePage: true, width: width, playerView: self))
                .allowsHitTesting(showingSidePage && !settlingSidePage)
                .accessibilityHidden(!showingSidePage)
                .transition(.identity)
                .onAppear {
                    guard sideOpensOnAppear else { return }
                    sideOpensOnAppear = false
                    settleSidePage(open: true)
                }
            }
        }
        .environment(\.appLayout, AppLayout.Metrics(containerSize: safeSize))
        .frame(width: width, height: size.height)
        .background { playerPagingBackground }
        .overlay(alignment: .top) {
            if !landscape && style != .call && artworkDraft == nil && readingDocument == nil {
                pageIndicator
                    .frame(height: AppLayout.interactionHeight)
                    .opacity(controlsVisible || showingSidePage ? 1 : 0)
                    .accessibilityHidden(!controlsVisible && !showingSidePage)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear {
            guard leavesSidePageForStory else { return }
            leavesSidePageForStory = false
            finishSidePresentation(open: false)
        }
        .onChange(of: pageGestureActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                guard !pageGestureActive else { return }
                cancelPageSwipe()
            }
        }
    }

    private var playerPagingBackground: some View {
        PlayerBackdrop(style: .normal, landscape: landscape, coverColors: coverColors, plainNightFallback: true)
    }

    private var pageIndicator: some View {
        let selected = showingSidePage ? (sidePage == .information ? 0 : 2) : 1
        return HStack(spacing: layout.visual(5)) {
            ForEach(0..<3) { page in
                Capsule()
                    .fill(page == selected ? playerAccent : playerAccent.opacity(0.36))
                    .frame(width: layout.visual(page == selected ? 11 : 4), height: layout.visual(4))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showingSidePage ? (sidePage == .information ? "作品资料" : "播放队列") : style.title)
        .accessibilityValue("第 \(selected + 1) 页，共 3 页")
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
            .overlay {
                if (landscape || page != .call), let notice = subtitleModeNotice {
                    Text(notice.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(!usesCoverColors ? theme.palette.primaryText : playerAccent)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .modifier(PlayerControlGlass(radius: 22))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .environment(\.subtitleHighlightColor, view.subtitleHighlightColor)
            .environment(\.subtitleLineSpacing, view.resolvedSubtitleLineSpacing)
            .environment(\.hidesPlayerArtwork, page != .call && hidesPlayerArtwork)
    }

    private var ink: PlayerColors {
        PlayerColors(theme: theme, inPlayer: true, coverColors: coverColors, usesCoverColors: usesCoverColors)
    }
    private var usesRoseBackdrop: Bool { ink.usesDaytimePlayerColors }
    private var coverToolbarInk: Color? { ink.coverToolbarInk }
    private var playerAccent: Color { ink.accent }
    private var playGlyph: Color {
        if !usesCoverColors { return theme.palette.backgroundTop }
        if usesRoseBackdrop { return DaytimePlayerColors.controlInk }
        return coverToolbarInk != nil ? .white : Color(white: 0.16)
    }
    private var playerSymbolColor: Color? { ink.toolSymbol }
    private var playerToolOutline: Color? { ink.toolOutline }

    private struct CoverColorSource: Equatable {
        let url: URL
        let revision: UInt64?
    }

    @State private var isReadyToPresent = false
    @State private var loadedCoverColors: [Color] = []

    private var coverColorSource: CoverColorSource? {
        guard let url = player.currentTrack?.coverURL else { return nil }
        return CoverColorSource(url: url, revision: player.artworkSourceRequest?.mediaRevision)
    }

    private var coverColors: [Color] {
        guard usesCoverColors, coverColorSource != nil,
              loadedCoverColors.count == 9 else { return [] }
        return loadedCoverColors
    }

    private var previewsSubtitleAppearance: Bool {
        panel == .subtitleAppearance && style == activeStyle
    }

    private var resolvedSubtitleLineSpacing: CGFloat? {
        let saved = savedSubtitleAppearance.spacing
        let spacing = previewsSubtitleAppearance ? spacingDraft ?? saved : saved
        return style == .call || spacing == 0 ? nil : CGFloat(spacing)
    }

    private var coverSubtitleColor: Color? {
        guard coverColorSource != nil else { return nil }
        return PlayerCoverTint.highlight(from: loadedCoverColors, theme: theme)
    }

    private var subtitleHighlightColor: Color? {
        let saved = savedSubtitleAppearance.followsCover
        let followsCover = previewsSubtitleAppearance ? followsCoverDraft ?? saved : saved
        return followsCover ? coverSubtitleColor : nil
    }

    private var playerPageContent: some View {
        ZStack {
            PlayerBackdrop(style: style, landscape: landscape, coverColors: coverColors)
            if let track = player.currentTrack {
                if style == .subtitles {
                    SubtitleCoverBackground(url: selectedArtworkURL, landscape: landscape, placement: artworkDraft ?? savedArtworkPlacement,
                                            fallbackURLs: artworkFallbackURLs, softensPortraitEdge: artworkDraft == nil)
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
                if style != .normal {
                    effectOverlay.ignoresSafeArea()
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
                                .padding(.top, landscape ? 54 : PlayerViewportLayout(size: geometry.size).portraitSpace(76))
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

    private func canStartPageSwipe(_ motion: CGPoint, onSidePage: Bool) -> Bool {
        guard !landscape, abs(motion.x) > abs(motion.y) * 1.25 else { return false }
        if onSidePage { return motion.x * sideDirection < 0 }
        return (motion.x < 0 || player.currentTrack != nil) && artworkDraft == nil && readingDocument == nil
            && panel == nil && !showingPlayerMenu && !scrubbingPlayerProgress
            && !(style == .subtitlesB && player.isHoldingTemporaryDoubleSpeed)
    }

    private struct PlayerPageSwipeModifier: ViewModifier {
        let onSidePage: Bool
        let width: CGFloat
        let playerView: PlayerView

        func body(content: Content) -> some View {
            if #available(iOS 18, *) {
                content.gesture(HorizontalPlayerPan(
                    accepts: { playerView.canStartPageSwipe($0, onSidePage: onSidePage) },
                    changed: { playerView.updatePageSwipe($0, onSidePage: onSidePage, width: width) },
                    ended: { playerView.endPageSwipe($0, projected: $0 + $1 * 0.2, velocity: $1, width: width) },
                    cancelled: { playerView.cancelPageSwipe() }
                ))
            } else {
                content.simultaneousGesture(playerView.pageSwipe(onSidePage: onSidePage, width: width))
            }
        }
    }

    private func pageSwipe(onSidePage: Bool, width: CGFloat) -> some Gesture {
        let minimumDistance = onSidePage ? closeSidePageStartDistance : pageSwipeStartDistance
        return DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .updating($pageGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                let motion = CGPoint(x: value.translation.width, y: value.translation.height)
                guard activeSwipe != nil || canStartPageSwipe(motion, onSidePage: onSidePage) else { return }
                updatePageSwipe(value.translation.width, onSidePage: onSidePage, width: width)
            }
            .onEnded { value in
                endPageSwipe(value.translation.width, projected: value.predictedEndTranslation.width,
                             velocity: value.velocity.width, width: width)
            }
    }

    private func updatePageSwipe(_ x: CGFloat, onSidePage: Bool, width: CGFloat) {
        guard width > 0, !settlingSidePage, !settlingMode else { return }
        let startDistance = onSidePage ? closeSidePageStartDistance : pageSwipeStartDistance
        if activeSwipe == nil {
            guard abs(x) >= startDistance else { return }
            guard showingSidePage == onSidePage,
                  canStartPageSwipe(CGPoint(x: x, y: 0), onSidePage: onSidePage) else { return }
            if !onSidePage { prepareSidePage(x > 0 ? .information : .queue) }
            activeSwipe = onSidePage ? .closeSide : .openSide
            if !onSidePage && !reducePageMotion { sidePageMounted = true }
        }
        guard !reducePageMotion else { return }
        let direction = onSidePage ? -sideDirection : sideDirection
        let progress = min(1, max(0, (x * direction - startDistance) / width))
        sidePosition.progress = onSidePage ? 1 - progress : progress
    }

    private func endPageSwipe(_ x: CGFloat, projected: CGFloat, velocity: CGFloat, width: CGFloat) {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        let opening = swipe == .openSide
        let direction = opening ? sideDirection : -sideDirection
        let distance = x * direction
        let startDistance = opening ? pageSwipeStartDistance : closeSidePageStartDistance
        let completes = distance >= startDistance + width * 0.22
            || (distance >= 34 && projected * direction > startDistance + width * 0.30)
        settleSidePage(open: completes ? opening : !opening, velocity: velocity * sideDirection / max(width, 1))
    }

    private func cancelPageSwipe() {
        guard let swipe = activeSwipe else { return }
        activeSwipe = nil
        settleSidePage(open: swipe == .closeSide)
    }

    @ViewBuilder private func playerPanelContent(_ panel: PlayerPanel) -> some View {
        switch panel {
        case .sleepTimer:
            sleepTimerPanel
        case .skin:
            skinPanel
        case .subtitleAppearance:
            subtitleAppearancePanel
        case .translateAudio(let trackID):
            if #available(iOS 26, *), let track = player.subtitleTimingTrack, track.id == trackID {
                AudioSubtitleTranslationPanel(track: track)
            }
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

    private var toolbarLocked: Bool { !fullScreenControlsCanHide }

    private func toggleControls() {
        guard style == .call || !toolbarLocked else { return }
        if style == .normal { normalControlsVisible.toggle() }
        else if style.usesSubtitleLayout {
            subtitleControlsVisible.toggle()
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
            PlayerRotationButton(windowScene: windowScene, symbolColor: playerSymbolColor, usesSubtitleGlass: true)
        } else {
            Button(action: closePlayer) { subtitleGlassIcon("chevron.down") }
                .accessibilityLabel("收起播放器")
        }
    }

    private let subtitlePlaybackButtonHeight = AppLayout.interactionHeight
    private let subtitlePlaybackVerticalPadding: CGFloat = 4

    @ViewBuilder private func subtitleGlassIcon(_ symbol: String, size: CGFloat = 52, sharedGlass: Bool = false,
                                   matchesPlaybackHeight: Bool = false) -> some View {
        let diameter = layout.visual(matchesPlaybackHeight
            ? subtitlePlaybackButtonHeight + 2 * subtitlePlaybackVerticalPadding
            : (landscape ? 44 : size))
        let hitSize = max(AppLayout.interactionHeight, diameter)
        let icon = Image(systemName: symbol)
            .font(.system(size: layout.symbol(14), weight: layout.prefersLighterInk ? .medium : .semibold))
        let usesLegacyCallMenuInk = symbol == "ellipsis" && style == .call && !landscape && ink.nightCover
        let defaultInk = symbol == "chevron.down" && usesRoseBackdrop ? DaytimePlayerColors.primary : playerAccent
        let symbolInk = usesLegacyCallMenuInk ? theme.palette.accent : defaultInk
        if sharedGlass {
            icon.frame(maxWidth: .infinity)
                .frame(height: hitSize)
                .foregroundStyle(symbolInk)
                .contentShape(Rectangle())
        } else {
            icon.frame(width: diameter, height: diameter)
                .modifier(PlayerControlGlass(radius: diameter / 2))
                .foregroundStyle(symbolInk)
                .frame(width: hitSize, height: hitSize)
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
        let fullHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
        let readingLift = isPortraitStyleA ? SubtitleCoverBackground.portraitLift(for: fullHeight) + 20 : 0
        let centersMultiline = isLandscapeB || (isPortraitB && activeSubtitleLayout == .centeredMultiple)
        let usesSideColumn = landscape && !isStyleB
        let sideColumnControlWidth = max(0, geometry.size.width * 0.56 - 16)
        let viewport = PlayerViewportLayout(size: geometry.size)
        let screenHeight = geometry.size.height
        let readingTop: CGFloat = isStyleB
            ? (isPortraitB ? viewport.subtitleBReadingInset : 72)
            : (landscape ? 0 : viewport.subtitleAReadingTop)
        let sideInset = isLandscapeB ? min(128, max(68, (geometry.size.width - 320) / 2)) : viewport.portraitSideInset
        let readingBottom = isLandscapeB ? 12 : readingTop
        let showsReading = isStyleB ? showsInlineSubtitles : showSubtitles
        let usesSingleCaption = isStyleB && !usesMultilineSubtitles
        let currentFocus = screenHeight * (landscape ? 0.78 : 0.75)
        let lineHeight = UIFont.systemFont(ofSize: subtitleFontSize, weight: .medium).lineHeight
        let landscapeCaptionDrop = (screenHeight + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom) * 0.036
        let bottomFocus = landscape ? min(currentFocus + 46 + landscapeCaptionDrop, screenHeight - 24)
            : viewport.portraitBottomCaptionFocus(lineHeight: lineHeight)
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
                                    locatorBottomInset: landscape ? 16 : viewport.portraitSubtitleReserve, reservesControls: true,
                                    usesLightInk: usesRoseBackdrop, usesSoftSubtitleGlow: true, scaledFontSize: subtitleFontSize,
                                    subtitleGlowScale: subtitleGlowScale,
                                    reservedBottom: landscape ? 16 : nil,
                                    controlsBottomInset: viewport.portraitSubtitleReserve,
                                    singleTopInset: isLandscapeB ? 4 : AppLayout.browserToolHitSize + viewport.portraitSpace(16),
                                    singleCaptionBottomY: captionBottom)
                        .modifier(CoverSpeedHold(allowsPageSwipe: true))
                        .id(centersSingleCaption)
                        .transition(.opacity)
                } else {
                    FullScreenSubtitles(locatorTrailingInset: usesSideColumn ? max(0, geometry.safeAreaInsets.trailing - 8) : 0,
                                        onToggleControls: toggleControls,
                                        centersReadingPosition: isStyleB,
                                        captionAlignment: isStyleB ? (centersMultiline ? .center : .left) : nil,
                                        fontSizeOverride: subtitleFontSize,
                                        focusY: isPortraitStyleA ? viewport.portraitSpace(12) : nil,
                                        centersCueAtFocus: isLandscapeB,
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
                .padding(.bottom, isStyleB ? (usesSingleCaption ? 0 : readingBottom) : (landscape ? 0 : viewport.portraitSubtitleReserve))
                .padding(.leading, usesSingleCaption ? 0 : (usesSideColumn ? geometry.size.width * 0.57 : sideInset))
                // 横屏只把阅读区延伸至右侧安全区，文字仍离物理屏幕边缘16点。
                .padding(.trailing, usesSingleCaption ? 0 : (usesSideColumn ? 8 - geometry.safeAreaInsets.trailing : sideInset))
                .offset(y: -readingLift)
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
                               height: usesSideColumn || !showsReading ? screenHeight : max(0, readingTop - readingLift))
                }.buttonStyle(.plain)
                    .modifier(CoverSpeedHold(allowsPageSwipe: isStyleB))
                    .accessibilityLabel(subtitleControlsVisible ? "隐藏标题和播放栏" : "显示标题和播放栏")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if isPortraitB && showsReading && !usesSingleCaption {
                subtitleToggleZone(width: geometry.size.width, height: readingTop)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if isLandscapeB {
                landscapeToolbar(width: geometry.size.width)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
                .zIndex(2)
            } else {
                VStack {
                    Group {
                        if player.currentTrack != nil {
                            if usesSideColumn {
                                landscapeSubtitleATools(width: sideColumnControlWidth)
                            } else {
                                subtitleTopBar(width: viewport.portraitContentWidth)
                            }
                        }
                    }
                    .opacity(subtitleControlsVisible && artworkDraft == nil ? 1 : 0)
                    .allowsHitTesting(subtitleControlsVisible && artworkDraft == nil)
                    Spacer(minLength: 0)
                    Group {
                        if usesSideColumn {
                            landscapeSubtitleATransport
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        else { subtitlePlaybackRow(portraitViewport: viewport) }
                    }
                        .opacity(artworkDraft == nil && subtitleControlsVisible ? 1 : 0)
                        .allowsHitTesting(subtitleControlsVisible)
                }
                .frame(width: usesSideColumn ? sideColumnControlWidth : viewport.portraitContentWidth)
                .frame(maxWidth: .infinity, alignment: usesSideColumn ? .leading : .center)
                .padding(.leading, usesSideColumn ? 16 : 0)
                .padding(.top, usesSideColumn ? 8 : viewport.portraitSpace(8))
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

    private func landscapeSubtitleATools(width: CGFloat) -> some View {
        let controlSize = AppLayout.browserToolHitSize
        let separation: CGFloat = 14
        let buttonWidth = AppLayout.interactionHeight
        let availableWidth = max(0, width - 2 * (controlSize + separation))
        let spacing = min(6, max(0, (availableWidth - 4 * buttonWidth - 8) / 3))
        let toolsWidth = 4 * buttonWidth + 3 * spacing + 8
        return landscapeToolRow(width: width, requiredWidth: toolsWidth + 2 * (controlSize + separation)) {
            HStack(spacing: separation) {
                landscapeRotationButton()
                HStack(spacing: spacing) {
                    PlayerSleepTimerButton { panel = .sleepTimer }
                    landscapeSubtitleAppearanceButton
                    defaultSubtitleButton()
                    landscapeSubtitleSkinButton
                }
                .padding(4)
                .modifier(PlayerControlGlass(radius: layout.visual(26)))
                landscapeSubtitleQueueButton
            }
            .font(.system(size: layout.symbol(17)))
            .foregroundStyle(playerAccent)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var landscapeSubtitleATransport: some View {
        HStack(spacing: 12) {
            landscapeSubtitlePlaybackButtons
        }
        .font(.system(size: layout.symbol(17)))
        .foregroundStyle(playerAccent)
        .buttonStyle(.plain)
        .padding(4)
        .modifier(PlayerControlGlass(radius: layout.visual(26)))
    }

    private func landscapeToolbar(width: CGFloat) -> some View {
        let availableWidth = max(0, width - 32)
        let rotationWidth = AppLayout.browserToolHitSize
        let separation: CGFloat = 14
        let maximumControlsWidth = 7 * AppLayout.interactionHeight + 6 * 6 + 8
        let controlsWidth = min(maximumControlsWidth, max(0, availableWidth - 2 * (rotationWidth + separation)))
        return HStack(spacing: separation) {
            landscapeSubtitleQueueButton
            landscapeSubtitleControls(width: controlsWidth)
            landscapeRotationButton()
        }
        .frame(width: availableWidth)
    }

    private func landscapeSubtitleControls(width: CGFloat) -> some View {
        let buttonWidth = AppLayout.interactionHeight
        let spacing = min(6, max(0, (width - 7 * buttonWidth - 8) / 6))
        let requiredWidth = 7 * buttonWidth + 6 * spacing + 8
        return landscapeToolRow(width: width, requiredWidth: requiredWidth) {
            HStack(spacing: spacing) {
                landscapeSubtitleAppearanceButton
                PlayerSleepTimerButton { panel = .sleepTimer }
                landscapeSubtitlePlaybackButtons
                defaultSubtitleButton()
                landscapeSubtitleSkinButton
            }
            .font(.system(size: layout.symbol(17)))
            .foregroundStyle(playerAccent)
            .buttonStyle(.plain)
            .padding(4)
            .modifier(PlayerControlGlass(radius: layout.visual(26)))
        }
    }

    private var landscapeSubtitleQueueButton: some View {
        subtitleControl("list.bullet", label: "当前队列", action: openQueue)
            .frame(width: AppLayout.interactionHeight)
            .font(.system(size: layout.symbol(17)))
            .foregroundStyle(playerAccent)
            .buttonStyle(.plain)
            .padding(4)
            .modifier(PlayerControlGlass(radius: layout.visual(26)))
    }

    private var landscapeSubtitleAppearanceButton: some View {
        subtitleControl("textformat.size", label: "字幕样式", action: openSubtitleAppearance)
            .frame(width: AppLayout.interactionHeight)
    }

    @ViewBuilder private var landscapeSubtitlePlaybackButtons: some View {
        subtitleControl("backward.end.fill", label: "上一轨", disabled: !player.canPlayPrevious) { player.playPrevious() }
            .frame(width: AppLayout.interactionHeight)
        subtitlePlayButton(metrics: layout, diameter: layout.visual(36))
            .frame(width: AppLayout.interactionHeight)
        subtitleControl("forward.end.fill", label: "下一轨", disabled: !player.canPlayNext) { player.playNext() }
            .frame(width: AppLayout.interactionHeight)
    }

    private var landscapeSubtitleSkinButton: some View {
        subtitleControl("tshirt", label: "播放界面管理") { panel = .skin }
            .frame(width: AppLayout.interactionHeight)
    }

    private enum SubtitleStudySpace: Hashable { case portraitPage }

    @ViewBuilder private func subtitleStudyLayout(_ track: PlayingTrack) -> some View {
        if landscape {
            GeometryReader { geometry in
                let readingWidth = PlayerViewportLayout(size: geometry.size).studyReadingWidth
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
                    landscapeToolbar(width: geometry.size.width)
                        .padding(.top, 8)
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                }
            }
        } else {
            GeometryReader { page in
                let viewport = PlayerViewportLayout(size: page.size)
                let lineHeight = UIFont.systemFont(ofSize: subtitleFontSize, weight: .semibold).lineHeight
                VStack(spacing: viewport.portraitSpace(12)) {
                    subtitleTopBar(width: viewport.portraitContentWidth)
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                    if !subtitleCTitleHidden {
                        subtitleStudyHeader(track, portraitViewport: viewport)
                    }
                    VStack(spacing: 0) {
                        GeometryReader { reading in
                            let readingTop = reading.frame(in: .named(SubtitleStudySpace.portraitPage)).minY
                            let idealFocus = page.size.height / 2 - lineHeight - readingTop
                            let halfLine = min(lineHeight, reading.size.height) / 2
                            subtitleStudyReading(focusY: max(halfLine, min(idealFocus, reading.size.height - halfLine)))
                        }
                        Button(action: toggleControls) {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: AppLayout.interactionHeight + viewport.portraitSpace(lineHeight))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(fullScreenControlsCanHide)
                        .accessibilityHidden(!fullScreenControlsCanHide)
                        .accessibilityLabel(controlsVisible ? "隐藏工具栏" : "显示工具栏")
                    }
                    subtitlePlaybackRow(portraitViewport: viewport)
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible)
                        .accessibilityHidden(!controlsVisible)
                }
                .padding(.horizontal, viewport.portraitSideInset)
                .padding(.top, viewport.portraitSpace(8))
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

    private func subtitleStudyHeader(_ track: PlayingTrack, portraitViewport: PlayerViewportLayout? = nil) -> some View {
        let coverSize = portraitViewport?.portraitSpace(62) ?? 44
        let metrics = portraitViewport?.metrics ?? layout
        return HStack(spacing: metrics.visual(12)) {
            LocalArtwork(url: track.coverURL)
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: metrics.visual(10)))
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
        .accessibilityLabel("将当前音轨添加到音轨收藏夹")
        .accessibilityValue(saved ? "已添加到音轨收藏夹" : "未添加到音轨收藏夹")
        .disabled(player.currentTrackForCollection == nil)
    }


    private func selectLayout(_ target: PlayerStyle) {
        guard target != style, !settlingMode, activeSwipe == nil,
              player.currentTrack != nil, player.videoPlayer == nil, readingDocument == nil else { return }
        subtitleVisibilityOverride = showSubtitles
        if reducePageMotion {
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

    private func subtitlePlaybackRow(portraitViewport: PlayerViewportLayout? = nil) -> some View {
        let metrics = portraitViewport?.metrics ?? layout
        let circle = metrics.visual(36)
        let inset = portraitViewport?.portraitSpace(subtitlePlaybackVerticalPadding) ?? subtitlePlaybackVerticalPadding
        let usesFullScreenControls = style.usesSubtitleLayout || style == .call
        return HStack(spacing: 0) {
            PlayerRotationButton(windowScene: windowScene, symbolColor: playerSymbolColor)
                .frame(maxWidth: .infinity)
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
            subtitlePlayButton(metrics: metrics, diameter: circle)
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
                                label: showSubtitles ? "关闭字幕" : "开启字幕") {
                    if style == .subtitles { advanceSubtitleMode(from: inlineSubtitleMode) }
                    else { showSubtitles.toggle() }
                }
            }
            subtitleControl("tshirt", label: "播放界面管理") { panel = .skin }
        }
        .font(.system(size: metrics.symbol(17))).foregroundStyle(playerAccent).buttonStyle(.plain)
        .padding(.horizontal, metrics.visual(4))
        .padding(.vertical, inset)
        .modifier(PlayerControlGlass(radius: metrics.visual(26)))
    }

    private func subtitlePlayButton(metrics: AppLayout.Metrics, diameter: CGFloat) -> some View {
        Button { player.togglePlayback() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: metrics.symbol(18))).frame(width: diameter, height: diameter)
                .foregroundStyle(playGlyph)
                .background(usesRoseBackdrop ? DaytimePlayerColors.playButtonFill : playerAccent, in: Circle())
                .frame(maxWidth: .infinity).frame(height: subtitlePlaybackButtonHeight).contentShape(Rectangle())
        }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
    }

    private func subtitleControl(_ icon: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(maxWidth: .infinity).frame(height: subtitlePlaybackButtonHeight).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(disabled)
    }

    private func toggleCoverAppearance() {
        guard usesCoverColors else { return }
        appearance = appTheme == .day ? .night : .day
    }

    @ViewBuilder private func appearanceButton(toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false, sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        if usesCoverColors {
            Button(action: toggleCoverAppearance) {
                let symbol = appTheme == .day ? "moon.stars" : "sun.max"
                if usesSubtitleGlass { subtitleGlassIcon(symbol, sharedGlass: sharedGlass, matchesPlaybackHeight: matchesPlaybackHeight) }
                else {
                    RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true,
                                   hitWidth: toolHitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(appTheme == .day ? "切换夜间" : "切换日间")
        }
    }

    private var canAdjustArtwork: Bool { player.videoPlayer == nil && style != .subtitlesC && readingDocument == nil }

    private var showsAudioTranslation: Bool { !landscape }

    private var canTranslateAudio: Bool {
        if #available(iOS 26, *) { return player.subtitleTimingTrack != nil }
        return false
    }

    private var playerMenuRowCount: Int {
        switch playerMenuPage {
        case .main:
            3 + (landscape && style == .call ? 1 : 0)
                + (usesSkinPanel ? 0 : 1) + (canAdjustArtwork && !usesSkinPanel ? 1 : 0)
                + (supportsVisualEffects && !usesSkinPanel ? 1 : 0)
                + (!landscape && player.canEditSubtitles ? 1 : 0)
                + (showsAudioTranslation ? 1 : 0)
                + (style == .subtitlesC && !usesSkinPanel ? 1 : 0)
        case .subtitleSizes:
            PlaybackDefaultPreferences.subtitleFontSizeOptions.count + 1
        case .effects:
            PlayerVisualEffect.allCases.count + 1
        case .colors, .floatingSubtitles, .floatingAlignment:
            3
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
                    case .floatingSubtitles:
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .main }
                        CompactOptionRow(title: "宽屏", symbol: "pip") { playerMenuPage = .floatingAlignment(.wide) }
                        CompactOptionRow(title: "窄条", symbol: "rectangle") { playerMenuPage = .floatingAlignment(.compact) }
                    case .floatingAlignment(let width):
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .floatingSubtitles }
                        CompactOptionRow(title: "居中", symbol: "text.aligncenter") {
                            startFloatingSubtitles(FloatingSubtitleStyle(width: width, centered: true))
                        }
                        CompactOptionRow(title: "左对齐", symbol: "text.alignleft") {
                            startFloatingSubtitles(FloatingSubtitleStyle(width: width))
                        }
                    case .subtitleSizes:
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .main }
                        ForEach(PlaybackDefaultPreferences.subtitleFontSizeOptions, id: \.self) { size in
                            CompactOptionRow(title: size == 0 ? "默认字号" : "\(size) pt",
                                             selected: size == savedSubtitleAppearance.size) {
                                let saved = savedSubtitleAppearance
                                saveSubtitleAppearance(PlayerSubtitleAppearance(size: size, spacing: saved.spacing,
                                                                                followsCover: saved.followsCover), for: style)
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                    case .effects:
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .main }
                        ForEach(PlayerVisualEffect.allCases, id: \.self) { effect in
                            CompactOptionRow(title: effect.title, selected: visualEffect == effect) {
                                savedEffect = effect.rawValue
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                    case .colors:
                        CompactOptionRow(title: "返回", symbol: "chevron.left") { playerMenuPage = .main }
                        CompactOptionRow(title: "固定色", selected: !usesCoverColors) {
                            usesCoverColors = false
                            playerMenuPresentation.wrappedValue = false
                        }
                        CompactOptionRow(title: "封面色", selected: usesCoverColors) {
                            usesCoverColors = true
                            playerMenuPresentation.wrappedValue = false
                        }
                    case .main:
                        CompactOptionRow(title: "字幕繁转简", symbol: "character.bubble", selected: player.simplifiesSubtitles) {
                            player.setSimplifiesSubtitles(!player.simplifiesSubtitles)
                        }
                        if canAdjustArtwork && !usesSkinPanel { artworkEditingOption }
                        if !landscape && player.canEditSubtitles {
                            CompactOptionRow(title: "字幕修改", symbol: "pencil") {
                                guard let edit = player.beginSubtitleEdit() else { return }
                                panelAfterMenu = .editSubtitle(edit)
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                        if showsAudioTranslation {
                            CompactOptionRow(title: "机器翻译", symbol: "translate") {
                                guard #available(iOS 26, *), let track = player.subtitleTimingTrack else { return }
                                panelAfterMenu = .translateAudio(track.id)
                                playerMenuPresentation.wrappedValue = false
                            }
                            .disabled(!canTranslateAudio)
                            .accessibilityHint("需要 iOS 26 和本地音轨")
                        }
                        if landscape && style == .call {
                            CompactOptionRow(title: "通话键可隐藏", symbol: "eye.slash", selected: faceTimeButtonsFollowControls) {
                                faceTimeButtonsFollowControls.toggle()
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                        if style == .subtitlesC && !usesSkinPanel {
                            CompactOptionRow(title: "隐藏标题", symbol: "eye.slash", selected: subtitleCTitleHidden) {
                                subtitleCTitleHidden.toggle()
                                playerMenuPresentation.wrappedValue = false
                            }
                        }
                        floatingSubtitleOption
                        CompactOptionRow(title: "播放器配色", symbol: "paintpalette") { playerMenuPage = .colors }
                        if supportsVisualEffects && !usesSkinPanel {
                            CompactOptionRow(title: "画面特效", symbol: "sparkles") { playerMenuPage = .effects }
                        }
                        if !usesSkinPanel {
                            CompactOptionRow(title: "字幕字号", symbol: "textformat.size") { playerMenuPage = .subtitleSizes }
                        }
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
                        switch pending {
                        case .start(let style):
                            setFloatingSubtitleStyle(style)
                        case .stop: setFloatingSubtitleStyle(nil)
                        }
                    }
                }
            }
    }

    private func resetStyleControls() {
        showingPlayerMenu = false
        cancelArtworkEditing()
        faceTimeControlsVisible = true
        normalControlsVisible = true
        subtitleControlsVisible = true
    }

    private var showsInlineSubtitles: Bool { showSubtitles && !floatingSubtitlesEnabled }

    private var artworkEditingOption: some View {
        CompactOptionRow(title: "调整封面", symbol: "crop.rotate", action: beginArtworkEditing)
            .disabled(selectedArtworkURL == nil)
    }

    private var floatingSubtitleOption: some View {
        CompactOptionRow(title: "悬浮字幕", symbol: "pip", selected: floatingSubtitlesEnabled) {
            if floatingSubtitlesEnabled {
                pendingFloatingSubtitles = .stop
                playerMenuPresentation.wrappedValue = false
            } else {
                playerMenuPage = .floatingSubtitles
            }
        }
    }

    private func startFloatingSubtitles(_ style: FloatingSubtitleStyle) {
        pendingFloatingSubtitles = .start(style)
        playerMenuPresentation.wrappedValue = false
    }

    private func openQueue() { openSidePage(.queue) }

    private func openSidePage(_ page: PlayerSidePage) {
        guard !sidePageMounted, !settlingMode, activeSwipe == nil else { return }
        prepareSidePage(page)
        if landscape || reducePageMotion { finishSidePresentation(open: true) }
        else {
            sideOpensOnAppear = true
            sidePageMounted = true
        }
    }

    private func prepareSidePage(_ page: PlayerSidePage) {
        sidePage = page
        sideInformationWorkID = page == .information ? player.currentTrack?.workID : nil
    }

    private func closeSidePage() {
        if landscape { finishSidePresentation(open: false) }
        else { settleSidePage(open: false) }
    }

    private func settleSidePage(open: Bool, velocity: CGFloat? = nil) {
        let target: CGFloat = open ? 1 : 0
        guard !reducePageMotion, sidePageMounted, sidePosition.progress != target else {
            finishSidePresentation(open: open)
            return
        }
        settlingSidePage = true
        withAnimation(pageSlide(remaining: target - sidePosition.progress, velocity: velocity),
                      completionCriteria: .removed) {
            sidePosition.progress = target
        } completion: {
            guard settlingSidePage, sidePosition.progress == target else { return }
            finishSidePresentation(open: open)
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

    private func finishSidePresentation(open: Bool) {
        showingSidePage = open
        sidePageMounted = open
        if !open { sideInformationWorkID = nil }
        sidePosition.progress = open ? 1 : 0
        settlingSidePage = false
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

    @ViewBuilder private func subtitleTopBar(width: CGFloat) -> some View {
        if landscape {
            HStack(spacing: 4) {
                closeButton
                workInformationButton(usesSubtitleGlass: true)
                Spacer(minLength: 0)
                appearanceButton(usesSubtitleGlass: true)
                moreMenu()
            }
            .buttonStyle(.plain)
        } else {
            portraitTopBar(width: width)
        }
    }

    private func portraitTopBar(width: CGFloat) -> some View {
        let buttonCount: CGFloat = player.currentTrack == nil ? 3 : 4
        let minimumHitWidth = AppLayout.interactionHeight
        let spacing = min(layout.visual(4), max(0, (width - buttonCount * minimumHitWidth) / buttonCount))
        let hitWidth = min(layout.browserToolHitSize, max(minimumHitWidth, (width - buttonCount * spacing) / buttonCount))
        return HStack(spacing: spacing) {
            Button(action: closePlayer) {
                RosterToolIcon(symbol: "chevron.down", active: true, subdued: true, enlarged: true, hitWidth: hitWidth,
                               symbolColor: usesRoseBackdrop ? DaytimePlayerColors.primary : playerSymbolColor, outlineColor: playerToolOutline)
            }.accessibilityLabel("收起播放器")
            if let track = player.currentTrack {
                trackPlaylistHeart(track, inToolbar: true, toolHitWidth: hitWidth)
            }
            Spacer(minLength: 0)
            Button(action: openQueue) {
                RosterToolIcon(symbol: "list.bullet", active: true, subdued: true, enlarged: true,
                               hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }
            .accessibilityLabel("当前队列")
            moreMenu(toolHitWidth: hitWidth, usesRosterIcon: true)
        }
        .buttonStyle(.plain)
        .offset(y: (AppLayout.interactionHeight - layout.browserToolHitSize) / 2 - layout.visual(8))
    }

    private func showWorkInformation() {
        guard let id = player.currentTrack?.workID else { return }
        if landscape { workPanel = .information(id) }
        else { openSidePage(.information) }
    }

    private func workInformationButton(toolHitWidth: CGFloat? = nil, usesSubtitleGlass: Bool = false, sharedGlass: Bool = false, matchesPlaybackHeight: Bool = false) -> some View {
        Button {
            showWorkInformation()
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
            .frame(maxWidth: .infinity, maxHeight: landscape ? .infinity : nil, alignment: .leading)
            .opacity(showsDefaultTitle ? 1 : 0)
            .allowsHitTesting(showsDefaultTitle)
            .accessibilityHidden(!showsDefaultTitle)
    }

    private func defaultTitleText(_ track: PlayingTrack) -> some View {
        VStack(alignment: .leading, spacing: landscape ? 1 : layout.visual(4)) {
            Text(track.title)
                .font(.system(size: defaultTrackTitleFontSize, weight: layout.prefersLighterInk ? .semibold : .bold))
                .foregroundStyle(theme == .day ? DaytimePlayerColors.coverPrimaryInk : ink.trackTitle)
                .shadow(color: usesRoseBackdrop ? DaytimePlayerColors.glow.opacity(0.24) : .clear, radius: 4)
            if let workTitle = defaultPlayerWorkTitle(track) {
                PlayerWorkTitle(text: workTitle,
                                color: theme == .day ? .white : ink.secondaryText,
                                pointSize: workTitleFontSize, weight: .regular, scrollSpeed: 20, scrollPause: 10)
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
        let viewport = PlayerViewportLayout(size: geometry.size)
        let spacing = viewport.portraitSpace(8)
        let titleHeightGrowth = hidesPortraitTitle ? 0 : max(0, defaultTrackTitleFontSize - portraitTrackTitleSize) + max(0, workTitleFontSize * workTitleScale - 15)
        let artworkWidth = viewport.portraitCoverWidth(titleHeightGrowth: titleHeightGrowth)
        return VStack(spacing: spacing) {
            portraitTopBar(width: viewport.portraitContentWidth)
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
            if let readingDocument {
                documentReader(readingDocument, trackID: track.id)
            } else {
                VStack(alignment: .leading, spacing: spacing) {
                    if !hidesPortraitTitle { defaultTitle(track) }
                    defaultArtwork(width: artworkWidth)
                }
                .frame(width: artworkWidth)
                .padding(.top, spacing)
                // 字幕只在预留区内排版，切换模式不重新分配封面的位置和尺寸。
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        defaultSubtitleRegion
                            .padding(.top, -viewport.portraitSpace(19))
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
                        Button { panel = .skin } label: {
                            Image(systemName: "tshirt")
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("播放界面管理")
                    }
                    .frame(height: max(AppLayout.interactionHeight, viewport.metrics.visual(56)))
                    .foregroundStyle(playerAccent)
                    .buttonStyle(.plain)
                }
                .opacity(controlsVisible ? 1 : 0).allowsHitTesting(controlsVisible)
        }
        .padding(.horizontal, viewport.portraitSideInset)
        .padding(.top, spacing)
    }

    private func normalLandscapeLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        let columns = PlayerViewportLayout(size: geometry.size).normalLandscapeColumns
        let rowHeight = AppLayout.browserToolHitSize
        let rowSpacing: CGFloat = 8
        let contentHeight = max(0, geometry.size.height - 16)
        let contentInset: CGFloat = 16
        let minimumCoverLayoutWidth = 6 * AppLayout.browserToolDiameter
        let availableWidth = min(columns.artwork, max(columns.artwork - 2 * contentInset, minimumCoverLayoutWidth))
        let coverHeight = max(0, contentHeight - 2 * (rowHeight + rowSpacing))
        let coverWidth = min(availableWidth, coverHeight * 4 / 3)
        let buttonWidth = AppLayout.interactionHeight
        let minimumToolbarWidth = 5 * buttonWidth + 4 * 10
        let toolbarWidth = min(columns.controls, 5 * buttonWidth + 4 * 14)
        let buttonSpacing = (max(minimumToolbarWidth, toolbarWidth) - 5 * buttonWidth) / 4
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
            .frame(width: columns.artwork, height: contentHeight, alignment: .top)
            VStack(spacing: rowSpacing) {
                landscapeToolRow(width: toolbarWidth, requiredWidth: minimumToolbarWidth) {
                    HStack(spacing: 0) {
                        landscapeToolButton("list.bullet", label: "当前队列", action: openQueue)
                        Spacer(minLength: 0).frame(width: buttonSpacing + 4)
                        PlayerSleepTimerButton(toolHitWidth: buttonWidth, symbolColor: playerSymbolColor,
                                               outlineColor: playerToolOutline) { panel = .sleepTimer }
                        Spacer(minLength: 0).frame(width: buttonSpacing - 4)
                        landscapeToolButton("textformat.size", label: "字幕样式", action: openSubtitleAppearance)
                        Spacer(minLength: 0).frame(width: buttonSpacing - 4)
                        landscapeToolButton("tshirt", label: "播放界面管理") { panel = .skin }
                        Spacer(minLength: 0).frame(width: buttonSpacing + 4)
                        landscapeRotationButton()
                    }
                    .buttonStyle(.plain)
                }
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)
                if let readingDocument {
                    documentReader(readingDocument, trackID: track.id)
                } else {
                    defaultSubtitleRegion.opacity(artworkDraft == nil ? 1 : 0)
                }
                landscapeToolRow(width: toolbarWidth, requiredWidth: minimumToolbarWidth) {
                    HStack(spacing: buttonSpacing) {
                        defaultSubtitleButton(toolHitWidth: buttonWidth)
                        landscapePlaybackControls(spacing: buttonSpacing)
                        workFilesButton(toolHitWidth: buttonWidth)
                    }
                    .buttonStyle(.plain)
                }
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)
            }
            .frame(width: columns.controls, height: contentHeight)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
                                    captionAlignment: !landscape && activeSubtitleLayout == .leftAlignedMultiple ? .left : nil,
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

    @ViewBuilder private func landscapeRotationButton() -> some View {
        if style == .normal {
            PlayerRotationButton(windowScene: windowScene, outlined: true, toolHitWidth: AppLayout.interactionHeight,
                                 symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
        } else {
            PlayerRotationButton(windowScene: windowScene)
                .buttonStyle(.plain)
                .font(.system(size: layout.symbol(17)))
                .foregroundStyle(playerAccent)
                .padding(4)
                .modifier(PlayerControlGlass(radius: layout.visual(26)))
        }
    }

    private func landscapeToolButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RosterToolIcon(symbol: symbol, active: true, subdued: true, enlarged: true,
                           hitWidth: AppLayout.interactionHeight, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
        }
        .accessibilityLabel(label)
    }

    private func landscapePlaybackControls(spacing: CGFloat) -> some View {
        let hitWidth = AppLayout.interactionHeight
        return HStack(spacing: spacing) {
            Button { player.playPrevious() } label: {
                RosterToolIcon(symbol: "backward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }.accessibilityLabel("上一轨").disabled(!player.canPlayPrevious)
            Button { player.togglePlayback() } label: {
                RosterToolIcon(symbol: player.isPlaying ? "pause.fill" : "play.fill",
                               active: true, subdued: true, enlarged: true, hitWidth: hitWidth,
                               filled: true, symbolColor: ink.nightCover ? theme.palette.surface : nil,
                               outlineColor: playerToolOutline, fillColor: ink.nightCover ? Color.white : coverToolbarInk)
            }.accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            Button { player.playNext() } label: {
                RosterToolIcon(symbol: "forward.end.fill", active: true, subdued: true,
                               enlarged: true, hitWidth: hitWidth, symbolColor: playerSymbolColor, outlineColor: playerToolOutline)
            }.accessibilityLabel("下一轨").disabled(!player.canPlayNext)
        }
        .buttonStyle(.plain)
        .frame(height: AppLayout.browserToolHitSize)
    }

    private func landscapeToolRow<Content: View>(width: CGFloat, requiredWidth: CGFloat,
                                                  @ViewBuilder content: () -> Content) -> some View {
        Group {
            if requiredWidth > width + 0.5 {
                ScrollView(.horizontal, showsIndicators: false) {
                    content().fixedSize(horizontal: true, vertical: false)
                }
            } else {
                content()
            }
        }
        .frame(width: width, height: AppLayout.browserToolHitSize)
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
            .overlay { effectOverlay }
            .clipShape(RoundedRectangle(cornerRadius: layout.visual(14)))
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
        .accessibilityValue(floatingSubtitlesEnabled ? "悬浮字幕" : (landscape && style == .subtitlesB && mode == .multiple ? "居中多行字幕" : mode.title))
    }

    private var inlineSubtitleMode: PlaybackSubtitlePreference {
        showsInlineSubtitles ? activeSubtitleLayout : .off
    }

    private func subtitleModeSymbol(_ mode: PlaybackSubtitlePreference) -> String {
        if floatingSubtitlesEnabled { return "pip" }
        switch mode {
        case .single: return "captions.bubble"
        case .centeredSingle, .centeredMultiple: return "text.aligncenter"
        case .multiple: return ((!landscape && style == .normal) || (landscape && style == .subtitlesB)) ? "text.aligncenter" : "text.alignleft"
        case .leftAlignedMultiple: return "text.alignleft"
        default: return "eye.slash"
        }
    }

    private func advanceSubtitleMode(from mode: PlaybackSubtitlePreference) {
        let options = style.subtitleOptions.filter { !landscape || ($0 != .centeredMultiple && $0 != .leftAlignedMultiple) }
        guard let index = options.firstIndex(of: mode) else { return }
        let next = options[(index + 1) % options.count]
        showSubtitles = next != .off
        if next != .off { subtitleLayoutOverrides[style] = next }
        if floatingSubtitlesEnabled { setFloatingSubtitleStyle(nil) }
        if landscape || style != .call {
            let title: String
            switch next {
            case .multiple where style == .subtitlesB && landscape:
                title = "居中多行字幕"
            case .multiple:
                title = style == .normal ? (landscape ? "两端对齐多行字幕" : "居中多行字幕") : "左对齐多行字幕"
            case .single where style == .normal:
                title = "居中单行字幕"
            default:
                title = style.subtitleTitle(for: next)
            }
            subtitleModeNotice = (UUID(), title)
            AccessibilityNotification.Announcement(title).post()
        }
    }

    private func openSubtitleAppearance() {
        sizeDraft = nil
        spacingDraft = nil
        followsCoverDraft = nil
        panel = .subtitleAppearance
    }

    private var subtitleAppearancePanel: some View {
        let current = style
        return SubtitleAppearanceOptions(saved: savedSubtitleAppearance, renderedSize: renderedSubtitleSize,
                                         defaultCueSpacing: current == .normal ? 24 : 28,
                                         defaultInk: usesRoseBackdrop ? DaytimePlayerColors.primary : theme.subtitleForeground,
                                         coverHighlight: coverSubtitleColor,
                                         sizeDraft: $sizeDraft, spacingDraft: $spacingDraft,
                                         followsCoverDraft: $followsCoverDraft) { appearance, appliesGlobally in
            for target in appliesGlobally ? PlayerStyle.allCases : [current] {
                saveSubtitleAppearance(appearance, for: target)
            }
        }
    }

    private var skinPanel: some View {
        let hasCover = style != .subtitlesC && player.videoPlayer == nil
        let titleHidden = style == .subtitlesC ? $subtitleCTitleHidden : $hidesPortraitTitle
        return PlayerOptionsSheet(title: "播放界面管理", additionalRows: supportsVisualEffects ? 4 : 3,
                                  sectionHeaders: supportsVisualEffects ? 2 : 1) {
            Text("播放器样式").fontWeight(.semibold)
                .frame(maxWidth: .infinity, alignment: .leading)
            playerStyleOptions
                .disabled(player.videoPlayer != nil || readingDocument != nil)
            HStack(spacing: 8) {
                skinButton("调整封面", symbol: "crop.rotate", showsChevron: true) {
                    panel = nil
                    beginArtworkEditing()
                }
                .disabled(!canAdjustArtwork || selectedArtworkURL == nil)
                skinButton("字幕外观", symbol: "textformat.size", showsChevron: true, action: openSubtitleAppearance)
            }
            HStack(spacing: 8) {
                if usesCoverColors {
                    skinButton(appTheme == .day ? "切换夜间" : "切换日间",
                               symbol: appTheme == .day ? "moon.stars" : "sun.max") {
                        toggleCoverAppearance()
                    }
                }
                skinCheck(hidesArtwork ? "全局已遮挡" : "模糊封面", selected: hidesArtwork || hidesPlayerArtwork) {
                    hidesPlayerArtwork.toggle()
                }
                .disabled(hidesArtwork || !hasCover)
            }
            HStack(spacing: 8) {
                skinCheck("锁定工具栏", selected: toolbarLocked) {
                    fullScreenControlsCanHide.toggle()
                    if toolbarLocked {
                        normalControlsVisible = true
                        subtitleControlsVisible = true
                    }
                }
                if landscape && style == .call {
                    skinCheck("隐藏播放键", selected: faceTimeButtonsFollowControls) {
                        faceTimeButtonsFollowControls.toggle()
                    }
                } else if style == .call {
                    skinCheck("隐藏题头", selected: faceTimeHeaderFollowsControls) {
                        faceTimeHeaderFollowsControls.toggle()
                    }
                } else {
                    skinCheck("隐藏标题", selected: titleHidden.wrappedValue) {
                        titleHidden.wrappedValue.toggle()
                    }
                    .disabled((style != .normal && style != .subtitlesC) || readingDocument != nil)
                }
            }
            if supportsVisualEffects {
                Text("画面特效").fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                HStack(spacing: 8) {
                    ForEach(PlayerVisualEffect.allCases, id: \.self) { effect in
                        PlayerOptionTile(title: effect.title, selected: visualEffect == effect, compact: true) {
                            savedEffect = effect.rawValue
                        }
                    }
                }
            }
        }
    }

    private func skinCheck(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        skinButton(title, symbol: selected ? "checkmark.circle.fill" : "circle", action: action)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func skinButton(_ title: String, symbol: String, showsChevron: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                if showsChevron { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)) }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight)
            .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: layout.visual(8)))
            .contentShape(Rectangle())
        }
    }

    private var playerStyleOptions: some View {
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
        PlaybackRateAndTimerOptions()
    }

    private func callLayout(_ track: PlayingTrack, geometry: GeometryProxy) -> some View {
        ZStack {
            if landscape {
                faceTimeLandscapeLayout(geometry: geometry)
            } else {
                faceTimePortraitLayout(track, geometry: geometry)
            }
        }
    }

    private func faceTimeLandscapeLayout(geometry: GeometryProxy) -> some View {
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
            landscapeToolbar(width: geometry.size.width)
                .padding(.top, 8)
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
        let viewport = PlayerViewportLayout(size: geometry.size)
        let circleSize = min(viewport.metrics.visual(52), max(36, viewport.portraitContentWidth / 5 - viewport.metrics.visual(8)))
        let spacing = viewport.portraitSpace(8)
        let headerHeight = max(AppLayout.interactionHeight, viewport.portraitSpace(52))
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
            VStack(spacing: spacing) {
                HStack(spacing: viewport.metrics.visual(10)) {
                    Group {
                        if let initials = faceTimeName {
                            Text(String(initials.prefix(2))).font(.system(size: viewport.metrics.text(22, minimum: 18), weight: .semibold))
                        } else {
                            Image(systemName: "heart.fill").font(.system(size: viewport.metrics.symbol(22)))
                        }
                    }.foregroundStyle(theme.palette.surface)
                        .frame(width: circleSize, height: circleSize)
                        .background(theme.palette.accent, in: Circle()).allowsHitTesting(false)
                    Button { showWorkInformation() } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(faceTimeName ?? "心动").workNamePrivacy(applies: faceTimeName == nil).font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                            Label("FaceTime 视频", systemImage: "video.fill").font(.subheadline)
                        }
                        .foregroundStyle(usesRoseBackdrop ? DaytimePlayerColors.primary : .white)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        .frame(minHeight: viewport.metrics.visualScale < 1 ? AppLayout.interactionHeight : nil)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开作品资料")
                    Spacer(minLength: 4)
                    moreMenu(size: 32)
                }
                .frame(minHeight: headerHeight, maxHeight: typeSize.isAccessibilitySize ? nil : headerHeight)
                .padding(.bottom, viewport.portraitSpace(4))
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
                    if usesCoverColors {
                        Button(action: toggleCoverAppearance) {
                            faceTimeDecoration(appTheme == .night ? "mic.slash.fill" : "mic.fill",
                                               title: appTheme == .night ? "静音" : "麦克风",
                                               size: circleSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(appTheme == .day ? "切换夜间" : "切换日间")
                    } else {
                        faceTimeDecoration("mic.slash.fill", title: "静音", size: circleSize)
                            .accessibilityHidden(true)
                    }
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
                                .frame(minWidth: AppLayout.interactionHeight, minHeight: AppLayout.interactionHeight)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("结束，退出播放器")
                        Text("结束").font(.caption).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    }.frame(width: circleSize)
                }
                .opacity(showHeader ? 1 : 0).allowsHitTesting(showHeader)
                Spacer(minLength: viewport.portraitSpace(12))
                if showSubtitles {
                    let preferredHeight = min(viewport.portraitSpace(120), max(viewport.portraitSpace(98), geometry.size.height * 0.15))
                    faceTimeCaption(height: max(preferredHeight, faceTimeSubtitleLineHeight * 3 + 20))
                        .padding(.bottom, viewport.portraitSpace(72))
                        .opacity(artworkDraft == nil ? 1 : 0)
                }
                subtitlePlaybackRow(portraitViewport: viewport)
                    .opacity(faceTimeControlsVisible && artworkDraft == nil ? 1 : 0)
                    .allowsHitTesting(faceTimeControlsVisible && artworkDraft == nil)
                    .overlay(alignment: .top) {
                        if !showSubtitles { faceTimeSpeedBadge }
                    }
            }.padding(.horizontal, viewport.portraitSideInset).padding(.top, spacing)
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
                .foregroundStyle(whiteBackground ? Color.black : (coverToolbarInk ?? playerAccent))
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

/// 仅用于播放器工具栏和字幕切换提示，保留背景本身的色相。
private struct PlayerControlGlass: ViewModifier {
    let radius: CGFloat
    @Environment(\.usesNightCoverColors) private var nightCover
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appLayout) private var layout

    func body(content: Content) -> some View {
        if nightCover {
            content.background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                if reduceTransparency {
                    shape.fill(Color(white: 0.18))
                } else {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                        .opacity(0.58)
                    shape.fill(Color.black.opacity(0.24))
                }
                shape.strokeBorder(Color.white.opacity(0.24), lineWidth: layout.stroke(0.6))
            }
        } else {
            content.homeGlass(radius: radius, showsFlowers: false)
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
    var plainNightFallback = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        PlayerCoverColorFade(colors: coverColors) { colors in
            backdrop(colors)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func backdrop(_ coverColors: [Color]) -> some View {
        if coverColors.count == 9 {
            PlayerPickColorField(samples: coverColors)
        } else if theme == .day {
            DaytimePlayerColors.background(landscape: landscape)
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        } else if plainNightFallback {
            theme.palette.backgroundTop.ignoresSafeArea()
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

struct PlayerCoverColorFade<Content: View>: View {
    let colors: [Color]
    @ViewBuilder let content: ([Color]) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layers: [Layer]

    private struct Layer: Identifiable {
        let id: Int
        let colors: [Color]
    }

    init(colors: [Color], @ViewBuilder content: @escaping ([Color]) -> Content) {
        self.colors = colors
        self.content = content
        _layers = State(initialValue: [Layer(id: 0, colors: colors)])
    }

    var body: some View {
        ZStack {
            ForEach(layers) { layer in
                content(layer.colors)
                    .zIndex(Double(layer.id))
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .onChange(of: colors) { _, newColors in
            let layer = Layer(id: (layers.last?.id ?? 0) + 1, colors: newColors)
            guard !reduceMotion else { layers = [layer]; return }
            withAnimation(.easeInOut(duration: 0.25)) {
                layers.append(layer)
            } completion: {
                layers.removeAll { $0.id < layer.id }
            }
        }
    }
}

private struct PlayerOptionTile: View {
    let title: String
    var detail: String? = nil
    var selected = false
    var usesUniformText = false
    var compact = false
    let action: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .body) private var tileHeight = 80.0

    private var primaryInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverPrimaryInk : theme.palette.primaryText }
    private var secondaryInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverSecondaryInk : secondaryText }
    @Environment(\.playerControlAccent) private var controlAccent
    @Environment(\.playerSecondaryInk) private var secondaryText
    private var selectionInk: Color { usesNeutralPlayerControls ? DaytimePlayerColors.coverToolbarInk : controlAccent }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(title)
                    .font(usesUniformText || compact ? .subheadline : .system(.body, design: .rounded).weight(.bold))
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
            .frame(height: compact ? AppLayout.interactionHeight : max(AppLayout.interactionHeight, layout.visual(tileHeight)))
            .background(usesNeutralPlayerControls ? DaytimePlayerColors.coverToolFill : PlayerSheetBackground.rowFill(for: theme),
                        in: RoundedRectangle(cornerRadius: layout.visual(8)))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: layout.visual(8))
                        .strokeBorder(selectionInk.opacity(0.55), lineWidth: layout.stroke(1))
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

private struct SubtitleAppearanceOptions: View {
    let saved: PlayerSubtitleAppearance
    let renderedSize: (Int) -> CGFloat
    let defaultCueSpacing: Int
    let defaultInk: Color
    let coverHighlight: Color?
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Binding var sizeDraft: Int?
    @Binding var spacingDraft: Int?
    @Binding var followsCoverDraft: Bool?
    @State private var appliesGlobally = false
    let save: (PlayerSubtitleAppearance, Bool) -> Void

    private let sizes = PlaybackDefaultPreferences.subtitleFontSizeRange
    private let spacings = PlaybackDefaultPreferences.subtitleLineSpacingRange

    var body: some View {
        let size = sizeDraft ?? saved.size
        let fontSize = renderedSize(size)
        let spacing = spacingDraft ?? saved.spacing
        let useCover = followsCoverDraft ?? saved.followsCover
        let highlight = useCover ? coverHighlight : nil
        let previewInk = theme == .night ? Color.white : defaultInk
        let previewHeight = ceil(UIFont.systemFont(ofSize: CGFloat(sizes.upperBound)).lineHeight) * 2
            + CGFloat(spacings.upperBound) + 24
        PlayerOptionsSheet(title: "字幕外观", additionalRows: 5, minimumPresetAreaHeight: previewHeight, onConfirm: {
            save(PlayerSubtitleAppearance(size: size, spacing: spacing, followsCover: useCover), appliesGlobally)
            dismiss()
        }) {
            VStack(alignment: .leading, spacing: CGFloat(spacing == 0 ? defaultCueSpacing : spacing)) {
                Text("正在播放的字幕").fontWeight(.semibold).foregroundStyle(highlight ?? previewInk)
                Text("下一句字幕").foregroundStyle(previewInk.opacity(0.72))
            }
            .font(.system(size: fontSize))
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: previewHeight, alignment: .top)
            .background(theme == .night ? Color.black.opacity(0.23) : theme.palette.surface, in: RoundedRectangle(cornerRadius: 12))

            Picker("应用范围", selection: $appliesGlobally) {
                Text("应用当前").tag(false)
                Text("应用全局").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)

            Toggle(isOn: Binding(get: { useCover }, set: { followsCoverDraft = $0 })) {
                HStack(spacing: 8) {
                    Text("高亮跟随封面")
                    if let coverHighlight {
                        Circle().fill(coverHighlight)
                            .frame(width: 14, height: 14)
                            .overlay { Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 1) }
                            .accessibilityHidden(true)
                    }
                }
            }
            .tint(theme.palette.accent)
            .frame(minHeight: 44)
            adjustment("字号", value: size == 0 ? Int(fontSize.rounded()) : size, range: sizes, draft: $sizeDraft)
            adjustment("段距", value: spacing == 0 ? defaultCueSpacing : spacing, range: spacings,
                       draft: $spacingDraft, showsDefault: spacing == 0)
            CompactOptionRow(title: "恢复默认", symbol: "arrow.counterclockwise") {
                sizeDraft = 0
                spacingDraft = 0
                followsCoverDraft = false
            }
            .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: 8))
        }
        .foregroundStyle(theme == .night ? Color.white : theme.palette.primaryText)
        .tint(theme == .night ? Color.white : theme.palette.accent)
    }

    private func adjustment(_ title: String, value: Int, range: ClosedRange<Int>,
                            draft: Binding<Int?>, showsDefault: Bool = false) -> some View {
        HStack {
            Text(title)
            Slider(value: Binding(get: { Double(value) }, set: { draft.wrappedValue = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
            .accessibilityLabel(title)
            .accessibilityValue(showsDefault ? "默认" : "\(value) 点")
            Text(showsDefault ? "默认" : "\(value) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .frame(minHeight: 44)
    }
}

private struct PlaybackRateAndTimerOptions: View {
    @Environment(PlaybackStore.self) private var player
    @ScaledMetric(relativeTo: .body) private var tickHeight: CGFloat = 36
    @State private var timerIndex = 0
    @State private var rateIndex = 0

    var body: some View {
        let rates = PlaybackStore.supportedRates
        let minutes = PlaybackStore.sleepTimerMinutes
        let wheelHeight = min(208, max(162, tickHeight * 4.6))
        HStack(alignment: .top, spacing: 8) {
            PlaybackTickColumn(height: wheelHeight, symbol: "speedometer", value: "\(rates[rateIndex].formatted())×",
                               labels: rates.map { "\($0.formatted())×" },
                               selection: $rateIndex, accessibilityTitle: "播放倍速") { index in
                player.setPlaybackRate(rates[index])
            }
            PlaybackTickColumn(height: wheelHeight, symbol: "moon.stars.fill",
                               value: player.sleepTimerRemaining.map(SleepTimerIndicator.timeLabel)
                                   ?? (player.stopsAtTrackEnd ? "曲末停止" : "关闭"),
                               labels: ["关闭", "曲末停止"] + minutes.map { "\($0) 分钟" },
                               selection: $timerIndex, accessibilityTitle: "睡眠定时") { index in
                switch index {
                case 0: player.cancelSleepTimer()
                case 1: player.stopAfterCurrentTrack()
                default: player.setSleepTimer(seconds: Double(minutes[index - 2] * 60))
                }
            }
        }
        .font(.title2.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("倍速与定时")
        .presentationDetents([.height(wheelHeight + 80)])
        .onAppear {
            rateIndex = rates.firstIndex(of: player.playbackRate) ?? 0
            if player.stopsAtTrackEnd {
                timerIndex = 1
            } else if let remaining = player.sleepTimerRemaining,
                      let index = minutes.indices.first(where: { Double(minutes[$0] * 60) >= remaining }) {
                timerIndex = index + 2
            }
        }
    }
}

private struct PlaybackTickColumn: View {
    let height: CGFloat
    let symbol: String
    let value: String
    let labels: [String]
    @Binding var selection: Int
    let accessibilityTitle: String
    let onSelect: (Int) -> Void
    @GestureState private var drag: CGFloat = 0
    @Environment(\.usesNightCoverColors) private var nightCover
    @Environment(\.appTheme) private var theme
    private var step: CGFloat { height / 4.6 }
    private let iconWidth: CGFloat = 22
    private let iconSpacing: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: iconSpacing) {
                Image(systemName: symbol).frame(width: iconWidth)
                Text(value).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            wheel
        }
    }

    @ViewBuilder private var wheel: some View {
        let visibleIndex = min(labels.count - 1, max(0, selection - Int((drag / step).rounded())))
        let tint = Color(red: 0.90, green: 0.30, blue: 0.37)
        let inactiveInk = nightCover ? PlayerColors.nightCoverSecondary : theme.palette.secondaryText
        GeometryReader { viewport in
            let markWidth = min(46, viewport.size.width * 0.31)
            // 标题整体居中，刻度轴对准去掉图标和间距后的数值中心。
            let axisOffset = (iconWidth + iconSpacing) / 2
            let labelWidth = max(0, (viewport.size.width - markWidth) / 2 + axisOffset - 6)
            ZStack(alignment: .top) {
                ForEach(labels.indices, id: \.self) { index in
                    let selected = index == visibleIndex
                    Capsule()
                        .fill(selected ? tint : inactiveInk.opacity(0.8))
                        .frame(width: selected ? markWidth : markWidth * 0.82, height: selected ? 3 : 1.5)
                        .frame(width: markWidth)
                        .overlay {
                            if index < labels.count - 1 {
                                ForEach(1...2, id: \.self) { tick in
                                    Capsule().fill(inactiveInk.opacity(0.45))
                                        .frame(width: markWidth * 0.45, height: 1)
                                        .offset(y: step * CGFloat(tick) / 3)
                                }
                            }
                        }
                        .overlay(alignment: .trailing) {
                            Text(labels[index])
                                .font(.system(size: selected ? 18 : 16, weight: selected ? .semibold : .medium).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .foregroundStyle(selected ? tint : inactiveInk)
                                .frame(width: labelWidth, alignment: .trailing)
                                .offset(x: -(markWidth + 6))
                        }
                        .frame(height: step)
                        .offset(y: CGFloat(index - selection) * step + drag)
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            .offset(x: axisOffset)
        }
        .frame(height: height)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white, location: 0.15),
                                   .init(color: .white, location: 0.85), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 5)
            .updating($drag) { value, displacement, _ in
                displacement = min(CGFloat(selection) * step,
                                   max(-CGFloat(labels.count - 1 - selection) * step, value.translation.height))
            }
            .onEnded { value in
                select(selection - Int((value.translation.height / step).rounded()))
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(labels[selection])
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(selection + 1)
            case .decrement: select(selection - 1)
            @unknown default: break
            }
        }
    }

    private func select(_ index: Int) {
        let next = min(labels.count - 1, max(0, index))
        guard next != selection else { return }
        selection = next
        onSelect(next)
    }
}

private struct PlayerOptionsSheet<Content: View>: View {
    let title: String
    var additionalRows = 0
    var sectionHeaders = 0
    var minimumPresetAreaHeight: CGFloat = 0
    var showsStatus = false
    var onConfirm: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .body) private var presetAreaHeight = 84.0
    @ScaledMetric(relativeTo: .title3) private var titleHeight = 28.0
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = 44.0
    @ScaledMetric(relativeTo: .caption) private var statusHeight = 20.0

    private var sheetHeight: CGFloat {
        56 + titleHeight + max(presetAreaHeight, minimumPresetAreaHeight) + CGFloat(additionalRows) * (rowHeight + 8)
            + CGFloat(sectionHeaders) * (statusHeight + 16)
            + (showsStatus ? statusHeight + 8 : 0)
    }

    var body: some View {
        VStack(spacing: 24) {
            Text(title).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    if let onConfirm {
                        Button(action: onConfirm) {
                            PageActionSymbol(symbol: "checkmark")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("保存字幕外观")
                        .padding(.trailing, 16)
                    }
                }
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
        .presentationDetents([.height(min(sheetHeight, max(1, layout.containerSize.height - 20)))])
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
        case inserted(SubtitleCue, at: Int)
        case deleted(SubtitleCue, at: Int)
    }

    let edit: PlaybackStore.SubtitleEdit
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [Int: String] = [:]
    @State private var timingDrafts: [Int: TimingDraft] = [:]
    @State private var rows: [SubtitleCue]
    @State private var operations: [RowOperation] = []
    @State private var redoOperations: [RowOperation] = []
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

    private var hasChanges: Bool {
        !operations.isEmpty || rows.contains { drafts[$0.id] != nil || timingDrafts[$0.id] != nil }
    }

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
                redoAction: (enabled: !redoOperations.isEmpty, perform: redo),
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
                    record(.deleted(rows.remove(at: index), at: index))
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
        record(.inserted(row, at: position))
        scrollTarget = row.id
    }

    private func record(_ operation: RowOperation) {
        redoOperations.removeAll()
        operations.append(operation)
    }

    private func undo() {
        guard let operation = operations.popLast() else { return }
        switch operation {
        case .inserted(let cue, _):
            removeRowForHistory(cue.id)
        case .deleted(let cue, let index):
            rows.insert(cue, at: index)
            scrollTarget = cue.id
        }
        redoOperations.append(operation)
    }

    private func redo() {
        guard let operation = redoOperations.popLast() else { return }
        switch operation {
        case .inserted(let cue, let index):
            rows.insert(cue, at: index)
            scrollTarget = cue.id
        case .deleted(let cue, _):
            removeRowForHistory(cue.id)
        }
        operations.append(operation)
    }

    private func removeRowForHistory(_ id: Int) {
        rows.removeAll { $0.id == id }
        if focusedField == id { focusedField = nil }
        if timingSelection?.cueID == id { clearTimingSelection() }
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
    @Environment(\.playerControlAccent) private var controlAccent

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
                .strokeBorder(highlighted || isPlayingCue ? controlAccent : theme.palette.border.opacity(0.45),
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
    var controlsBottomInset: CGFloat = 64
    var singleTopInset: CGFloat = 68
    var singleCaptionBottomY: CGFloat? = nil
    var singleCaptionPadding: CGFloat = 30
    @ScaledMetric(relativeTo: .title3) private var textScale: CGFloat = 1

    var body: some View {
        if isVisible {
            GeometryReader { geometry in
                let captionFontSize = scaledFontSize ?? fontSize * textScale
                FullScreenSubtitles(coveredBottom: reservedBottom ?? (reservesControls ? controlsBottomInset : (locatorBelowCaption ? 56 : 0)),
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
    @Environment(\.appLayout) private var layout
    @State private var isScrubbing = false
    @State private var scrubTime = 0.0
    @State private var scrubTrackID: UUID?
    @State private var showingTimeEntry = false
    private var landscape: Bool { verticalSizeClass == .compact }
    @Environment(\.usesNightCoverColors) private var nightCover
    private var controlInk: Color {
        if nightCover { return .white }
        return accentOverride ?? (usesLightInk ? DaytimePlayerColors.icon : theme.palette.accent)
    }
    private var timeInk: Color {
        if nightCover { return PlayerColors.nightCoverSecondary }
        if accentOverride != nil { return DaytimePlayerColors.coverSecondaryInk }
        return usesLightInk ? DaytimePlayerColors.secondary : theme.palette.secondaryText
    }
    private var smallControls: Bool { compact || landscape }
    private var playDiameter: CGFloat { layout.visual(smallControls ? 40 : 56) }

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
                    .foregroundStyle(timeInk)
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
                        .font(.system(size: layout.symbol(smallControls ? 20 : 24)))
                        .frame(width: playDiameter, height: playDiameter)
                        .foregroundStyle(usesLightInk ? DaytimePlayerColors.controlInk : (accentOverride != nil ? Color.white : theme.palette.surface))
                        .background(usesLightInk ? DaytimePlayerColors.playButtonFill : controlInk, in: Circle())
                        .frame(minWidth: layout.visualScale < 1 ? AppLayout.interactionHeight : nil,
                               minHeight: layout.visualScale < 1 ? AppLayout.interactionHeight : nil)
                        .contentShape(Rectangle())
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
    @Environment(\.appLayout) private var layout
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
                    .padding(.horizontal, layout.pageInset).padding(.vertical, layout.bottomBarPadding)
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
        }
    }

    @ViewBuilder private var controls: some View {
        if let track = player.currentTrack, player.isPlaying || player.currentTime < player.duration {
            HStack(spacing: embedded ? 0 : layout.visual(8)) {
                openingButton {
                    HStack(spacing: layout.visual(10)) {
                        LocalArtwork(url: track.coverURL)
                            .frame(width: layout.visual(32), height: layout.visual(32))
                            .clipShape(RoundedRectangle(cornerRadius: layout.visual(8)))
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
                    }
                    .frame(minHeight: layout.visualScale < 1 ? AppLayout.interactionHeight : nil)
                    .contentShape(Rectangle())
                }.accessibilityLabel("打开播放器，\(track.title)")
                    .accessibilityValue("\(playbackStatus)，收听进度\(progress.formatted(.percent.precision(.fractionLength(0))))")
                trackButton(player.isPlaying ? "pause.fill" : "play.fill",
                            label: player.isPlaying ? "暂停" : "播放", width: 36, size: 15) {
                    player.togglePlayback()
                }
                trackButton("music.note.list", label: "播放队列", width: 36, size: 15) {
                    showingQueue = true
                }
            }
            .padding(.leading, layout.visual(12)).padding(.trailing, layout.visual(6))
            .foregroundStyle(theme.palette.primaryText)
        }
    }
    private func trackButton(_ icon: String, label: String, width: CGFloat = 36, size: CGFloat = 13,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: layout.symbol(size), weight: layout.prefersLighterInk ? .medium : .semibold))
                .frame(width: layout.controlWidth(width), height: AppLayout.interactionHeight)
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

@available(iOS 26, *)
private struct AudioSubtitleTranslationPanel: View {
    let track: PlayingTrack
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @State private var source: [SubtitleCue] = []
    @State private var translated: [SubtitleCue] = []
    @State private var configuration: TranslationSession.Configuration?
    @State private var requestID: UUID?
    @State private var status = "识别日语对白，生成带时间轴的简体中文字幕。首次使用可能需要下载语言模型。"
    @State private var saving = false

    private var subtitleFilename: String {
        track.fileURL.deletingPathExtension().appendingPathExtension("机翻简中.srt").lastPathComponent
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: layout.visual(24)) {
                    VStack(alignment: .leading, spacing: layout.visual(8)) {
                        HStack(spacing: layout.visual(12)) {
                            if requestID != nil || saving {
                                ProgressView()
                            }
                            Text(saving ? "正在保存字幕…" : status)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Text("保存位置：与当前音轨同一文件夹")
                            .font(.caption)
                            .foregroundStyle(theme.palette.secondaryText)
                        Text(subtitleFilename)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(layout.visual(16))
                    .background(PlayerSheetBackground.rowFill(for: theme),
                                in: RoundedRectangle(cornerRadius: layout.visual(16)))
                    if !translated.isEmpty {
                        subtitlePreview
                    }
                }
                .padding(.horizontal, layout.pageInset)
                .padding(.vertical, layout.visual(12))
            }
            .safeAreaInset(edge: .bottom) {
                translationActions
            }
            .foregroundStyle(theme.palette.primaryText)
            .font(.subheadline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .styledNavigationTitle("机器翻译")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("关闭")
                        .disabled(saving)
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(saving)
        .task(id: requestID) {
            guard requestID != nil else { return }
            do {
                status = "正在识别日语对白…"
                source = try await Self.transcribe(track.fileURL)
                try Task.checkCancellation()
                status = "正在翻译成简体中文…"
                configuration = .init(source: Locale.Language(identifier: "ja"), target: Locale.Language(identifier: "zh-Hans"))
            } catch {
                report(error)
            }
        }
        .translationTask(configuration) { session in
            guard requestID != nil else { return }
            do {
                var output: [SubtitleCue] = []
                for start in stride(from: 0, to: source.count, by: 64) {
                    let batch = source[start..<min(start + 64, source.count)]
                    let responses = try await session.translations(from: batch.map {
                        TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id))
                    })
                    let texts = Dictionary(responses.compactMap { response in
                        response.clientIdentifier.map { ($0, response.targetText) }
                    }, uniquingKeysWith: { first, _ in first })
                    for cue in batch {
                        guard let text = texts[String(cue.id)], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            throw GenerationError.incomplete
                        }
                        output.append(SubtitleCue(id: cue.id, start: cue.start, end: cue.end, text: text))
                    }
                    status = "正在翻译… \(output.count)/\(source.count)"
                }
                try Task.checkCancellation()
                translated = output
                status = "已生成 \(output.count) 条字幕。确认后保存为独立文件。"
                requestID = nil
            } catch {
                report(error)
            }
        }
    }

    private var translationActions: some View {
        let canGenerate = requestID == nil && translated.isEmpty
        let canSave = !translated.isEmpty && !saving
        return VStack(spacing: layout.visual(8)) {
            Text(canSave || saving ? "保存后自动切换到这份中文字幕。" : "翻译完成后可保存并使用。")
                .font(.caption)
                .foregroundStyle(theme.palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: layout.visual(8)) {
                PlayerOptionTile(title: "生成字幕", compact: true) { requestID = UUID() }
                    .disabled(!canGenerate)
                    .opacity(canGenerate ? 1 : 0.45)
                PlayerOptionTile(title: "保存并使用", compact: true) { Task { await save() } }
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.45)
            }
        }
        .padding(.horizontal, layout.pageInset)
        .padding(.vertical, layout.visual(8))
        .background(theme.palette.backgroundBottom)
    }

    private var subtitlePreview: some View {
        VStack(alignment: .leading, spacing: layout.visual(6)) {
            Text("字幕预览").fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(translated) { cue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(WorkPresentation.timeLabel(cue.start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.palette.secondaryText)
                        Text(cue.text)
                    }
                    .padding(.horizontal, layout.visual(16))
                    .padding(.vertical, layout.visual(8))
                    .frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight, alignment: .leading)
                    if cue.id != translated.last?.id {
                        Divider().padding(.horizontal, layout.visual(12))
                    }
                }
            }
            .background(PlayerSheetBackground.rowFill(for: theme),
                        in: RoundedRectangle(cornerRadius: layout.visual(16)))
        }
    }

    private func report(_ error: Error) {
        configuration = nil
        requestID = nil
        status = error is CancellationError ? "已取消。" : error.localizedDescription
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let blocks = try translated.map { cue in
                guard let start = SRTDocument.CueTiming.milliseconds(cue.start),
                      let end = SRTDocument.CueTiming.milliseconds(cue.end), end > start else {
                    throw GenerationError.incomplete
                }
                let text = cue.text.split(whereSeparator: \.isNewline).joined(separator: "\n")
                return "\(cue.id + 1)\n\(SRTDocument.CueTiming.label(start, decimal: ",")) --> \(SRTDocument.CueTiming.label(end, decimal: ","))\n\(text)\n"
            }
            let data = Data(blocks.joined(separator: "\n").utf8)
            guard try SRTDocument(data: data).cues.count == translated.count else { throw GenerationError.incomplete }
            try await player.saveTranslatedSRT(data, for: track)
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }

    private nonisolated static func transcribe(_ url: URL) async throws -> [SubtitleCue] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "ja-JP")) else {
            throw GenerationError.unsupported
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await installation.downloadAndInstall()
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let results: [SubtitleCue] = collect(transcriber)
        do {
            _ = try await analyzer.analyzeSequence(from: file)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            let cues = try await results
            guard !cues.isEmpty else { throw GenerationError.empty }
            return cues
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private nonisolated static func collect(_ transcriber: SpeechTranscriber) async throws -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        for try await result in transcriber.results where result.isFinal {
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            let start = result.range.start.seconds
            let end = result.range.end.seconds
            guard !text.isEmpty, start.isFinite, end.isFinite, start >= 0, end - start >= 0.001 else { continue }
            cues.append(SubtitleCue(id: cues.count, start: start, end: end, text: text))
        }
        return cues
    }

    private enum GenerationError: LocalizedError {
        case unsupported, empty, incomplete

        var errorDescription: String? {
            switch self {
            case .unsupported: "这台设备目前不支持本地日语语音识别。"
            case .empty: "没有识别到可生成字幕的日语对白。"
            case .incomplete: "字幕结果不完整，请重新生成。"
            }
        }
    }
}
