import SwiftUI

/// 首页与设置预览共用经典题头，保持背景、字体和渐变一致。
struct HomeWelcomeBanner: View {
    let title: String
    let greeting: String
    let invitation: String
    var usesSettingsFontTrial = false
    var stretchesOnPull = true
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    @ScaledMetric(relativeTo: .largeTitle) private var titleScale: CGFloat = 1
    @ScaledMetric(relativeTo: .subheadline) private var greetingScale: CGFloat = 1

    private var welcomeTitleSize: CGFloat { metrics.text(42, minimum: 32, dynamicScale: titleScale) }
    private var greetingFont: Font {
        if usesSettingsFontTrial { return .system(size: metrics.text(16, minimum: 14, dynamicScale: greetingScale)) }
        return metrics.visualScale == 1 ? .subheadline : .system(size: metrics.text(15, minimum: 14, dynamicScale: greetingScale))
    }

    private var titleFont: Font {
        let text = HomeHeaderPreferences.normalized(title, for: HomeHeaderPreferences.titleKey)
        let containsCJK = text.unicodeScalars.contains {
            (0x3400...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value)
        }
        if containsCJK {
            if usesSettingsFontTrial {
                return .system(size: welcomeTitleSize, weight: metrics.prefersLighterInk ? .medium : .semibold)
            }
            return .system(size: welcomeTitleSize, weight: metrics.prefersLighterInk ? .medium : .semibold, design: .serif)
        }
        return .custom("Baskerville-SemiBoldItalic", fixedSize: welcomeTitleSize)
    }

    var body: some View {
        VStack(spacing: metrics.visual(24)) {
            Text(HomeHeaderPreferences.normalized(title, for: HomeHeaderPreferences.titleKey))
                .font(titleFont)
                .tracking(metrics.visual(0.6))
                .lineLimit(1).minimumScaleFactor(0.45)
                .foregroundStyle(LinearGradient(colors: theme == .day
                    ? [Color(red: 0.74, green: 0.35, blue: 0.48), Color(red: 0.37, green: 0.22, blue: 0.37)]
                    : [Color(red: 1, green: 0.94, blue: 0.84), Color(red: 0.84, green: 0.79, blue: 1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: metrics.visual(10)) {
                Text(HomeHeaderPreferences.normalized(greeting, for: HomeHeaderPreferences.greetingKey))
                Text(HomeHeaderPreferences.normalized(invitation, for: HomeHeaderPreferences.invitationKey))
            }
            .font(greetingFont).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(theme.palette.primaryText).multilineTextAlignment(.center)
        .padding(.horizontal, metrics.visual(24))
        .padding(.top, metrics.visual(96))
        .padding(.bottom, metrics.visual(32))
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { geometry in
                let pull = stretchesOnPull ? max(0, geometry.frame(in: .named("homeScroll")).minY) : 0
                Image(theme == .day ? "HomeWelcomeDay" : "HomeWelcomeNight")
                    .resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height + pull + metrics.visual(theme == .night ? 60 : 12), alignment: .top).clipped()
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white, location: 0.12),
                            .init(color: .white, location: theme == .night ? 0.78 : 0.72),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(width: geometry.size.width)
                    .offset(y: -pull + metrics.visual(theme == .day ? 20 : -48))
            }
        }
        .accessibilityElement(children: .combine)
    }

}
