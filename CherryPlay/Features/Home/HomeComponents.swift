import SwiftUI

/// 首页与回顾卡片的相邻内容行使用同一个间距。
enum HomeSectionMetrics {
    static let spacing: CGFloat = 16
}

/// 排行题头的可见箭头贴合标题高度，点击区域仍至少44点。
struct HomeRankingOrderButton: View {
    @Binding var descending: Bool
    let title: String
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .headline) private var diameter: CGFloat = 24
    private var hitSize: CGFloat { max(44, diameter) }
    var body: some View {
        Button { descending.toggle() } label: {
            Image(systemName: descending ? "arrow.down" : "arrow.up")
                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                .frame(width: diameter, height: diameter)
                .background(theme.palette.surface.opacity(0.3), in: Circle())
                .overlay { Circle().strokeBorder(theme.palette.border.opacity(0.8), lineWidth: 1) }
                .frame(width: hitSize, height: hitSize).contentShape(Rectangle())
                .padding(-(hitSize - diameter) / 2)
        }.buttonStyle(.plain)
            .accessibilityLabel("\(title)，切换排序，当前\(descending ? "从高到低" : "从低到高")")
    }
}

/// 首页指名榜、待听列表与回顾排行共用序号的字体、颜色及宽度。
struct HomeRankNumber: View {
    let position: Int
    var metrics: AppLayout.Metrics = .reference
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Text(String(position)).font(.system(.headline, design: .rounded)).monospacedDigit()
            .foregroundStyle(position == 1 ? theme.palette.accent : theme.palette.secondaryText)
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: typeSize.isAccessibilitySize ? nil : metrics.visual(22))
    }
}

