import SwiftUI

enum ArtworkPrivacyMode: String, CaseIterable {
    static let key = "privacy.artworkMode"

    case glass = "模糊玻璃" // 保留现有轻模糊模式的存储值。
    case strongGlass = "privacy.artworkMode.strongGlass"
    case mixed = "猫狗贴纸"

    var title: String {
        switch self {
        case .glass: "毛玻璃"
        case .strongGlass: "模糊玻璃"
        case .mixed: "猫狗贴纸"
        }
    }

    static func saved(_ value: String) -> Self {
        if value == "全猫贴纸" || value == "全狗贴纸" || value == "动物贴纸" { return .mixed }
        return Self(rawValue: value) ?? .glass
    }
}

struct ArtworkPrivacySticker: View {
    let isDog: Bool

    var body: some View {
        GeometryReader { geometry in
            Image(isDog ? "PrivacyDog" : "PrivacyCat")
                .resizable()
                .scaledToFit()
                .frame(width: geometry.size.width, height: geometry.size.height)
                // 猫造型更高，略缩小以接近狗贴纸的视觉体量。
                .scaleEffect(isDog ? 1 : 0.85)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 只遮挡图片显示，不修改文件；复用已有缩略图，关闭时恢复原显示。
struct ArtworkPrivacy: ViewModifier {
    static let key = "privacy.blurArtwork"
    nonisolated static let playerKey = "player.blurArtwork"
    @Environment(\.hidesPlayerArtwork) private var hidesPlayerArtwork
    static let backgroundBlurRadius: CGFloat = 3
    @AppStorage(ArtworkPrivacy.key) private var globallyEnabled = false
    private var enabled: Bool { globallyEnabled || hidesPlayerArtwork }
    @AppStorage(ArtworkPrivacyMode.key) private var savedMode = ArtworkPrivacyMode.glass.rawValue
    @State private var randomDog = Bool.random()
    private var mode: ArtworkPrivacyMode { .saved(savedMode) }
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .blur(radius: enabled ? (mode == .strongGlass ? 32 : Self.backgroundBlurRadius) : 0)
            .overlay {
                if enabled {
                    if mode != .mixed {
                        theme.palette.surface.opacity(0.28).allowsHitTesting(false)
                    } else {
                        ArtworkPrivacySticker(isDog: randomDog)
                            .allowsHitTesting(false)
                    }
                }
            }
            .clipped()
    }
}

extension EnvironmentValues {
    @Entry var hidesPlayerArtwork = false
}

extension View {
    func artworkPrivacy() -> some View { modifier(ArtworkPrivacy()) }
}
