import SwiftUI

/// 双列文件夹共用外形；标题和成员数量放挡板内，统计由外层展示。
struct GlassFolderCard: View {
    let title: String
    let countText: String
    var covers: [URL] = []
    @Environment(\.appTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let floor = width * 0.82
            let backTop = width * 0.08
            let frontTop = width * 0.30
            let frontHeight = width * 0.54
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(
                        colors: [theme.palette.accent.opacity(0.56), theme.palette.accent.opacity(0.28)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                    }
                    .frame(width: width - 24, height: floor - backTop)
                    .offset(x: 12, y: backTop)
                if !covers.isEmpty {
                    ZStack(alignment: .topLeading) {
                    ForEach(Array(covers.reversed().enumerated()), id: \.offset) { index, url in
                        let primary = index == covers.count - 1
                        let depth = covers.count - 1 - index
                        let height = floor - width * (primary ? 0.13 : 0.16) - Double(depth) * 5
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
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .rotationEffect(.degrees(primary ? -5 : (depth == 1 ? -11 : 8)), anchor: .bottom)
                            .shadow(color: theme.palette.primaryText.opacity(0.10), radius: 4, y: 2)
                            .position(x: width / 2 + (primary ? 0 : (depth == 1 ? -10 : 10)), y: floor - height / 2 - width * 0.07)
                    }
                    }.frame(width: width, height: floor).clipped()
                }
                GlassFolderFrontPanel().frame(height: frontHeight).offset(y: frontTop)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(countText).font(.caption).foregroundStyle(theme == .day ? theme.palette.primaryText : theme.palette.secondaryText)
                }.padding(.horizontal, 16)
                    .frame(height: frontHeight - 20, alignment: .bottomLeading).offset(y: frontTop + 10)
            }
        }.aspectRatio(1 / 0.86, contentMode: .fit)
        .foregroundStyle(theme.palette.primaryText)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + "，" + countText)
        .accessibilityHint("打开文件夹")
    }
}

struct GlassFolderFrontPanel: View {
    var tint: LinearGradient?
    var exporting = false
    var baseColor: Color?
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var usesSharedNightColors: Bool { theme == .night && baseColor == nil }
    private let nightGlassTint = Color(red: 59 / 255, green: 51 / 255, blue: 94 / 255)

    var body: some View {
        let surface = baseColor ?? (usesSharedNightColors ? nightGlassTint : theme.palette.surface)
        ZStack {
            if reduceTransparency {
                GlassFolderFront().fill(surface)
            } else if exporting {
                GlassFolderFront().fill(surface.opacity(0.36))
            } else {
                GlassFolderFront().fill(.thinMaterial).opacity(0.64)
                if usesSharedNightColors {
                    GlassFolderFront().fill(LinearGradient(
                        colors: [nightGlassTint.opacity(0.14), nightGlassTint.opacity(0.22)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    GlassFolderFront().fill(LinearGradient(
                        colors: [(baseColor ?? .white).opacity(0.08),
                                 (baseColor ?? theme.palette.accent).opacity(0.04)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            if usesSharedNightColors { GlassFolderFront().fill(NightReferenceGlass.violetTint) }
            if let tint { GlassFolderFront().fill(tint) }
            GlassFolderFront().stroke(LinearGradient(
                colors: [.white.opacity(theme == .day ? 0.85 : 0.24),
                         (usesSharedNightColors ? nightGlassTint : theme.palette.border).opacity(0.25),
                         .white.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.6)
            GlassFolderFront().fill(LinearGradient(colors: [.clear, theme.palette.primaryText.opacity(0.07)], startPoint: .center, endPoint: .bottom))
        }.shadow(color: theme.palette.primaryText.opacity(0.16), radius: 10, y: 6)
    }
}

/// 按本轮用户截图恢复圆角微斜挡板，不再使用上一版方正高挡板。
private struct GlassFolderFront: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 20, y: 0))
        path.addLine(to: CGPoint(x: w * 0.31, y: 0))
        path.addCurve(to: CGPoint(x: w * 0.53, y: 18), control1: CGPoint(x: w * 0.40, y: 0), control2: CGPoint(x: w * 0.43, y: 18))
        path.addLine(to: CGPoint(x: w - 20, y: 18))
        path.addQuadCurve(to: CGPoint(x: w, y: 40), control: CGPoint(x: w + 2, y: 18))
        path.addLine(to: CGPoint(x: w - 6, y: h - 20))
        path.addQuadCurve(to: CGPoint(x: w - 28, y: h), control: CGPoint(x: w - 8, y: h))
        path.addLine(to: CGPoint(x: 28, y: h))
        path.addQuadCurve(to: CGPoint(x: 6, y: h - 20), control: CGPoint(x: 8, y: h))
        path.addLine(to: CGPoint(x: 0, y: 22))
        path.addQuadCurve(to: CGPoint(x: 20, y: 0), control: CGPoint(x: -2, y: 0))
        path.closeSubpath()
        return path
    }
}

/// 收藏夹、播放列表及CV／社团的双列入口；沿用已有封面与统计值。
struct LibraryFolderCard: View {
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
        VStack(alignment: .leading, spacing: 8) {
            GlassFolderCard(title: title, countText: countText, covers: displayedCovers)
            if spendingLine != nil || !statistics.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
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
