import SwiftUI

/// 双列文件夹共用外形；标题和成员数量放挡板内，统计由外层展示。
struct GlassFolderCard: View {
    let title: String
    let countText: String
    var covers: [URL] = []
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .subheadline) private var dynamicScale: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let floor = width * 0.82
            let backTop = width * 0.08
            let frontTop = width * 0.30
            let frontHeight = width * 0.54
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: layout.visual(18))
                    .fill(LinearGradient(
                        colors: [theme.palette.accent.opacity(0.56), theme.palette.accent.opacity(0.28)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: layout.visual(18))
                            .strokeBorder(.white.opacity(0.28), lineWidth: layout.stroke(0.6))
                    }
                    .frame(width: max(0, width - layout.visual(24)), height: floor - backTop)
                    .offset(x: layout.visual(12), y: backTop)
                if !covers.isEmpty {
                    ZStack(alignment: .topLeading) {
                    ForEach(Array(covers.reversed().enumerated()), id: \.offset) { index, url in
                        let primary = index == covers.count - 1
                        let depth = covers.count - 1 - index
                        let height = floor - width * (primary ? 0.13 : 0.16) - CGFloat(depth) * layout.visual(5)
                        LocalArtwork(url: url)
                            .frame(width: width * (primary ? 0.69 : 0.64), height: height)
                            .overlay {
                                if !primary {
                                    ZStack {
                                        theme.palette.accent.opacity(0.12)
                                        Color.black.opacity(depth == 1 ? 0.10 : 0.18)
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: layout.visual(16)))
                            .rotationEffect(.degrees(primary ? -5 : (depth == 1 ? -11 : 8)), anchor: .bottom)
                            .shadow(color: theme.palette.primaryText.opacity(0.10), radius: 4, y: 2)
                            .position(x: width / 2 + (primary ? 0 : layout.visual(depth == 1 ? -10 : 10)), y: floor - height / 2 - width * 0.07)
                    }
                    }.frame(width: width, height: floor).clipped()
                }
                GlassFolderFrontPanel(scale: layout.visualScale).frame(height: frontHeight).offset(y: frontTop)
                VStack(alignment: .leading, spacing: layout.visual(4)) {
                    Text(title)
                        .font(.system(size: layout.text(15, minimum: 14, dynamicScale: dynamicScale),
                                      weight: layout.prefersLighterInk ? .medium : .semibold)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(countText).font(.caption).foregroundStyle(theme == .day ? theme.palette.primaryText : theme.palette.secondaryText)
                }.padding(.horizontal, layout.visual(16))
                    .frame(height: max(0, frontHeight - layout.visual(20)), alignment: .bottomLeading)
                    .offset(y: frontTop + layout.visual(10))
            }
        }.aspectRatio(1 / 0.86, contentMode: .fit)
        .foregroundStyle(theme.palette.primaryText)
        .contentShape(RoundedRectangle(cornerRadius: layout.visual(18)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + "，" + countText)
        .accessibilityHint("打开文件夹")
    }
}

struct GlassFolderFrontPanel: View {
    var tint: LinearGradient?
    var exporting = false
    var baseColor: Color?
    var scale: CGFloat = 1
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var usesSharedNightColors: Bool { theme == .night && baseColor == nil }
    private let nightGlassTint = Color(red: 59 / 255, green: 51 / 255, blue: 94 / 255)

    var body: some View {
        let front = GlassFolderFront(scale: scale)
        let surface = baseColor ?? (usesSharedNightColors ? nightGlassTint : theme.palette.surface)
        ZStack {
            if reduceTransparency {
                front.fill(surface)
            } else if exporting {
                front.fill(surface.opacity(0.36))
            } else {
                front.fill(.thinMaterial).opacity(0.64)
                if usesSharedNightColors {
                    front.fill(LinearGradient(
                        colors: [nightGlassTint.opacity(0.14), nightGlassTint.opacity(0.22)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    front.fill(LinearGradient(
                        colors: [(baseColor ?? .white).opacity(0.08),
                                 (baseColor ?? theme.palette.accent).opacity(0.04)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            if usesSharedNightColors { front.fill(NightReferenceGlass.violetTint) }
            if let tint { front.fill(tint) }
            front.stroke(LinearGradient(
                colors: [.white.opacity(theme == .day ? 0.85 : 0.24),
                         (usesSharedNightColors ? nightGlassTint : theme.palette.border).opacity(0.25),
                         .white.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: max(0.5, 0.6 * scale))
            front.fill(LinearGradient(colors: [.clear, theme.palette.primaryText.opacity(0.07)], startPoint: .center, endPoint: .bottom))
        }.shadow(color: theme.palette.primaryText.opacity(0.16), radius: 10, y: 6)
    }
}

/// 按本轮用户截图恢复圆角微斜挡板，不再使用上一版方正高挡板。
private struct GlassFolderFront: Shape {
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 20 * scale, y: 0))
        path.addLine(to: CGPoint(x: w * 0.31, y: 0))
        path.addCurve(to: CGPoint(x: w * 0.53, y: 18 * scale), control1: CGPoint(x: w * 0.40, y: 0), control2: CGPoint(x: w * 0.43, y: 18 * scale))
        path.addLine(to: CGPoint(x: w - 20 * scale, y: 18 * scale))
        path.addQuadCurve(to: CGPoint(x: w, y: 40 * scale), control: CGPoint(x: w + 2 * scale, y: 18 * scale))
        path.addLine(to: CGPoint(x: w - 6 * scale, y: h - 20 * scale))
        path.addQuadCurve(to: CGPoint(x: w - 28 * scale, y: h), control: CGPoint(x: w - 8 * scale, y: h))
        path.addLine(to: CGPoint(x: 28 * scale, y: h))
        path.addQuadCurve(to: CGPoint(x: 6 * scale, y: h - 20 * scale), control: CGPoint(x: 8 * scale, y: h))
        path.addLine(to: CGPoint(x: 0, y: 22 * scale))
        path.addQuadCurve(to: CGPoint(x: 20 * scale, y: 0), control: CGPoint(x: -2 * scale, y: 0))
        path.closeSubpath()
        return path
    }
}

/// 收藏夹、播放列表及CV／社团的双列入口；沿用已有封面与统计值。
struct LibraryFolderCard: View {
    @Environment(\.appLayout) private var adaptive
    let cover: URL?
    let title: String
    let countText: String
    var covers: [URL] = []
    var statistics: [String] = []
    var spendingLine: SingleLineNumber?
    @Environment(\.appTheme) private var theme
    private var displayedCovers: [URL] {
        guard let cover else { return covers }
        return [cover] + covers.filter { $0 != cover }.prefix(2)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
            GlassFolderCard(title: title, countText: countText, covers: displayedCovers)
            if spendingLine != nil || !statistics.isEmpty {
                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                    spendingLine?.font(.caption2).foregroundStyle(theme.palette.secondaryText)
                    ForEach(statistics, id: \.self) { text in
                        Text(text).font(.caption2).foregroundStyle(theme.palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
