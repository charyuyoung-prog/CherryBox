import SwiftUI
import UIKit

/// 首页位于 ScrollView 内，行内处理横向滑动，竖向手势仍交给首页滚动。
struct HomeLaterListeningRow: View {
    let title: String
    let cover: URL?
    var showsPosition = true
    var hidesTitle = false
    var allowsInteraction = true
    let position: Int
    let subtitle: String
    let play: () -> Void
    let remove: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    @State private var translation: CGFloat = 0
    private let actionWidth = AppLayout.interactionHeight
    private var offset: CGFloat { min(0, max(-actionWidth, (revealed ? -actionWidth : 0) + translation)) }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button {
                revealed = false
                remove()
            } label: {
                actionIcon("minus")
                    .frame(width: actionWidth, height: actionWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(offset < 0 ? 1 : 0).allowsHitTesting(revealed && allowsInteraction)
            .accessibilityHidden(!revealed)
            .accessibilityLabel("移出稍后再听：\(title)")

            HStack(spacing: metrics.visual(12)) {
                if showsPosition { HomeRankNumber(position: position, metrics: metrics) }
                LocalArtwork(url: cover).frame(width: metrics.visual(48), height: metrics.visual(48))
                    .clipShape(RoundedRectangle(cornerRadius: metrics.visual(8))).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: metrics.visual(5)) {
                    Text(title).workNamePrivacy(applies: hidesTitle).font((showsPosition ? Font.subheadline : .footnote).weight(.medium)).lineLimit(1).truncationMode(.tail)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(theme.palette.secondaryText)
                            .lineLimit(1).truncationMode(.tail)
                    }
                }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                actionIcon("play.fill").accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: max(actionWidth, metrics.visual(60)), alignment: .leading)
            .contentShape(Rectangle())
            .overlay {
                if allowsInteraction { HomeLaterGestureSurface(
                    tap: { if revealed { revealed = false } else { play() } },
                    changed: { translation = $0 },
                    ended: { distance in
                        if distance < -24 { revealed = true }
                        else if distance > 24 { revealed = false }
                        translation = 0
                    }
                ).accessibilityHidden(true) }
            }
            .offset(x: offset)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityHint("点按播放，向左滑动可移出稍后再听")
            .accessibilityAction { if allowsInteraction { play() } }
            .accessibilityAction(named: "移出稍后再听") { if allowsInteraction { remove() } }
        }
        .clipped()
        .onChange(of: allowsInteraction) {
            if !allowsInteraction { revealed = false; translation = 0 }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: revealed)
    }

    private func actionIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.caption.weight(metrics.prefersLighterInk ? .medium : .semibold))
            .foregroundStyle(theme.palette.accent).frame(width: metrics.visual(32), height: metrics.visual(32))
            .background(theme.palette.accent.opacity(0.1), in: Circle())
    }
}

/// 只识别横向拖动；纵向拖动不开始识别，让外层 ScrollView 接手。
struct HomeLaterGestureSurface: UIViewRepresentable {
    let tap: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat) -> Void
    var hold: ((CGPoint?, Bool) -> Void)? = nil
    var allowsRightSwipe = true
    var allowsLeftSwipe = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.require(toFail: pan)
        view.addGestureRecognizer(tap)
        if hold != nil {
            let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressed(_:)))
            press.minimumPressDuration = 0.32
            press.delegate = context.coordinator
            tap.require(toFail: press)
            view.addGestureRecognizer(press)
        }
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 60)
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.surface = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: HomeLaterGestureSurface
        init(_ surface: HomeLaterGestureSurface) { self.surface = surface }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            guard velocity.x < 0 ? surface.allowsLeftSwipe : surface.allowsRightSwipe else { return false }
            return abs(velocity.x) > abs(velocity.y) * 1.3
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UILongPressGestureRecognizer && other.view is UIScrollView
                && other is UIPanGestureRecognizer
        }

        @objc func pressed(_ recognizer: UILongPressGestureRecognizer) {
            let location = recognizer.location(in: recognizer.view?.window)
            switch recognizer.state {
            case .began, .changed: surface.hold?(location, false)
            case .ended: surface.hold?(location, true)
            case .cancelled, .failed: surface.hold?(nil, true)
            default: break
            }
        }

        @objc func tapped() { surface.tap() }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            let distance = recognizer.translation(in: recognizer.view?.window).x
            switch recognizer.state {
            case .changed: surface.changed(distance)
            case .ended: surface.ended(distance)
            case .cancelled, .failed: surface.ended(0)
            default: break
            }
        }
    }
}
