import Foundation

nonisolated enum PlaybackDefaultPreferences {
    // 沿用早期已纳入备份的字幕偏好键，已有选择不被重置。
    static let subtitlesKey = "player.showSubtitles"
    static let subtitleModeKey = "player.defaultSubtitleMode"
    static let subtitleHighlightFollowsCoverKey = "player.subtitleHighlightFollowsCover"
    static let subtitleLineSpacingKey = "player.subtitleLineSpacing"
    static let defaultSubtitleLineSpacing = 4
    static let subtitleLineSpacingRange = 4...32
    static func normalizedSubtitleLineSpacing(_ size: Int) -> Int {
        if size == 0 { return 0 }
        return min(subtitleLineSpacingRange.upperBound, max(subtitleLineSpacingRange.lowerBound, size))
    }

    static let subtitleFontSizeKey = "player.subtitleFontSize"
    static let subtitleFontSizeOptions = [0, 16, 18, 20, 22, 24, 26, 28]
    static let subtitleFontSizeRange = 14...32

    static func normalizedSubtitleFontSize(_ size: Int) -> Int {
        subtitleFontSizeRange.contains(size) ? size : 0
    }

    static let playerStyleKey = "player.defaultStyle"
    static let faceTimeHeaderFollowsControlsKey = "player.faceTimeHeaderFollowsControls"
    static let hidePortraitTitleKey = "player.hidePortraitTitle"
    static let portraitTitleFollowsControlsKey = "player.portraitTitleFollowsControls"
    static let faceTimeButtonsFollowControlsKey = "player.faceTimeButtonsFollowControls"
    static let rateKey = "playback.defaultRatePercent"
    static let rateOptions = [75, 100, 125, 150, 200]
    static let supportedRates = rateOptions.map { Float($0) / 100 }

    static func ratePercent(in defaults: UserDefaults = .standard) -> Int {
        let value = defaults.double(forKey: rateKey)
        guard rateOptions.contains(where: { Double($0) == value }) else { return 100 }
        return Int(value)
    }
    static func rate(in defaults: UserDefaults = .standard) -> Float {
        // 默认速度设置已移除；旧偏好仅为备份格式兼容保留，不再影响播放起点。
        1
    }
}

nonisolated enum PlaybackSubtitlePreference: String, CaseIterable {
    case automatic, single, centeredSingle, multiple, centeredMultiple, leftAlignedMultiple, off

    var title: String {
        switch self {
        case .automatic: "随播放器样式"
        case .single: "单行字幕"
        case .centeredSingle: "居中单行字幕"
        case .multiple: "多行字幕"
        case .centeredMultiple: "居中多行字幕"
        case .leftAlignedMultiple: "左对齐多行字幕"
        case .off: "关闭字幕"
        }
    }
}

nonisolated enum PlayerStyle: String, CaseIterable, Identifiable {
    case normal, subtitles, subtitlesB, subtitlesC, call
    var id: Self { self }
    var subtitleFontSizeKey: String { PlaybackDefaultPreferences.subtitleFontSizeKey + "." + rawValue }
    var subtitleAppearanceKey: String { "player.subtitleAppearance." + rawValue }
    var subtitlePreferenceKey: String { "player.defaultSubtitleMode." + rawValue }
    var subtitleOptions: [PlaybackSubtitlePreference] {
        switch self {
        case .normal: [.single, .multiple, .leftAlignedMultiple, .off]
        case .subtitlesB: [.single, .centeredSingle, .multiple, .centeredMultiple, .off]
        case .subtitles: [.multiple, .off]
        case .subtitlesC: [.multiple, .centeredSingle, .off]
        case .call: [.single, .off]
        }
    }

    func subtitleTitle(for option: PlaybackSubtitlePreference) -> String {
        if self == .normal && option == .multiple { return "居中多行字幕" }
        if self == .subtitlesC {
            if option == .multiple { return "左对齐" }
            if option == .centeredSingle { return "居中" }
        }
        return self == .subtitlesB && option == .single ? "底部单行字幕" : option.title
    }

    var standardSubtitles: PlaybackSubtitlePreference { usesSubtitleLayout ? .multiple : .single }

    var usesSubtitleLayout: Bool { self == .subtitles || self == .subtitlesB || self == .subtitlesC }
    var title: String {
        switch self {
        case .normal: "默认样式"
        case .subtitles: "全屏字幕 A"
        case .subtitlesB: "全屏字幕 B"
        case .subtitlesC: "全屏字幕 C"
        case .call: "FaceTime"
        }
    }
    var icon: String {
        switch self {
        case .normal: "square"
        case .subtitles, .subtitlesB, .subtitlesC: "text.alignleft"
        case .call: "video"
        }
    }
}

nonisolated struct PlayerSubtitleAppearance: RawRepresentable, Equatable {
    let size: Int
    let spacing: Int
    let followsCover: Bool

    init(size: Int, spacing: Int, followsCover: Bool) {
        self.size = PlaybackDefaultPreferences.normalizedSubtitleFontSize(size)
        self.spacing = PlaybackDefaultPreferences.normalizedSubtitleLineSpacing(spacing)
        self.followsCover = followsCover
    }

    init?(rawValue: String) {
        let values = rawValue.split(separator: ",")
        guard values.count == 3, let size = Int(values[0]), let spacing = Int(values[1]),
              let followsCover = Bool(String(values[2])) else { return nil }
        self.init(size: size, spacing: spacing, followsCover: followsCover)
        guard self.rawValue == rawValue else { return nil }
    }

    var rawValue: String { "\(size),\(spacing),\(followsCover)" }
}

/// 从1×开始；手动速度仅在当前 App 播放会话保留。
nonisolated struct PlaybackRateSelection {
    private(set) var manual: Float?
    private(set) var temporary: Float?
    func rate(defaultRate: Float) -> Float { temporary ?? manual ?? defaultRate }
    mutating func select(_ rate: Float) -> Bool {
        guard PlaybackDefaultPreferences.supportedRates.contains(rate) else { return false }
        manual = rate
        return true
    }
    mutating func beginTemporary(_ rate: Float) -> Bool {
        guard PlaybackDefaultPreferences.supportedRates.contains(rate) else { return false }
        temporary = rate
        return true
    }
    mutating func endTemporary() { temporary = nil }
}
