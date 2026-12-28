import SwiftUI

enum PlayerVisualEffect: String, CaseIterable {
    case off, petals, stars, sparseRain

    var title: String {
        switch self {
        case .off: "关闭"
        case .petals: "飘花"
        case .stars: "星闪"
        case .sparseRain: "疏雨"
        }
    }
}

struct PlayerEffectOverlay: View {
    let effect: PlayerVisualEffect
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if scenePhase == .active && !reduceMotion && effect != .off {
            TimelineView(.animation(minimumInterval: effect == .sparseRain ? 1.0 / 30 : 1.0 / 24)) { frame in
                Canvas { context, size in
                    let time = frame.date.timeIntervalSinceReferenceDate
                    switch effect {
                    case .off: break
                    case .petals: Self.drawPetals(context, size: size, time: time * 0.8)
                    case .stars: Self.drawStars(context, size: size, time: time)
                    case .sparseRain: Self.drawRain(context, size: size, time: time)
                    }
                }
            }
        }
    }

    private static let petal: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0.6))
        path.addCurve(to: CGPoint(x: -0.18, y: -0.55),
                      control1: CGPoint(x: -0.36, y: 0.2), control2: CGPoint(x: -0.4, y: -0.35))
        path.addLine(to: CGPoint(x: 0, y: -0.4))
        path.addLine(to: CGPoint(x: 0.18, y: -0.55))
        path.addCurve(to: CGPoint(x: 0, y: 0.6),
                      control1: CGPoint(x: 0.46, y: -0.35), control2: CGPoint(x: 0.26, y: 0.32))
        path.closeSubpath()
        return path
    }()

    // 固定初始位置，刷新时只按时间计算运动，避免花瓣和雨丝突然跳位。
    private static func fraction(_ value: Double) -> Double {
        value - floor(value)
    }

    private static func drawPetals(_ context: GraphicsContext, size: CGSize, time: Double) {
        let count = size.height < 400 ? 7 : 13
        let breeze = 16 * sin(time * 0.32) + 9 * sin(time * 0.57)
        for index in 0..<count {
            let near = index.isMultiple(of: 4)
            let seed = Double(index) * 2.4
            let length = (near ? 16.0 : 9.5) + 3.5 * fraction(seed * 0.31)
            let speed = (near ? 52.0 : 34.0) + Double(index % 5) * 3
            let sway = time * (0.72 + Double(index % 6) * 0.09) + seed
            let flutter = time * (1.25 + Double(index % 3) * 0.26) + seed
            let drift = breeze + (near ? 36.0 : 23.0) * sin(sway)
            // 横摆到两端时下沉加快，翻面与摆动各自变化。
            let distance = time * speed - 6 * sin(2 * sway) + 3 * sin(flutter)
            let fall = fraction(distance / (size.height + 40) + Double(index) * 0.618)
            let column = (Double(index) + 0.5) / Double(count)
            var layer = context
            layer.translateBy(x: column * size.width + drift, y: fall * (size.height + 40) - 20)
            layer.rotate(by: .radians(seed + 0.85 * cos(sway) + 0.3 * sin(flutter)))
            layer.scaleBy(x: length * (0.66 + 0.34 * cos(flutter)), y: length)
            layer.opacity = (near ? 0.63 : 0.39) + 0.08 * cos(flutter)
            layer.fill(petal, with: .color(Color(red: 1, green: 0.76, blue: 0.83)))
        }
    }

    private static let sparkle: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -1))
        path.addQuadCurve(to: CGPoint(x: 1, y: 0), control: .zero)
        path.addQuadCurve(to: CGPoint(x: 0, y: 1), control: .zero)
        path.addQuadCurve(to: CGPoint(x: -1, y: 0), control: .zero)
        path.addQuadCurve(to: CGPoint(x: 0, y: -1), control: .zero)
        path.closeSubpath()
        return path
    }()

    private static func drawStars(_ context: GraphicsContext, size: CGSize, time: Double) {
        let count = size.height < 400 ? 16 : 32
        for index in 0..<count {
            let seed = Double(index)
            let period = 3.6 + fraction(seed * 0.37) * 4
            let phase = fraction(time / period + seed * 0.618)
            guard phase < 0.46 else { continue }
            let light = sin(.pi * phase / 0.46)
            let bright = index.isMultiple(of: 5)
            let radius = (bright ? 6.0 : 1.7) * (0.45 + 0.55 * light)
            var layer = context
            layer.translateBy(x: fraction(seed * 0.75488 + 0.13) * size.width,
                              y: fraction(seed * 0.56984 + 0.21) * size.height)
            layer.opacity = light * light * 0.88
            layer.scaleBy(x: radius, y: radius)
            let shape = bright ? sparkle : Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
            layer.fill(shape, with: .color(Color(red: 1, green: 0.95, blue: 0.81)))
        }
    }

    private static func drawRain(_ context: GraphicsContext, size: CGSize, time: Double) {
        let count = Int(size.width * size.height / 15600)
        let slope = 0.14
        let span = size.height + 40
        for index in 0..<count {
            let seed = Double(index)
            let near = index.isMultiple(of: 5)
            let speed = (near ? 405.0 : 248.0) + 82 * fraction(seed * 0.371)
            let length = (near ? 25.0 : 12.0) + 6 * fraction(seed * 0.713)
            let y = fraction(time * speed / span + seed * 0.618) * span - 20
            let column = fraction(seed * 0.75488 + 0.08 * sin(seed * 7.1))
            let x = column * (size.width + slope * span) - y * slope
            var streak = Path()
            streak.move(to: CGPoint(x: x, y: y))
            streak.addLine(to: CGPoint(x: x + length * slope, y: y - length))
            context.stroke(streak, with: .color(.white.opacity(near ? 0.32 : 0.17)),
                           lineWidth: near ? 1.1 : 0.7)
        }
    }
}
