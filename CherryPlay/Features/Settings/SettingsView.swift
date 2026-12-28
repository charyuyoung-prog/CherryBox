import SwiftUI
import SwiftData
import UIKit

struct SettingsView: View {
    @Environment(\.appLayout) private var adaptive
    private enum Page: String, CaseIterable {
        case appearance = "外观与隐私"
        case playback = "播放与统计"
        case library = "资料管理"
        case tools = "拓展"
    }

    @State private var page: Page = .appearance
    @Binding var selectedAppearance: AppAppearance
    let onImported: (Work) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var modelContext
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PurchaseListeningView.visibilityKey) private var showsPurchaseListening = false
    @AppStorage(ContentView.floatingToolsKey) private var showsFloatingTools = false
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @AppStorage(PlaybackStore.speakerProtectionKey) private var muteDeviceSpeaker = true
    @AppStorage(NowPlayingController.artworkPrivacyKey) private var lockScreenArtworkPrivacy = true
    @AppStorage(PlaybackDefaultPreferences.playerStyleKey) private var defaultPlayerStyle: PlayerStyle = .normal
    private var subtitleDefaults = PlayerSubtitleDefaults()
    private enum PlayerDefaultField { case style, subtitles }
    @State private var expandedPlayerDefault: PlayerDefaultField?
    @AppStorage(BrowsePageSettings.key) private var itemsPerPage = 12
    @AppStorage(PurchaseUnit.storageKey) private var purchaseUnitCode = PurchaseUnit.points.code
    @AppStorage(ListeningThresholds.workMinutesKey) private var workListeningMinutes = ListeningThresholds.defaultWorkMinutes
    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @FocusState private var editingPurchaseUnit: Bool
    @AppStorage(LibraryAudioFilter.defaultHideWithoutAudioKey) private var defaultHideWithoutAudio = false
    @AppStorage(LibraryAudioFilter.selectionKey) private var libraryAudioFilter: LibraryAudioFilter = .all
    @State private var showingFileImporter = false
    @State private var cleaningStorage = false
    @State private var storageCleanupReport: String?
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false
    @AppStorage(WorkNamePrivacy.key) private var hideWorkNames = false
    @AppStorage(ArtworkPrivacy.key) private var hideShelfArtwork = false
    @AppStorage(ArtworkPrivacyMode.key) private var savedArtworkPrivacyMode = ArtworkPrivacyMode.glass.rawValue
    private var artworkPrivacyMode: ArtworkPrivacyMode { .saved(savedArtworkPrivacyMode) }
    @State private var artworkPrivacyExpanded = false
    @ScaledMetric(relativeTo: .footnote) private var appearanceFontSize = 14.0
    @ScaledMetric(relativeTo: .footnote) private var headingToSectionSpacing = 16.0
    @ScaledMetric(relativeTo: .body) private var settingRowHeight = 52.0
    @ScaledMetric(relativeTo: .body) private var settingIconWidth = 18.0
    @ScaledMetric(relativeTo: .body) private var scaledControlWidth: CGFloat = 156
    private var appearanceControlWidth: CGFloat {
        max(3 * AppLayout.interactionHeight, adaptive.visual(scaledControlWidth))
    }
    @ScaledMetric(relativeTo: .footnote) private var cardToCardSpacing = 48.0
    @ScaledMetric(relativeTo: .footnote) private var captionHeight = 16.0
    @ScaledMetric(relativeTo: .footnote) private var captionToCardSpacing = 8.0
    // 设计间距标注：24px＋16px说明区域＋8px＝48px，纯留白合计32px；数值原样用于布局，不按屏幕倍率换算。
    private var sectionSpacing: CGFloat { max(0, cardToCardSpacing - captionHeight - captionToCardSpacing) }

    var body: some View {
        LibraryNavigationStack {
            settingsContent
                .navigationTitle("")
                .toolbar(.hidden, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
                .alert("清理结果", isPresented: Binding(get: { storageCleanupReport != nil }, set: { if !$0 { storageCleanupReport = nil } })) {
                    Button("完成", role: .cancel) { storageCleanupReport = nil }
                } message: {
                    Text(storageCleanupReport ?? "")
                }
                .onChange(of: hideWorkNames) { player.updateNowPlaying() }
                .workImportFlow(isPresented: $showingFileImporter, onImported: onImported)
        }
    }

    private var settingsContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: headingToSectionSpacing) {
                heading
                ViewThatFits(in: .horizontal) {
                    pageTabs.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal) {
                        pageTabs.padding(.leading, 10)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, adaptive.pageInset)
            .padding(.top, adaptive.visual(HomeSectionMetrics.spacing))
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: sectionSpacing) {
                    switch page {
                    case .appearance:
                        appearanceSettings
                        privacySettings
                    case .playback:
                        playbackSettings
                        statisticsSettings
                    case .library:
                        workSettings
                        storageSettings
                        Text(versionLabel)
                            .appFormFont(.body)
                            .foregroundStyle(theme.palette.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, adaptive.visual(8))
                    case .tools:
                        toolboxSettings
                    }
                }
                .playbackContentPadding()
                .padding(.horizontal, adaptive.pageInset)
                .padding(.top, adaptive.visual(headingToSectionSpacing))
                .padding(.bottom, adaptive.pageInset)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(page)
        }
        .appFormFont(.body)
        .buttonStyle(.plain)
        .foregroundStyle(theme.palette.primaryText)
        .tint(theme.palette.accent)
        .background { HomeAtmosphere() }
    }

    private var pageTabs: some View {
        ReviewSectionControls(options: Page.allCases, section: page) { option in
            guard page != option else { return }
            editingPurchaseUnit = false
            artworkPrivacyExpanded = false
            expandedPlayerDefault = nil
            page = option
        }
    }

    private var toolboxSettings: some View {
        settingsSection("", symbol: "") {
            Toggle(isOn: $showsPurchaseListening) {
                settingsLabel("显示 More 页面", symbol: "chart.pie")
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            Divider()
            NavigationLink(value: LibraryRoute.libraryIndex) {
                settingsRow("索引与批量管理", symbol: "list.bullet.rectangle")
            }
        }
    }

    private var appearanceSettings: some View {
        settingsSection("外观与显示", symbol: "paintpalette") {
            HStack(spacing: adaptive.visual(8)) {
                settingsLabel("外观", symbol: "circle.lefthalf.filled").fixedSize()
                Spacer(minLength: 8)
                appearancePicker
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            Divider()
            HStack(spacing: adaptive.visual(8)) {
                settingsLabel("列表数量", symbol: "square.grid.2x2")
                Spacer(minLength: 8)
                pageSizePicker
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            Divider()
            HStack(spacing: adaptive.visual(8)) {
                settingsLabel("作品标题", symbol: "number")
                Spacer(minLength: 8)
                workTitlePicker
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .accessibilityHint("没有 RJ 或 BJ 编号的作品继续显示原来的标题。")
            Divider()
            Toggle(isOn: $showsFloatingTools) {
                settingsLabel("樱桃悬浮球", symbol: "settings.cherries")
            }.frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
                .toggleStyle(SettingsCompactToggleStyle())
            Divider()
            NavigationLink { HomeModuleSettingsView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("首页模块", symbol: "house")
            }
        }
    }

    private var privacySettings: some View {
        settingsSection("隐私保护", symbol: "lock.shield") {
            Toggle(isOn: $muteDeviceSpeaker) {
                settingsLabel("设备扬声器静音保护", symbol: "speaker.slash")
            }.frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            Divider()
            Toggle(isOn: $lockScreenArtworkPrivacy) {
                settingsLabel("锁屏保护", symbol: "cat")
            }.frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            Divider()
            Toggle(isOn: $hideWorkNames) { settingsLabel("隐藏作品名", symbol: "textformat") }
                .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight))).toggleStyle(SettingsCompactToggleStyle())
                .accessibilityIdentifier("privacy.hideWorkNames")
            Divider()
            Toggle(isOn: $hideShelfArtwork) {
                settingsLabel("隐藏封面", symbol: "lock")
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            .accessibilityHint("开启后按所选模式遮挡书架及播放器等应用内图片。")
            Divider()
            settingsDisclosure("隐藏封面模式", symbol: "photo", value: artworkPrivacyMode.title,
                               expanded: artworkPrivacyExpanded) { artworkPrivacyExpanded.toggle() }
            if artworkPrivacyExpanded {
                ForEach(ArtworkPrivacyMode.allCases, id: \.self) { mode in
                    playerDefaultChoice(mode.title, selected: artworkPrivacyMode == mode) {
                        savedArtworkPrivacyMode = mode.rawValue
                        artworkPrivacyExpanded = false
                    }
                }
            }
        }
    }

    private var playbackSettings: some View {
        settingsSection("播放与字幕", symbol: "play.circle") {
            Button { player.stopPlayback() } label: {
                settingsLabel("停止播放", symbol: "stop.circle")
                    .frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)), alignment: .leading)
                    .contentShape(Rectangle())
            }.disabled(player.currentTrack == nil)
            Divider()
            Toggle(isOn: $resumePlayback) {
                settingsLabel("默认继续播放", symbol: "play.circle")
            }.frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            Divider()
            playerDefaultOptions
        }
    }

    private var statisticsSettings: some View {
        settingsSection("数据统计", symbol: "chart.bar") {
            NavigationLink {
                WorkStatisticsBatchEditor()
                    .toolbar(.visible, for: .navigationBar)
            } label: {
                settingsRow("资料快速填写", symbol: "square.and.pencil")
            }
            Divider()
            purchaseUnitField
            Divider()
            workListeningThreshold
            Divider()
            NavigationLink {
                ReviewStartDatesSettings().toolbar(.visible, for: .navigationBar)
            } label: {
                settingsRow("首次收听与消费日期", symbol: "calendar")
            }
            Divider()
            reviewExclusionRow("不纳入消费统计", review: "消费回顾", symbol: "bag", saved: $hiddenPurchases)
            Divider()
            reviewExclusionRow("不纳入收听统计", review: "收听回顾", symbol: "headphones", saved: $hiddenListening)
        }
    }

    private var workSettings: some View {
        settingsSection("作品管理", symbol: "folder") {
            Button { showingFileImporter = true } label: {
                settingsRow("添加作品", symbol: "square.and.arrow.down")
            }
            .disabled(cleaningStorage)
            .accessibilityHint("从文件添加，或先建一个档案")
            Divider()
            Toggle(isOn: Binding(get: { defaultHideWithoutAudio }, set: { enabled in
                defaultHideWithoutAudio = enabled
                libraryAudioFilter = enabled ? .nonArchive : .all
            })) {
                settingsLabel("默认过滤纯档案", symbol: "waveform")
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .toggleStyle(SettingsCompactToggleStyle())
            .accessibilityHint("开启后，花名册默认隐藏既没有本地文件、也没有 OpenList 关联的纯档案作品；收藏夹仍正常显示。")
            Divider()
            NavigationLink { HiddenWorksView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("隐藏作品列表", symbol: "eye.slash")
            }
            Divider()
            NavigationLink { WorkTrashView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("回收站", symbol: "trash")
            }
        }
    }

    private var storageSettings: some View {
        settingsSection("数据存储与备份", symbol: "externaldrive") {
            NavigationLink { LibraryInventoryView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("媒体库存更新", symbol: "arrow.triangle.2.circlepath")
            }
            Divider()
            NavigationLink { LibraryBackupView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("档案备份与恢复", symbol: "externaldrive")
            }
            Divider()
            NavigationLink { AppStorageUsageView().toolbar(.visible, for: .navigationBar) } label: {
                settingsRow("储存空间", symbol: "internaldrive")
            }
            Divider()
            Button { Task { await cleanStorage() } } label: {
                settingsRow(cleaningStorage ? "正在清理…" : "清理可释放空间", symbol: "eraser")
            }
            .accessibilityIdentifier("settings.cleanStorage")
        }.disabled(cleaningStorage)
    }

    private func cleanStorage() async {
        guard !cleaningStorage else { return }
        cleaningStorage = true
        defer { cleaningStorage = false }
        await ArtworkThumbnailCache.clearAllAndWait()
        let staging = await StorageStagingCleanup.removeAbandoned()
        let images = try? await ArchiveImageCleanup.run(in: modelContext)
        let imageSummary = images?.message ?? "未能核对档案图片，本次保留图片副本。"
        let stagingSummary = staging.removed == 0 ? "没有清理到遗留暂存目录。" : "已清理 \(staging.removed) 个遗留暂存目录。"
        storageCleanupReport = "\(imageSummary)\n\(stagingSummary)"
            + (staging.failed == 0 ? "" : "\n另有 \(staging.failed) 个暂存目录清理失败。")
    }

    private func settingsLabel(_ title: String, symbol: String) -> some View {
        SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: settingIconWidth, iconSize: settingIconWidth, iconWeight: .medium)
    }

    private func settingsSection<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: symbol,
                        titleFont: .system(size: 13, weight: .regular), titleSpacing: captionToCardSpacing, contentInset: 20,
                        showsTitleSymbol: false, contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: captionHeight, radius: AppLayout.compactModuleRadius, content: content)
    }

    private var heading: some View {
        RosterPageTitle(title: "设定")
    }

    @ViewBuilder
    private var appearancePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Picker("外观", selection: $selectedAppearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.settingsControlTitle).tag(option).accessibilityLabel(option.title)
                }
            }
            .pickerStyle(.menu)
        } else {
            SettingsSegmentedControl(selection: $selectedAppearance, values: AppAppearance.allCases,
                                     title: { $0.settingsControlTitle }, accessibilityTitle: { $0.title },
                                     label: "外观", fontSize: appearanceFontSize)
                .frame(width: appearanceControlWidth)
        }
    }

    @ViewBuilder
    private var pageSizePicker: some View {
        let selection = Binding(get: { BrowsePageSettings.normalized(itemsPerPage) },
                                set: { itemsPerPage = $0 })
        if dynamicTypeSize.isAccessibilitySize {
            Picker("每页数量", selection: selection) {
                ForEach(BrowsePageSettings.options, id: \.self) { count in
                    Text("\(count) 项").tag(count)
                }
            }
            .pickerStyle(.menu)
        } else {
            SettingsSegmentedControl(selection: selection, values: BrowsePageSettings.options,
                                     title: { "\($0)" }, accessibilityTitle: { "\($0) 项" },
                                     label: "每页数量", fontSize: appearanceFontSize)
                .frame(width: appearanceControlWidth)
        }
    }

    @ViewBuilder
    private var workTitlePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Picker("作品标题", selection: $showWorkCodes) {
                Text("默认").tag(false)
                Text("门牌").tag(true)
            }
            .pickerStyle(.menu)
        } else {
            SettingsSegmentedControl(selection: $showWorkCodes, values: [false, true],
                                     title: { $0 ? "门牌" : "默认" }, accessibilityTitle: { $0 ? "门牌" : "默认" },
                                     label: "作品标题",
                                     fontSize: appearanceFontSize)
                .frame(width: appearanceControlWidth)
        }
    }

    private var playerDefaultOptions: some View {
        let subtitleMode = subtitleDefaults.mode(for: defaultPlayerStyle)
        return VStack(spacing: 0) {
            playerDefaultDisclosure("默认播放器模式", symbol: "play.rectangle",
                                    value: defaultPlayerStyle.title, field: .style)
            if expandedPlayerDefault == .style {
                ForEach(PlayerStyle.allCases) { option in
                    playerDefaultChoice(option.title, selected: defaultPlayerStyle == option) {
                        defaultPlayerStyle = option
                        expandedPlayerDefault = .subtitles
                    }
                }
            }
            Divider()
            playerDefaultDisclosure("默认字幕模式", symbol: "captions.bubble",
                                    value: defaultPlayerStyle.subtitleTitle(for: subtitleMode), field: .subtitles)
            if expandedPlayerDefault == .subtitles {
                ForEach(defaultPlayerStyle.subtitleOptions, id: \.self) { option in
                    playerDefaultChoice(defaultPlayerStyle.subtitleTitle(for: option), selected: subtitleMode == option) {
                        subtitleDefaults.set(option, for: defaultPlayerStyle)
                        expandedPlayerDefault = nil
                    }
                }
            }

        }
    }

    private func playerDefaultDisclosure(_ title: String, symbol: String, value: String,
                                         field: PlayerDefaultField) -> some View {
        settingsDisclosure(title, symbol: symbol, value: value, expanded: expandedPlayerDefault == field) {
            expandedPlayerDefault = expandedPlayerDefault == field ? nil : field
        }
    }

    private func settingsDisclosure(_ title: String, symbol: String, value: String,
                                    expanded: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: adaptive.visual(8)) {
                settingsLabel(title, symbol: symbol)
                Spacer(minLength: 8)
                Text(value).font(.subheadline).foregroundStyle(theme.palette.accent)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func playerDefaultChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .font(.subheadline)
            .foregroundStyle(selected ? theme.palette.accent : theme.palette.primaryText)
            .padding(.leading, settingIconWidth + 12)
            .padding(.trailing, adaptive.visual(4))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var workListeningThreshold: some View {
        let minutes = ListeningThresholds(workMinutes: workListeningMinutes).workMinutes
        let range = ListeningThresholds.workMinutesRange
        return HStack(spacing: 0) {
            settingsLabel("作品已听门槛", symbol: "headphones")
            Spacer(minLength: 4)
            workThresholdButton("minus", label: "减少门槛", value: minutes - 1)
                .disabled(minutes == range.lowerBound)
            Text(minutes == 0 ? "关闭" : "\(minutes) 分钟")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(theme.palette.secondaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("当前门槛")
                .accessibilityValue(minutes == 0 ? "关闭" : "\(minutes) 分钟")
            workThresholdButton("plus", label: "增加门槛", value: minutes + 1)
                .disabled(minutes == range.upperBound)
        }
        .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
    }

    private func workThresholdButton(_ symbol: String, label: String, value: Int) -> some View {
        Button {
            workListeningMinutes = value
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private var purchaseUnitField: some View {
        HStack(spacing: adaptive.visual(8)) {
            settingsLabel("消费统计单位", symbol: "chart.bar")
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            TextField(PurchaseUnit.points.code, text: $purchaseUnitCode)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .focused($editingPurchaseUnit)
                .submitLabel(.done)
                .onSubmit { editingPurchaseUnit = false }
                .font(.subheadline)
                .foregroundStyle(theme.palette.secondaryText)
                .frame(width: adaptive.visual(72))
                .frame(minHeight: 44)
                .accessibilityLabel("消费统计单位")
                .accessibilityHint("留空时使用点数。")
            Image(systemName: "pencil")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.palette.secondaryText)
                .accessibilityHidden(true)
                .onTapGesture { editingPurchaseUnit = true }
        }
        .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
    }

    private func reviewExclusionRow(_ title: String, review: String, symbol: String, saved: Binding<String>) -> some View {
        NavigationLink { [title, review, saved] in
            ReviewExclusionList(title: title, review: review, saved: saved)
                .toolbar(.visible, for: .navigationBar)
        } label: {
            settingsRow(title, symbol: symbol)
        }
    }

    private func settingsRow(_ title: String, symbol: String) -> some View {
        HStack(spacing: adaptive.visual(8)) {
            settingsLabel(title, symbol: symbol)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(settingRowHeight)))
        .contentShape(Rectangle())
    }

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return "CherryBox · \(version)"
    }
}