/// 首页统一的玻璃边界；不改变其他页面的 ModuleCard。
private struct HomeGlass: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat
    var artwork = false
    var showsFlowers = true
    var translucentArtwork = false
    var softEdges = false
    private let nightTint = Color(red: 0.20, green: 0.22, blue: 0.42)

    @ViewBuilder func body(content: Content) -> some View {
        if usesNeutralPlayerControls && !artwork && !translucentArtwork && !showsFlowers {
            content.background { NeutralPlayerGlass(radius: radius) }
        } else if #available(iOS 26, *), theme == .day, !artwork, !translucentArtwork, !reduceTransparency {
            content.background {
                DayReferenceGlass(radius: radius, softEdges: softEdges)
                if showsFlowers { HomeFloralEtching(theme: theme).clipShape(RoundedRectangle(cornerRadius: radius)) }
            }
        } else if #available(iOS 26, *), theme == .day, translucentArtwork, !reduceTransparency {
            content.glassEffect(.clear.tint(theme.palette.surface.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: radius))
        } else if #available(iOS 26, *), theme == .night, translucentArtwork, !reduceTransparency {
            content.background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(.clear)
                    .glassEffect(.regular.tint(nightTint.opacity(0.20)),
                                 in: RoundedRectangle(cornerRadius: radius))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius)
                            .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.21, blue: 0.38).opacity(0.20),
                                                          Color(red: 0.18, green: 0.21, blue: 0.38).opacity(0.25)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: radius).fill(NightReferenceGlass.violetTint)
                    }
            }
        } else if #available(iOS 26, *), theme == .night, !reduceTransparency {
            content
                .background {
                    NightReferenceGlass(radius: radius, showsReflections: !softEdges)
                    if !artwork && showsFlowers {
                        HomeFloralEtching(theme: theme)
                            .clipShape(RoundedRectangle(cornerRadius: radius))
                    }
                }
        } else {
            content
                .background {
                    let shape = RoundedRectangle(cornerRadius: radius)
                    if reduceTransparency {
                        shape.fill(theme == .day ? theme.palette.surface : Color(red: 0.16, green: 0.19, blue: 0.30))
                    } else {
                        shape.fill(.ultraThinMaterial).opacity(theme == .day && !artwork ? 0.72 : 1)
                        shape.fill(theme == .day
                                   ? (artwork ? Color(red: 0.92, green: 0.76, blue: 0.82).opacity(0.24) : theme.palette.surface.opacity(0.16))
                                   : nightTint.opacity(0.15))
                        shape.fill(LinearGradient(stops: [
                            .init(color: theme == .day ? .white.opacity(artwork ? 0.10 : 0.10) : Color(red: 1, green: 0.87, blue: 0.64).opacity(0.055), location: 0),
                            .init(color: .white.opacity(theme == .day ? (artwork ? 0.025 : 0.04) : 0), location: 0.42),
                            .init(color: theme.palette.accent.opacity(theme == .day ? (artwork ? 0.06 : 0.025) : 0.025), location: 1)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    if theme == .night { shape.fill(NightReferenceGlass.violetTint) }
                    if !artwork && showsFlowers {
                        HomeFloralEtching(theme: theme).clipShape(shape)
                    }
                }
                .overlay {
                    if softEdges {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(theme.palette.accent.opacity(0.10), lineWidth: 0.5)
                    } else {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(LinearGradient(colors: [
                                .white.opacity(theme == .day ? 0.90 : 0.12),
                                (theme == .day ? theme.palette.border.opacity(0.85) : theme.palette.accent.opacity(0.025)),
                                .white.opacity(theme == .day ? 0.65 : 0.015),
                                .white.opacity(theme == .day ? 0.80 : 0.08)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                }
                .shadow(color: theme.palette.accent.opacity(softEdges ? 0 : (theme == .day ? 0.08 : 0.04)), radius: 14, y: 5)
        }
    }
}

/// 浅浅的花瓣刻纹：只装饰外层玻璃边角，不参与交互与朗读。
struct HomeFloralEtching: View {
    let theme: AppTheme
    var showsWholeFlower = false

    var body: some View {
        Canvas { context, size in
            let ink = theme == .day
                ? Color(red: 0.66, green: 0.30, blue: 0.43)
                : Color(red: 1, green: 0.87, blue: 0.69)
            if showsWholeFlower {
                let radius = min(size.width, size.height) * 0.42
                drawFlower(in: &context, at: CGPoint(x: size.width - radius - 3, y: size.height - radius - 3),
                           radius: radius, rotation: 0.25, ink: ink, opacity: 0.11)
            } else {
                drawFlower(in: &context, at: CGPoint(x: size.width - (theme == .day ? 13 : 27),
                                                    y: size.height - (theme == .day ? 15 : 36)),
                           radius: theme == .day ? 39 : 32, rotation: 0.25, ink: ink, opacity: 0.11)
                if theme == .day {
                    drawFlower(in: &context, at: CGPoint(x: size.width - 56, y: size.height - 5),
                               radius: 18, rotation: -0.35, ink: ink, opacity: 0.07)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawFlower(in context: inout GraphicsContext, at center: CGPoint,
                            radius: CGFloat, rotation: Double, ink: Color, opacity: Double) {
        var flower = context
        flower.translateBy(x: center.x, y: center.y)
        flower.rotate(by: .radians(rotation))
        flower.scaleBy(x: radius, y: radius)
        if theme == .day {
            let petal = Path { path in
                path.move(to: CGPoint(x: 0, y: -0.10))
                path.addCurve(to: CGPoint(x: -0.13, y: -0.98),
                              control1: CGPoint(x: -0.53, y: -0.48), control2: CGPoint(x: -0.42, y: -0.95))
                path.addLine(to: CGPoint(x: 0, y: -0.84))
                path.addLine(to: CGPoint(x: 0.13, y: -0.98))
                path.addCurve(to: CGPoint(x: 0, y: -0.10),
                              control1: CGPoint(x: 0.42, y: -0.95), control2: CGPoint(x: 0.53, y: -0.48))
                path.closeSubpath()
            }
            for index in 0..<5 {
                var rotated = flower
                rotated.rotate(by: .degrees(Double(index) * 72))
                rotated.fill(petal, with: .color(ink.opacity(opacity * 0.22)))
                rotated.stroke(petal, with: .color(ink.opacity(opacity)), lineWidth: 0.025)
            }
            flower.fill(Path(ellipseIn: CGRect(x: -0.07, y: -0.07, width: 0.14, height: 0.14)),
                        with: .color(ink.opacity(opacity)))
        } else {
            // 俯视绽放的玫瑰：不对称外瓣、三片内瓣和偏心花蕊。
            // 曲线保持疏朗，避免多层等距圆圈变成卷菜状。
            let outline = Path { path in
                path.move(to: CGPoint(x: -0.12, y: -0.89))
                path.addCurve(to: CGPoint(x: 0.48, y: -0.63), control1: CGPoint(x: 0.16, y: -1.02), control2: CGPoint(x: 0.51, y: -0.91))
                path.addCurve(to: CGPoint(x: 0.84, y: -0.16), control1: CGPoint(x: 0.78, y: -0.69), control2: CGPoint(x: 0.97, y: -0.35))
                path.addCurve(to: CGPoint(x: 0.65, y: 0.45), control1: CGPoint(x: 1.02, y: 0.11), control2: CGPoint(x: 0.91, y: 0.46))
                path.addCurve(to: CGPoint(x: 0.12, y: 0.83), control1: CGPoint(x: 0.56, y: 0.78), control2: CGPoint(x: 0.31, y: 0.95))
                path.addCurve(to: CGPoint(x: -0.46, y: 0.64), control1: CGPoint(x: -0.18, y: 0.98), control2: CGPoint(x: -0.48, y: 0.88))
                path.addCurve(to: CGPoint(x: -0.82, y: 0.12), control1: CGPoint(x: -0.77, y: 0.69), control2: CGPoint(x: -0.99, y: 0.36))
                path.addCurve(to: CGPoint(x: -0.58, y: -0.48), control1: CGPoint(x: -1.00, y: -0.14), control2: CGPoint(x: -0.83, y: -0.47))
                path.addCurve(to: CGPoint(x: -0.12, y: -0.89), control1: CGPoint(x: -0.59, y: -0.80), control2: CGPoint(x: -0.36, y: -0.99))
                path.closeSubpath()
            }
            let petals = Path { path in
                path.move(to: CGPoint(x: -0.58, y: -0.48))
                path.addCurve(to: CGPoint(x: 0.48, y: -0.63), control1: CGPoint(x: -0.22, y: -0.34), control2: CGPoint(x: 0.03, y: -0.71))
                path.move(to: CGPoint(x: 0.84, y: -0.16))
                path.addCurve(to: CGPoint(x: 0.23, y: 0.43), control1: CGPoint(x: 0.47, y: -0.25), control2: CGPoint(x: 0.63, y: 0.27))
                path.move(to: CGPoint(x: 0.65, y: 0.45))
                path.addCurve(to: CGPoint(x: -0.27, y: 0.43), control1: CGPoint(x: 0.25, y: 0.68), control2: CGPoint(x: -0.01, y: 0.26))
                path.move(to: CGPoint(x: -0.46, y: 0.64))
                path.addCurve(to: CGPoint(x: -0.36, y: -0.22), control1: CGPoint(x: -0.33, y: 0.34), control2: CGPoint(x: -0.67, y: 0.08))
                path.move(to: CGPoint(x: -0.40, y: -0.27))
                path.addCurve(to: CGPoint(x: 0.30, y: -0.30), control1: CGPoint(x: -0.23, y: -0.56), control2: CGPoint(x: 0.18, y: -0.54))
                path.addCurve(to: CGPoint(x: 0.24, y: 0.35), control1: CGPoint(x: 0.58, y: -0.22), control2: CGPoint(x: 0.57, y: 0.18))
                path.addCurve(to: CGPoint(x: -0.38, y: 0.09), control1: CGPoint(x: -0.03, y: 0.42), control2: CGPoint(x: -0.47, y: 0.38))
                path.addCurve(to: CGPoint(x: -0.40, y: -0.27), control1: CGPoint(x: -0.48, y: -0.04), control2: CGPoint(x: -0.48, y: -0.16))
                path.move(to: CGPoint(x: -0.19, y: -0.07))
                path.addCurve(to: CGPoint(x: 0.16, y: -0.20), control1: CGPoint(x: -0.18, y: -0.32), control2: CGPoint(x: 0.13, y: -0.38))
                path.addCurve(to: CGPoint(x: 0.02, y: 0.17), control1: CGPoint(x: 0.39, y: -0.11), control2: CGPoint(x: 0.24, y: 0.15))
                path.addCurve(to: CGPoint(x: -0.07, y: -0.10), control1: CGPoint(x: -0.22, y: 0.25), control2: CGPoint(x: -0.24, y: -0.04))
                path.addQuadCurve(to: CGPoint(x: 0.06, y: 0.02), control: CGPoint(x: 0.16, y: -0.20))
            }
            let stroke = StrokeStyle(lineWidth: 0.022, lineCap: .round, lineJoin: .round)
            flower.fill(outline, with: .color(ink.opacity(opacity * 0.08)))
            flower.stroke(outline, with: .color(ink.opacity(opacity * 0.85)), style: stroke)
            flower.stroke(petals, with: .color(ink.opacity(opacity)), style: stroke)
        }
    }
}

extension View {
    func homeGlass(radius: CGFloat = 22, artwork: Bool = false, showsFlowers: Bool = true, translucentArtwork: Bool = false, softEdges: Bool = false) -> some View {
        modifier(HomeGlass(radius: radius, artwork: artwork, showsFlowers: showsFlowers, translucentArtwork: translucentArtwork, softEdges: softEdges))
    }
}

/// 标题上方与下方共用同一留白；角标点击区域不参与题头高度。
struct HomeSection<Accessory: View, Content: View>: View {
    let title: String
    var showsFlowers = true
    var titleStyle: Font.TextStyle = .title2
    var compactHeading = false
    var homeMetrics: AppLayout.Metrics? = nil
    private var metrics: AppLayout.Metrics { homeMetrics ?? .reference }
    @ScaledMetric(relativeTo: .title2) private var headingScale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize
    private var sectionInset: CGFloat { metrics.visual(HomeSectionMetrics.spacing) }

    private var headingFont: Font {
        guard metrics.visualScale < 1, titleStyle == .title2 else {
            return .system(titleStyle, design: .rounded).weight(.bold)
        }
        return .system(size: metrics.text(22, minimum: 19, dynamicScale: headingScale),
                       weight: metrics.prefersLighterInk ? .semibold : .bold, design: .rounded)
    }
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeading ? metrics.visual(10) : sectionInset) {
            let header = Text(title).font(headingFont).italic().tracking(metrics.visual(0.6))
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if typeSize.isAccessibilitySize && homeMetrics != nil {
                VStack(alignment: .leading, spacing: metrics.visual(10)) {
                    header
                    accessory().font(.caption)
                }
            } else {
                HStack(alignment: .top, spacing: metrics.visual(12)) {
                    header
                    Spacer(minLength: 0)
                    accessory().font(.caption)
                }
            }
            content()
        }
        .padding([.horizontal, .bottom], sectionInset)
        .padding(.top, compactHeading ? metrics.visual(12) : sectionInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeGlass(radius: metrics.visual(22), showsFlowers: showsFlowers)
    }
}

/// 保留原题头基线，角标的点击留白独立于可见玻璃。
struct HomeSectionActionLabel: View {
    let title: String
    var showsChevron = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics

    var body: some View {
        let height = metrics.visual(26)
        let inset = (AppLayout.interactionHeight - height) / 2
        HStack(spacing: metrics.visual(4)) {
            Text(title)
            if showsChevron {
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(theme.palette.secondaryText)
        .padding(.horizontal, metrics.visual(10))
        .frame(minWidth: AppLayout.interactionHeight, minHeight: height)
        .homeGlass(radius: height / 2, showsFlowers: false, softEdges: true)
        .padding(.vertical, inset)
        .contentShape(Rectangle())
        .padding(.vertical, -inset)
    }
}

/// 放大的封面在卡片左侧向右淡出，文字自然撑开卡片高度。
struct HomeArtworkCard<Content: View>: View {
    let cover: URL?
    var minimumHeight: CGFloat = 152
    var leadingFraction: CGFloat = 0.43
    var contentPadding: CGFloat = 12
    @ViewBuilder let content: () -> Content
    @Environment(\.appLayout) private var metrics
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                LocalArtwork(url: cover).frame(height: metrics.visual(180))
                    .mask(LinearGradient(colors: [.white, .white, .clear], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
            }
            if typeSize.isAccessibilitySize {
                content().frame(maxWidth: .infinity, alignment: .leading)
                    .padding(metrics.visual(contentPadding))
            } else {
                HomeArtworkLayout(minimumHeight: metrics.visual(minimumHeight), leadingFraction: leadingFraction,
                                  padding: metrics.visual(contentPadding)) {
                    content().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !typeSize.isAccessibilitySize {
                GeometryReader { geometry in
                    LocalArtwork(url: cover)
                        .frame(width: geometry.size.width * 0.68, height: geometry.size.height)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.44),
                                .init(color: .white.opacity(0.15), location: 0.80),
                                .init(color: .clear, location: 1)
                            ], startPoint: .leading, endPoint: .trailing)
                        }
                }
                .accessibilityHidden(true)
            }
        }
        .homeGlass(radius: metrics.visual(16), artwork: true)
        .clipShape(RoundedRectangle(cornerRadius: metrics.visual(16)))
    }
}

/// 根据完整卡片宽度测量右侧文字，避免链接标签按内容宽度收缩。
struct HomeArtworkLayout: Layout {
    let minimumHeight: CGFloat
    let leadingFraction: CGFloat
    let padding: CGFloat
    var fillsProposedHeight = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        let contentWidth = max(1, width * (1 - leadingFraction) - padding)
        let height = subviews.first?.sizeThatFits(.init(width: contentWidth, height: nil)).height ?? 0
        let naturalHeight = max(minimumHeight, height + padding * 2)
        return CGSize(width: width, height: fillsProposedHeight ? max(naturalHeight, proposal.height ?? 0) : naturalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let contentWidth = max(1, bounds.width * (1 - leadingFraction) - padding)
        guard let content = subviews.first else { return }
        let size = content.sizeThatFits(.init(width: contentWidth, height: nil))
        content.place(at: CGPoint(x: bounds.minX + bounds.width * leadingFraction,
                                  y: bounds.midY - size.height / 2),
                      anchor: .topLeading, proposal: .init(width: contentWidth, height: size.height))
    }
}

/// 首页的静态氛围光，为玻璃提供粉、酒红与暖金色的透射背景。
struct HomeAtmosphere: View {
    var body: some View { AppAtmosphere() }
}

/// 「本日出勤」以及相关页共用的横向卡片间距。
struct HomeHorizontalShelf<Content: View>: View {
    let metrics: AppLayout.Metrics
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: metrics.visual(12)) { content() }
        }
    }
}

struct HomeDutyPortraitCard: View {
    let entry: PickEntry
    let metrics: AppLayout.Metrics
    var compactHeight = false
    enum Appearance: String {
        case leading = "主角"
        case supporting = "出场"
    }
    var appearance: Appearance? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var personTitleScale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo,
                         photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
            PortraitGlassFade()
            VStack(alignment: .leading, spacing: metrics.visual(8)) {
                Text(entry.name)
                    .font(metrics.visualScale == 1 ? .system(.headline, design: .serif).weight(.semibold)
                          : .system(size: metrics.text(17, minimum: 15, dynamicScale: personTitleScale),
                                    weight: metrics.prefersLighterInk ? .medium : .semibold, design: .serif))
                    .tracking(metrics.visual(0.4)).lineLimit(2)
                if !entry.leadingActor.isEmpty {
                    Text("CV · \(entry.leadingActor)").font(.caption2).lineLimit(1)
                }
            }
            .foregroundStyle(theme.palette.primaryText)
            .padding(metrics.visual(12))
        }
        .frame(width: metrics.visual(typeSize.isAccessibilitySize ? 230 : 150),
               height: metrics.visual(typeSize.isAccessibilitySize ? (compactHeight ? 282 : 310) : (compactHeight ? 188 : 218)))
        .overlay(alignment: .topLeading) {
            if let appearance {
                CoverBadge(title: appearance.rawValue, leading: appearance == .leading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: metrics.visual(18)))
        .padding(metrics.visual(5)).homeGlass(radius: metrics.visual(23), artwork: true, showsFlowers: false)
        .accessibilityElement(children: .combine)
        .accessibilityHint("打开人物名片")
    }
}

struct CoverBadge: View {
    let title: String
    let leading: Bool
    var backgroundOpacity: Double = 1
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics

    var body: some View {
        let ink = leading ? PickTagColor.rose.ink(for: theme) : PickTagColor.lavender.ink(for: theme)
        Text(title).font(.caption2.weight(leading ? .bold : .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, metrics.visual(8)).padding(.vertical, metrics.visual(4))
            .background {
                Capsule().fill(ink.opacity(leading ? 0.22 : 0.10))
                    .background(.thinMaterial, in: Capsule())
                    .opacity(backgroundOpacity)
            }
            .overlay {
                Capsule().strokeBorder(ink.opacity(leading ? 0.46 : 0.20), lineWidth: metrics.stroke(0.75))
            }
            .padding(metrics.visual(8))
    }
}
