import SwiftUI

struct MonthlyExportOptions: Equatable {
    var hidesCovers = true
    var coverMode: ArtworkPrivacyMode = .glass
    var hidesNames = false
    var showsCodes = true
    var resolvedCoverMode: ArtworkPrivacyMode? { hidesCovers ? coverMode : nil }
    func name(fallback: String, identity: MonthlyExportIdentity?, placeholder: String = "作品", isTrack: Bool = false) -> String {
        if hidesNames { return placeholder }
        if isTrack { return fallback }
        if showsCodes { return identity?.code ?? "编号未填写" }
        return identity?.title ?? fallback
    }
}

struct MonthlyExportIdentity: Sendable {
    let title: String
    let code: String?
}

/// 导出专用文字选择，不改全局名称或隐私偏好。
struct MonthlyWorkLabel: View {
    let fallback: String
    var identity: MonthlyExportIdentity?
    var placeholder = "作品"
    var isTrack = false
    @Environment(\.monthlyExportOptions) private var options
    @AppStorage(WorkNamePrivacy.key) private var hidesNames = false

    var body: some View { Text(displayedText) }
    private var displayedText: String {
        guard let options else { return hidesNames ? placeholder : fallback }
        return options.name(fallback: fallback, identity: identity, placeholder: placeholder, isTrack: isTrack)
    }
}

extension EnvironmentValues {
    @Entry var monthlyExportOptions: MonthlyExportOptions? = nil
}

struct MonthlyExportOptionsPanel: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var options: MonthlyExportOptions
    let dismiss: () -> Void
    let save: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var coverModeExpanded = false
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 18.0
    @ScaledMetric(relativeTo: .body) private var controlWidth = 156.0
    @ScaledMetric(relativeTo: .footnote) private var controlFontSize = 14.0

    var body: some View {
        ZStack {
            Color.black.opacity(theme == .day ? 0.20 : 0.42)
                .ignoresSafeArea().onTapGesture(perform: dismiss).accessibilityHidden(true)
            VStack(spacing: adaptive.visual(4)) {
                HStack(spacing: adaptive.visual(8)) {
                    Button(action: dismiss) {
                        RosterToolIcon(symbol: "xmark", subdued: true, pageAction: true)
                    }.accessibilityLabel("取消导出")
                    Spacer(minLength: 0)
                    Text("自定义到相册").font(.headline)
                    Spacer(minLength: 0)
                    Button(action: save) {
                        RosterToolIcon(symbol: "checkmark", subdued: true, pageAction: true)
                    }.accessibilityLabel("保存到相册")
                }
                VStack(spacing: 0) {
                    Toggle(isOn: coverVisibility) {
                        settingLabel("隐藏封面", symbol: "lock")
                    }
                    .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(rowHeight)))
                    .toggleStyle(SettingsCompactToggleStyle())
                    if options.hidesCovers {
                        Divider()
                        Button { withAnimation(panelAnimation) { coverModeExpanded.toggle() } } label: {
                            HStack(spacing: adaptive.visual(8)) {
                                settingLabel("隐藏封面模式", symbol: "photo")
                                Spacer(minLength: 8)
                                Text(options.coverMode.title).font(.subheadline).foregroundStyle(theme.palette.accent)
                                Image(systemName: "chevron.down")
                                    .rotationEffect(.degrees(coverModeExpanded ? 180 : 0))
                                    .font(.caption.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(rowHeight))).contentShape(Rectangle())
                        }
                        .accessibilityLabel("隐藏封面模式").accessibilityValue(options.coverMode.title)
                        if coverModeExpanded {
                            ForEach(ArtworkPrivacyMode.allCases, id: \.self) { mode in
                                Button {
                                    withAnimation(panelAnimation) {
                                        options.coverMode = mode
                                        coverModeExpanded = false
                                    }
                                } label: {
                                    HStack {
                                        Text(mode.title)
                                        Spacer(minLength: 8)
                                        if options.coverMode == mode { Image(systemName: "checkmark").accessibilityHidden(true) }
                                    }
                                    .font(.subheadline)
                                    .foregroundStyle(options.coverMode == mode ? theme.palette.accent : theme.palette.primaryText)
                                    .padding(.leading, adaptive.visual(iconWidth + 12)).padding(.trailing, adaptive.visual(4))
                                    .frame(minHeight: 44).contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(options.coverMode == mode ? .isSelected : [])
                            }
                        }
                    }
                    Divider()
                    Toggle(isOn: nameVisibility) {
                        settingLabel("隐藏作品名", symbol: "textformat")
                    }
                    .frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(rowHeight)))
                    .toggleStyle(SettingsCompactToggleStyle())
                    if !options.hidesNames {
                        Divider()
                        HStack(spacing: adaptive.visual(8)) {
                            settingLabel("名称显示", symbol: "number")
                            Spacer(minLength: 8)
                            SettingsSegmentedControl(selection: $options.showsCodes, values: [false, true],
                                title: { $0 ? "门牌号" : "作品名" }, accessibilityTitle: { $0 ? "门牌号" : "作品名" },
                                label: "名称显示", fontSize: controlFontSize)
                                .frame(width: max(3 * AppLayout.interactionHeight, adaptive.visual(controlWidth)))
                        }.frame(minHeight: max(AppLayout.interactionHeight, adaptive.visual(rowHeight)))
                    }
                }
                .appFormFont(.body)
            }
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .padding(.horizontal, adaptive.visual(20)).padding(.top, adaptive.visual(12)).padding(.bottom, adaptive.visual(20))
            .frame(maxWidth: 320)
            .homeGlass(radius: adaptive.visual(24), showsFlowers: false)
            .background {
                if theme == .day { HomeSettingsCardSurface(radius: 24) }
                else { RoundedRectangle(cornerRadius: adaptive.visual(24)).fill(theme.palette.backgroundBottom) }
            }
            .padding(.horizontal, adaptive.visual(24))
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, dismiss)
        }
    }

    // 和现有短开关使用同一条0.16秒曲线，让滑块、行位置和玻璃框共同变化。
    private var panelAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.16) }

    private var coverVisibility: Binding<Bool> {
        Binding(get: { options.hidesCovers }, set: { visible in
            withAnimation(panelAnimation) {
                options.hidesCovers = visible
                // 同一事务收起子选项，避免onChange再触发第二段面板动画。
                if !visible { coverModeExpanded = false }
            }
        })
    }

    private var nameVisibility: Binding<Bool> {
        Binding(get: { options.hidesNames }, set: { hidden in
            withAnimation(panelAnimation) { options.hidesNames = hidden }
        })
    }

    private func settingLabel(_ title: String, symbol: String) -> some View {
        SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: iconWidth, iconSize: iconWidth, iconWeight: .medium)
    }
}