/// 设定与帮助共用的分组标题、卡片与行尺寸，不管理偏好数据。
struct SettingsSection<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let symbol: String
    let content: Content
    let solid: Bool
    let titleFont: Font
    let titleSpacing: CGFloat
    let contentInset: CGFloat
    let showsTitleSymbol: Bool
    let contentVerticalInset: CGFloat
    let titleHorizontalInset: CGFloat
    let titleMinHeight: CGFloat?
    let radius: CGFloat
    @Environment(\.appTheme) private var theme

    init(_ title: String, symbol: String, solid: Bool = false, titleFont: Font = .system(.subheadline, design: .serif).weight(.semibold), titleSpacing: CGFloat = 8, contentInset: CGFloat = 12, showsTitleSymbol: Bool = true, contentVerticalInset: CGFloat? = nil, titleHorizontalInset: CGFloat? = nil, titleMinHeight: CGFloat? = nil, radius: CGFloat = 22, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
        self.solid = solid
        self.titleFont = titleFont
        self.titleSpacing = titleSpacing
        self.contentInset = contentInset
        self.showsTitleSymbol = showsTitleSymbol
        self.contentVerticalInset = contentVerticalInset ?? contentInset
        self.titleHorizontalInset = titleHorizontalInset ?? (showsTitleSymbol ? 4 : contentInset)
        self.titleMinHeight = titleMinHeight
        self.radius = radius
    }

    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(titleSpacing)) {
            if !title.isEmpty {
                Group {
                    if showsTitleSymbol {
                        SettingsIconLabel(title, symbol: symbol, spacing: 6)
                            .font(titleFont)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        Text(title)
                            .font(titleFont)
                            .foregroundStyle(theme.palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: titleMinHeight, alignment: .leading)
                .padding(.horizontal, adaptive.visual(titleHorizontalInset))
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, adaptive.visual(contentInset))
            .padding(.vertical, adaptive.visual(contentVerticalInset))
            .background {
                if solid {
                    RoundedRectangle(cornerRadius: adaptive.visual(16)).fill(theme.editorSurface)
                }
            }
            .modifier(SettingsSectionGlass(solid: solid, radius: adaptive.visual(radius)))
        }
    }
}

