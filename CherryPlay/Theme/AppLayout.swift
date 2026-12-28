import SwiftUI

/// 页面行之间以可见底框为准；修改 rowSpacing 即可统一调整。
nonisolated enum AppLayout {
    static let rowSpacing: CGFloat = 13
    static let listSpacing: CGFloat = 8
    static let workListSpacing: CGFloat = 12
    static let compactModuleRadius: CGFloat = 12
    static let pageHorizontalInset: CGFloat = 20
    static let interactionHeight: CGFloat = 44
    static let compactToolDiameter: CGFloat = 30
    static let secondaryCategoryHeight: CGFloat = 28

    // 花名册／收藏夹：按可见底框统一16点间距，点击留白由布局扣除。
    static let browserRowSpacing: CGFloat = 16
    static let browserToolDiameter: CGFloat = 40
    static let browserToolHitSize: CGFloat = 52
    static let browserToolHitWidth: CGFloat = 48
    static var browserToolInset: CGFloat { (browserToolHitSize - browserToolDiameter) / 2 }
    static var browserControlsSpacing: CGFloat { browserRowSpacing - browserToolInset }
    static var browserSecondarySpacing: CGFloat { browserRowSpacing - secondaryCategoryInset }
    static var browserSecondaryToControlsSpacing: CGFloat {
        browserRowSpacing - secondaryCategoryInset - browserToolInset
    }

    static var compactToolInset: CGFloat { (interactionHeight - compactToolDiameter) / 2 }
    static var secondaryCategoryInset: CGFloat { (interactionHeight - secondaryCategoryHeight) / 2 }
    static var controlsRowSpacing: CGFloat { max(0, rowSpacing - compactToolInset) }

    /// 用当前容器的可用尺寸计算。固定尺寸仍是 440pt 设计稿的值。
    nonisolated struct Metrics: Equatable, Sendable {
        static let referenceWidth: CGFloat = 440
        static let referenceSafeHeight: CGFloat = 860
        static let reference = Self(containerSize: CGSize(width: referenceWidth, height: referenceSafeHeight))

        let containerSize: CGSize

        var visualScale: CGFloat {
            guard containerSize.width > 0 else { return 1 }
            return min(1, max(0.78, containerSize.width / Self.referenceWidth))
        }

        var prefersLighterInk: Bool { visualScale < 0.92 }

        /// 440pt 保留旧控件的位置；窄容器中的独立操作至少保留 44pt 点击宽度。
        func controlWidth(_ existing: CGFloat) -> CGFloat {
            visualScale < 1 ? max(AppLayout.interactionHeight, existing) : existing
        }

        func visual(_ points: CGFloat) -> CGFloat { points * visualScale }

        func text(_ points: CGFloat, minimum: CGFloat, dynamicScale: CGFloat = 1) -> CGFloat {
            let widthAdjusted = points * (1 - (1 - visualScale) * 0.45)
            return max(min(points, minimum), widthAdjusted * dynamicScale)
        }

        func symbol(_ points: CGFloat, minimum: CGFloat = 12) -> CGFloat {
            max(min(points, minimum), visual(points))
        }

        func stroke(_ points: CGFloat) -> CGFloat {
            max(min(points, 0.5), visual(points))
        }

        var pageInset: CGFloat { visual(AppLayout.pageHorizontalInset) }
        var browserToolDiameter: CGFloat { visual(AppLayout.browserToolDiameter) }
        var browserToolHitSize: CGFloat { max(AppLayout.interactionHeight, visual(AppLayout.browserToolHitSize)) }
        var browserToolHitWidth: CGFloat { max(AppLayout.interactionHeight, visual(AppLayout.browserToolHitWidth)) }
        var browserControlsSpacing: CGFloat {
            max(0, visual(AppLayout.browserRowSpacing) - (browserToolHitSize - browserToolDiameter) / 2)
        }
        var browserSecondarySpacing: CGFloat {
            max(0, visual(AppLayout.browserRowSpacing) - AppLayout.secondaryCategoryInset)
        }

        func popoverWidth(_ width: CGFloat, accessibility: Bool) -> CGFloat {
            let preferred = accessibility ? max(width, 200) : visual(width)
            guard containerSize.width > 0 else { return preferred }
            return min(preferred, max(1, containerSize.width - 2 * pageInset))
        }

        func popoverHeight(_ height: CGFloat, compactHeight: Bool) -> CGFloat {
            let limit: CGFloat = compactHeight ? 230 : 420
            guard containerSize.height > 0 else { return min(height, limit) }
            return min(height, limit, max(1, containerSize.height - 32))
        }

        var bottomNavigationHeight: CGFloat { max(AppLayout.interactionHeight, visual(56)) }
        var bottomBarPadding: CGFloat { visual(6) }
        var miniPlayerOffset: CGFloat { bottomNavigationHeight + visual(12) }
        func bottomBarHeight(hasMiniPlayer: Bool) -> CGFloat {
            hasMiniPlayer ? miniPlayerOffset + AppLayout.interactionHeight : bottomNavigationHeight
        }
        func bottomBarClearance(hasMiniPlayer: Bool) -> CGFloat {
            bottomBarHeight(hasMiniPlayer: hasMiniPlayer) + 2 * bottomBarPadding
        }
    }
}

private struct AppLayoutKey: EnvironmentKey {
    static let defaultValue = AppLayout.Metrics.reference
}

extension EnvironmentValues {
    var appLayout: AppLayout.Metrics {
        get { self[AppLayoutKey.self] }
        set { self[AppLayoutKey.self] = newValue }
    }
}

private struct AppLayoutScope: ViewModifier {
    @State private var layout = AppLayout.Metrics.reference

    func body(content: Content) -> some View {
        content
            .environment(\.appLayout, layout)
            .onGeometryChange(for: AppLayout.Metrics.self) { geometry in
                AppLayout.Metrics(containerSize: geometry.size)
            } action: { layout = $0 }
    }
}

extension View {
    /// 在窗口根部测量一次。页面内需要独立尺寸时可直接用局部容器创建 Metrics。
    func appLayoutScope() -> some View { modifier(AppLayoutScope()) }
}

/// 表单原有的 16pt 正文与 13pt 说明分别跟随系统字级，窄屏只轻微收紧。
enum FormTextRole: Equatable {
    case body, note
}

private struct AppFormFont: ViewModifier {
    let role: FormTextRole
    let weight: Font.Weight
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .callout) private var bodyScale: CGFloat = 1
    @ScaledMetric(relativeTo: .footnote) private var noteScale: CGFloat = 1

    func body(content: Content) -> some View {
        let size = role == .body
            ? layout.text(16, minimum: 15, dynamicScale: bodyScale)
            : layout.text(13, minimum: 12, dynamicScale: noteScale)
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    func appFormFont(_ role: FormTextRole, weight: Font.Weight = .regular) -> some View {
        modifier(AppFormFont(role: role, weight: weight))
    }
}
