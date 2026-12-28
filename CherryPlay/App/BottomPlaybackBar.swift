import SwiftUI
import UIKit

/// 固定页面预留高度；收起后保留当前页面圆形入口与独立胶囊播放条。
struct BottomPlaybackBar: View {
    let selectedTab: Int
    let compact: Bool
    let hasMiniPlayer: Bool
    let cardExpanded: Bool
    let expandCard: () -> Void
    let openPlayer: () -> Void
    let selectTab: (Int) -> Void
    let expandMenu: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let items = [
        ("听迹", "clock.arrow.circlepath", 0), ("花名册", "camera.macro", 1),
        ("首页", "house", 2), ("收藏夹", "heart", 3),
        ("设定", "gearshape", 4)
    ]
    private var height: CGFloat { layout.bottomBarHeight(hasMiniPlayer: hasMiniPlayer) }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let itemWidth = width / 5
            let playerLeading = itemWidth + layout.visual(10)
            ZStack(alignment: .bottomLeading) {
                Color.clear.frame(height: layout.bottomNavigationHeight).modifier(MiniPlayerGlass(capsule: true))
                    .opacity(compact ? 0 : 1)
                HStack(spacing: 0) {
                    menuButton(items[compact ? selectedTab : 0], width: itemWidth, iconOnly: compact) {
                        if compact { expandMenu() } else { selectTab(0) }
                    }
                    .background {
                        Color.clear.frame(width: layout.bottomNavigationHeight, height: layout.bottomNavigationHeight)
                            .modifier(MiniPlayerGlass(capsule: true))
                            .opacity(compact ? 1 : 0)
                    }
                    HStack(spacing: 0) {
                        ForEach(1..<items.count, id: \.self) { index in
                            menuButton(items[index], width: itemWidth) { selectTab(items[index].2) }
                        }
                    }
                    .opacity(compact ? 0 : 1)
                    .allowsHitTesting(!compact)
                    .accessibilityHidden(compact)
                }
                if hasMiniPlayer {
                    MiniPlayerView(embedded: true, expandPlaybackCard: expandCard, showPlayer: {
                        if !cardExpanded { openPlayer() }
                    })
                        .frame(width: compact ? width - playerLeading : width, height: compact ? layout.bottomNavigationHeight : AppLayout.interactionHeight)
                        .background { CollapsedPlaybackProgress() }
                        .modifier(MiniPlayerGlass(capsule: true))
                        .offset(x: compact ? playerLeading : 0, y: compact ? 0 : -layout.miniPlayerOffset)
                        .opacity(cardExpanded ? 0 : 1)
                        .allowsHitTesting(!cardExpanded)
                        .accessibilityHidden(cardExpanded)
                }
            }
            .frame(width: width, height: height, alignment: .bottomLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: compact)
            .transaction { if reduceMotion { $0.animation = nil } }
        }
        .frame(height: height)
        .frame(maxWidth: 720)
        .padding(.horizontal, layout.pageInset).padding(.vertical, layout.bottomBarPadding)
        .frame(maxWidth: .infinity)
    }

    private func menuButton(_ item: (String, String, Int), width: CGFloat, iconOnly: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: layout.visual(3)) {
                Image(systemName: item.1)
                    .font(.system(size: layout.symbol(22), weight: layout.prefersLighterInk ? .medium : .semibold))
                    .frame(width: layout.visual(24), height: layout.visual(24))
                if !iconOnly {
                    Text(item.0).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: width, height: layout.bottomNavigationHeight)
            .foregroundStyle(selectedTab == item.2 ? theme.palette.accent : theme.palette.primaryText)
            .background {
                if selectedTab == item.2 && !iconOnly {
                    RoundedRectangle(cornerRadius: 100).fill(theme.palette.accent.opacity(0.10))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(iconOnly ? "\(item.0)，展开底部菜单" : item.0)
        .accessibilityAddTraits(selectedTab == item.2 ? .isSelected : [])
        .accessibilityHint(iconOnly ? "点按一次展开，保留当前页面" : "")
    }
}

private struct CollapsedPlaybackProgress: View {
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme

    private var fraction: CGFloat {
        let duration = player.duration
        let time = player.currentTime
        guard duration.isFinite, duration > 0, time.isFinite else { return 0 }
        return CGFloat(min(max(time / duration, 0), 1))
    }

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(theme.palette.accent.opacity(theme == .day ? 0.39 : 0.28))
                .frame(width: geometry.size.width * fraction)
        }
        .clipShape(Capsule())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ExpandedPlaybackCard: View {
    let track: PlayingTrack
    let openPlayer: () -> Void
    let collapse: () -> Void

    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appLayout) private var layout
    @ScaledMetric(relativeTo: .subheadline) private var subtitleFontSize: CGFloat = 13
    @ScaledMetric(relativeTo: .subheadline) private var subtitlePanelHeight: CGFloat = 44
    @State private var scrubTime = 0.0
    @State private var scrubbingTrackID: UUID?

    private var time: Double {
        scrubbingTrackID == track.id ? scrubTime : player.currentTime
    }

    private var cardRadius: CGFloat { layout.visual(22) }
    private var cardInset: CGFloat { layout.visual(10) }
    private var coverSize: CGFloat { max(AppLayout.interactionHeight, layout.visual(88)) }

    var body: some View {
        HStack(alignment: .top, spacing: cardInset) {
            Button(action: openPlayer) {
                LocalArtwork(url: track.coverURL)
                    .frame(width: coverSize, height: coverSize)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: cardRadius - cardInset))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开播放器")

            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    subtitle
                    control("chevron.down", label: "收起播放卡片", size: 12, action: collapse)
                }
                HStack(spacing: 0) {
                    progress
                        .frame(maxWidth: .infinity)
                        .padding(.trailing, 4)
                    control("backward.end.fill", label: "上一轨") { player.playPrevious() }
                        .disabled(!player.canPlayPrevious)
                    control(player.isPlaying ? "pause.fill" : "play.fill",
                            label: player.isPlaying ? "暂停" : "播放", size: 16) { player.togglePlayback() }
                    control("forward.end.fill", label: "下一轨") { player.playNext() }
                        .disabled(!player.canPlayNext)
                }
            }
            .frame(minHeight: coverSize)
        }
        .padding(cardInset)
        .foregroundStyle(theme.palette.primaryText)
        .background { cardBackground }
    }

    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: cardRadius)
        return ZStack {
            if !reduceTransparency {
                shape.fill(.thinMaterial)
            }
            Group {
                if theme == .night {
                    VioletNightBackground(glowRadius: 145)
                        .saturation(0.72)
                } else {
                    LinearGradient(colors: [theme.palette.bloomLeading, theme.palette.backgroundTop,
                                             theme.palette.bloomTrailing],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            RadialGradient(colors: [theme.palette.bloomBottom.opacity(0.65), .clear],
                                           center: .bottomTrailing, startRadius: 0, endRadius: 140)
                        }
                }
            }
            .clipShape(shape)
            .opacity(reduceTransparency ? 1 : 0.58)
            if !reduceTransparency {
                if #available(iOS 26, *) {
                    Color.clear
                        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: cardRadius))
                        .opacity(0.46)
                }
                shape.fill(LinearGradient(
                    colors: [.white.opacity(theme == .day ? 0.20 : 0.13), .clear],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var subtitle: some View {
        let text = player.currentSubtitle?.text ?? (player.subtitles.cues.isEmpty ? "暂无字幕" : "")
        let tint = theme == .day ? Color.white.opacity(0.55) : theme.palette.accent.opacity(0.16)
        return RoundedRectangle(cornerRadius: layout.visual(10))
            .fill(tint)
            .frame(maxWidth: .infinity)
            .frame(height: subtitlePanelHeight)
            .overlay(alignment: .leading) {
                Text(text)
                    .font(.system(size: subtitleFontSize * layout.text(13, minimum: 12) / 13))
                    .lineLimit(2, reservesSpace: true)
                    .padding(.horizontal, layout.visual(8))
                    .contentTransition(.identity)
                    .animation(nil, value: text)
            }
    }

    private var progress: some View {
        let duration = player.duration
        let value = Binding(get: { min(max(time, 0), max(duration, 0)) }, set: { newTime in
            if scrubbingTrackID == track.id {
                scrubTime = newTime
            } else if scrubbingTrackID == nil {
                player.seek(to: newTime)
            }
        })
        return InlineProgressSlider(value: value, upperBound: max(duration, 0.001),
                                    color: UIColor(theme.palette.accent), onEditingChanged: scrubChanged,
                                    onEditingCancelled: { scrubbingTrackID = nil }, trackHeight: 4, thumbDiameter: 9,
                                    thumbColor: theme == .day ? UIColor(theme.palette.accent) : .white)
            .frame(minWidth: 32, maxWidth: .infinity)
            .frame(height: 28)
            .disabled(duration <= 0)
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(WorkPresentation.timeLabel(time))，共\(WorkPresentation.timeLabel(duration))")
    }

    private func scrubChanged(_ editing: Bool) {
        if editing {
            scrubTime = player.currentTime
            scrubbingTrackID = track.id
        } else {
            if let scrubbingTrackID, scrubbingTrackID == player.currentTrack?.id {
                player.seek(to: scrubTime)
            }
            scrubbingTrackID = nil
        }
    }

    private func control(_ icon: String, label: String, size: CGFloat = 13, width: CGFloat = 34,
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
}

struct CherryMark: View {
    let tint: Color
    var outlined = false

    var body: some View {
        Canvas { context, size in
            // 使用隐私遮罩 Design/CherryCover/generate.swift 的叶片、果梗和果实轮廓。
            var context = context
            let scale = min(size.width, size.height) / 100
            context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            let stems = Path { path in
                path.move(to: CGPoint(x: 13, y: 10))
                path.addCurve(to: CGPoint(x: 38, y: 64), control1: CGPoint(x: 18, y: 29), control2: CGPoint(x: 26, y: 49))
                path.move(to: CGPoint(x: 13, y: 10))
                path.addCurve(to: CGPoint(x: 70, y: 57), control1: CGPoint(x: 30, y: 22), control2: CGPoint(x: 48, y: 40))
            }
            let leaf = Path { path in
                path.move(to: CGPoint(x: 11, y: 10))
                path.addCurve(to: CGPoint(x: 70, y: 23), control1: CGPoint(x: 31, y: -3), control2: CGPoint(x: 58, y: 5))
                path.addCurve(to: CGPoint(x: 11, y: 10), control1: CGPoint(x: 48, y: 35), control2: CGPoint(x: 23, y: 29))
                path.closeSubpath()
            }
            let rearFruit = Path(ellipseIn: CGRect(x: 46, y: 40, width: 48, height: 48))
            let frontFruit = Path(ellipseIn: CGRect(x: 13, y: 47, width: 48, height: 48))
            if outlined {
                let stroke = StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)
                context.drawLayer { layer in
                    layer.stroke(stems, with: .color(tint), style: stroke)
                    layer.blendMode = .destinationOut
                    layer.fill(leaf, with: .color(.white))
                    layer.fill(rearFruit, with: .color(.white))
                    layer.blendMode = .normal
                    layer.stroke(leaf, with: .color(tint), style: stroke)
                    layer.stroke(rearFruit, with: .color(tint), style: stroke)
                    layer.blendMode = .destinationOut
                    layer.fill(frontFruit, with: .color(.white))
                    layer.blendMode = .normal
                    layer.stroke(frontFruit, with: .color(tint), style: stroke)
                }
            } else {
                context.stroke(stems, with: .color(tint.opacity(0.74)),
                               style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                context.fill(leaf, with: .color(tint.opacity(0.78)))
                context.fill(rearFruit, with: .color(tint.opacity(0.72)))
                context.fill(frontFruit, with: .color(tint))
            }
        }
    }
}