private struct SettingsSectionGlass: ViewModifier {
    let solid: Bool
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if solid { content } else { content.homeGlass(radius: radius, showsFlowers: false) }
    }
}

/// 固定图标列，让不同 SF Symbol 后的文字保持同一起点。
struct SettingsIconLabel: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let symbol: String
    let spacing: CGFloat
    let iconAlignment: Alignment
    let columnWidth: CGFloat?
    let iconSize: CGFloat?
    let iconWeight: Font.Weight
    @ScaledMetric(relativeTo: .body) private var iconWidth = 26.0

    init(_ title: String, symbol: String, spacing: CGFloat = 12, iconAlignment: Alignment = .center, columnWidth: CGFloat? = nil, iconSize: CGFloat? = nil, iconWeight: Font.Weight = .medium) {
        self.title = title
        self.symbol = symbol
        self.spacing = spacing
        self.iconAlignment = iconAlignment
        self.columnWidth = columnWidth
        self.iconSize = iconSize
        self.iconWeight = iconWeight
    }

    var body: some View {
        HStack(spacing: adaptive.visual(spacing)) {
            Group {
                if let iconSize {
                    SettingsSymbol(symbol: symbol, size: iconSize, weight: iconWeight)
                } else {
                    Image(systemName: symbol)
                }
            }
            .frame(width: adaptive.visual(columnWidth ?? iconWidth), alignment: iconAlignment)
            .accessibilityHidden(true)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 设定相关页面共用图标规范：等比画布、单色及明确字重。
struct SettingsSymbol: View {
    @Environment(\.appLayout) private var adaptive
    let symbol: String
    let size: CGFloat
    var weight: Font.Weight = .medium

    var body: some View {
        Group {
            if symbol == "settings.cherries" {
                SettingsCherriesShape()
                    .stroke(style: StrokeStyle(lineWidth: size / 11, lineCap: .round, lineJoin: .round))
                    .frame(width: adaptive.symbol(size), height: adaptive.symbol(size))
            } else {
                Image(systemName: symbol)
                    .resizable().scaledToFit()
                    .font(.system(size: adaptive.symbol(size), weight: weight))
                    .symbolRenderingMode(.monochrome)
                    .frame(width: adaptive.symbol(size), height: adaptive.symbol(size))
            }
        }
    }
}

/// 沿用花名册／收藏夹的主题色胶囊选中样式，保持设定页原有尺寸和字号。
struct SettingsSegmentedControl<Value: Hashable>: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var selection: Value
    let values: [Value]
    let title: (Value) -> String
    let accessibilityTitle: (Value) -> String
    let label: String
    let fontSize: CGFloat
    var symbol: ((Value) -> String)? = nil
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(4)) {
            ForEach(values, id: \.self) { option in
                Button { selection = option } label: {
                    Group {
                        if let symbol { Image(systemName: symbol(option)) }
                        else { Text(title(option)) }
                    }
                        .font(.system(size: adaptive.text(fontSize, minimum: 12), weight: .regular))
                        .foregroundStyle(selection == option ? theme.palette.surface : theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if selection == option {
                                Capsule()
                                    .fill(LinearGradient(colors: [theme.palette.accent.opacity(0.85), theme.palette.accent],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .shadow(color: theme.palette.surface.opacity(0.18), radius: 5, y: 2)
                            }
                        }
                        .frame(minHeight: adaptive.visualScale < 1 ? AppLayout.interactionHeight : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label)，\(accessibilityTitle(option))")
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(adaptive.visual(2))
        .background {
            Capsule().fill(Color(uiColor: .tertiarySystemFill))
        }
    }
}

private extension AppAppearance {
    var settingsControlTitle: String {
        switch self {
        case .day: "日"
        case .night: "夜"
        case .system: "跟随"
        }
    }
}

/// 本页短开关：保留 Toggle 的绑定和辅助功能语义，缩短轨道而不缩小点击范围。
struct SettingsCompactToggleStyle: ToggleStyle {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var trackWidth = 48.0
    @ScaledMetric(relativeTo: .body) private var trackHeight = 32.0
    @ScaledMetric(relativeTo: .body) private var thumbSize = 24.0
    @ScaledMetric(relativeTo: .body) private var inset = 4.0

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 8)
            Button { configuration.isOn.toggle() } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? theme.palette.accent : Color(uiColor: .tertiarySystemFill))
                    Circle().fill(.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .padding(inset)
                }
                .frame(width: trackWidth, height: trackHeight)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: configuration.isOn)
                .frame(width: max(44, trackWidth), height: max(44, trackHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

/// 设定页局部线条图标，使用同一24单位画布和圆润描边。
private struct SettingsCherriesShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 2, y: 11, width: 9, height: 10))
        p.addEllipse(in: CGRect(x: 13, y: 12, width: 9, height: 10))
        p.move(to: CGPoint(x: 6.5, y: 11))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 12, y: 10))
        p.move(to: CGPoint(x: 17.5, y: 12))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 17, y: 6))
        p.move(to: CGPoint(x: 14, y: 3))
        p.addQuadCurve(to: CGPoint(x: 21, y: 3), control: CGPoint(x: 18, y: 0))
        p.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 18, y: 8))
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}


