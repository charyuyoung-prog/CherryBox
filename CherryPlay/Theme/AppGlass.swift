import SwiftUI

private struct NeutralPlayerControlsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesNeutralPlayerControls: Bool {
        get { self[NeutralPlayerControlsKey.self] }
        set { self[NeutralPlayerControlsKey.self] = newValue }
    }
}

struct NeutralPlayerGlass: View {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appLayout) private var layout

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(reduceTransparency ? Color.white : DaytimePlayerColors.coverToolFill)
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(DaytimePlayerColors.coverToolOutline, lineWidth: 0.5)
            }
    }
}

/// 各页面共用首页的玻璃配色；花纹由首页单独叠加。
private struct AppGlass: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.usesNeutralPlayerControls) private var usesNeutralPlayerControls
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appLayout) private var layout
    var radius: CGFloat
    var artwork = false
    private let nightTint = Color(red: 0.20, green: 0.22, blue: 0.42)

    @ViewBuilder func body(content: Content) -> some View {
        if usesNeutralPlayerControls && !artwork {
            content.background { NeutralPlayerGlass(radius: radius) }
        } else if #available(iOS 26, *), theme == .day, !artwork, !reduceTransparency {
            content.background { DayReferenceGlass(radius: radius) }
        } else if #available(iOS 26, *), theme == .night, !reduceTransparency {
            content
                .background { NightReferenceGlass(radius: radius) }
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
                }
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(LinearGradient(colors: [
                            .white.opacity(theme == .day ? 0.90 : 0.12),
                            (theme == .day ? theme.palette.border.opacity(0.85) : theme.palette.accent.opacity(0.025)),
                            .white.opacity(theme == .day ? 0.65 : 0.015),
                            .white.opacity(theme == .day ? 0.80 : 0.08)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: layout.stroke(1))
                }
                .shadow(color: theme.palette.accent.opacity(theme == .day ? 0.08 : 0.04), radius: 14, y: 5)
        }
    }
}

extension View {
    func appGlass(radius: CGFloat = 22, artwork: Bool = false) -> some View {
        modifier(AppGlass(radius: radius, artwork: artwork))
    }
}

/// 普通日间面板共用通透玻璃；薄着色保留背景层次，边缘反光交给系统玻璃。
@available(iOS 26, *)
struct DayReferenceGlass: View {
    @Environment(\.appTheme) private var theme
    let radius: CGFloat
    var softEdges = false
    @Environment(\.appLayout) private var layout
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        shape.fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.12)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .background { shape.fill(.ultraThinMaterial).opacity(0.12) }
            .overlay {
                Color.clear.glassEffect(.clear.tint(theme.palette.surface.opacity(0.025)), in: shape)
                    .opacity(softEdges ? 0.22 : 0.35)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(softEdges ? 0.22 : 0.52),
                                                           theme.palette.border.opacity(0.18),
                                                           .white.opacity(softEdges ? 0.12 : 0.32)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: layout.stroke(0.6))
            }
    }
}

/// 深色半透明底与细蓝紫边线，避免系统常规玻璃将夜间卡片整体提白。
struct NightReferenceGlass: View {
    @Environment(\.appTheme) private var theme
    let radius: CGFloat
    var showsReflections = true
    @Environment(\.appLayout) private var layout

    static var violetTint: LinearGradient {
        LinearGradient(colors: [.clear, Color(red: 0.44, green: 0.31, blue: 0.58).opacity(0.14)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(LinearGradient(colors: [theme.palette.backgroundBottom.opacity(0.42),
                                          theme.palette.backgroundBottom.opacity(0.54)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .fill(LinearGradient(colors: [Color(red: 0.27, green: 0.29, blue: 0.49).opacity(0.34),
                                                  Color(red: 0.23, green: 0.25, blue: 0.43).opacity(0.30)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius).fill(Self.violetTint)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(LinearGradient(colors: [theme.palette.accent.opacity(0.08),
                                                           theme.palette.accent.opacity(0.025),
                                                           theme.palette.accent.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: layout.stroke(1))
            }
            .overlay {
                if #available(iOS 26, *), showsReflections {
                    Color.clear
                        .glassEffect(.clear.tint(Color(red: 0.27, green: 0.29, blue: 0.49).opacity(0.06)),
                                     in: RoundedRectangle(cornerRadius: radius))
                        .opacity(0.38)
                }
            }
    }
}