/// 手动日期仅作为统计纪念日；清空后恢复按本地记录自动读取。
private struct ReviewStartDatesSettings: View {
    @AppStorage(ReviewExclusions.firstListeningDateKey) private var listeningDate = ""
    @AppStorage(ReviewExclusions.firstPurchaseDateKey) private var purchaseDate = ""
    @AppStorage(ReviewExclusions.listeningKey) private var hiddenListening = ""
    @AppStorage(ReviewExclusions.purchaseKey) private var hiddenPurchases = ""
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }) private var works: [Work]
    @Environment(\.appTheme) private var theme
    @State private var automaticListening: Date?
    @State private var automaticPurchase: Date?
    @State private var loaded = false
    @State private var sources = ListeningReviewSources()

    var body: some View {
        Form {
            dateSection("首次收听", saved: $listeningDate, automatic: automaticListening)
            dateSection("首次消费", saved: $purchaseDate, automatic: automaticPurchase)
        }
        .scrollContentBackground(.hidden)
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .environment(\.calendar, ListeningHistory.calendar)
        .styledNavigationTitle("首次日期")
        .task {
            let visible = works.filter { !$0.isDeleted }
            let excludedListeners = ReviewExclusions.decode(hiddenListening)
            let excludedPurchases = ReviewExclusions.decode(hiddenPurchases)
            if let snapshot = await sources.snapshot(visible.filter { !excludedListeners.contains($0.id) }),
               let review = try? await ListeningReviewCache.shared.load(snapshot) {
                automaticListening = review.review.dailyTotals
                    .filter { $0.value > 0 }.keys.compactMap { ListeningHistory.date($0) }.min()
            }
            let metadata = await HomeGreetingCatalog.shared.load(
                HomeGreetingCatalog.Snapshot.unique(visible.filter { !excludedPurchases.contains($0.id) }),
                includingPeople: false, includingInformation: true)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            automaticPurchase = metadata.information.values.compactMap { info in
                info.purchased.flatMap { ListeningHistory.date(ListeningHistory.key($0, calendar: utc)) }
            }.min()
            loaded = true
        }
    }

    private func dateSection(_ title: String, saved: Binding<String>, automatic: Date?) -> some View {
        Section(title) {
            Toggle("手动设置", isOn: Binding(
                get: { !saved.wrappedValue.isEmpty },
                set: { enabled in
                    saved.wrappedValue = enabled ? ListeningHistory.key(min(automatic ?? Date(), Date())) : ""
                }
            ))
            if !saved.wrappedValue.isEmpty {
                DatePicker("日期", selection: Binding(
                    get: { ListeningHistory.date(saved.wrappedValue) ?? Date() },
                    set: { saved.wrappedValue = ListeningHistory.key($0) }
                ), in: ...Date(), displayedComponents: .date)
            } else {
                LabeledContent("自动读取", value: automatic.map { ListeningHistory.key($0) } ?? (loaded ? "暂无日期" : "读取中…"))
            }
        }
    }
}


struct ToolboxRepoTemplates: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.playbackContentClearance) private var bottomClearance

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                let formats = RepoPickFormat.allCases.filter { $0 != .people }
                ForEach(formats, id: \.self) { format in
                    if format != formats.first {
                        Divider().overlay(theme.palette.border.opacity(0.4))
                    }
                    NavigationLink(value: LibraryRoute.repoEditor(format)) {
                        HStack(spacing: adaptive.visual(12)) {
                            Image(systemName: format.icon)
                                .foregroundStyle(theme.palette.accent)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text(format.title).font(.subheadline.weight(.medium))
                            Spacer(minLength: 12)
                            Image(systemName: "chevron.right")
                                .font(.caption2).foregroundStyle(theme.palette.secondaryText)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: AppLayout.interactionHeight + 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(adaptive.visual(HomeSectionMetrics.spacing))
            .homeGlass()
            .padding(.horizontal, adaptive.visual(20))
            .padding(.top, adaptive.visual(12))
        }
        .safeAreaPadding(.bottom, bottomClearance)
        .background { HomeAtmosphere() }
        .styledNavigationTitle("Repo 模板")
        .toolbar(.visible, for: .navigationBar)
    }
}
