import SwiftUI
import SwiftData

/// 以保存的每轨位置汇总，不把重复收听次数当作完成度。
@MainActor enum ListeningProgress {
    static func value(for tracks: [Track], player: PlaybackStore? = nil) -> Double {
        var elapsed = 0.0
        var total = 0.0
        for track in tracks where !track.isDeleted {
            let activePlayer = player?.currentTrack?.id == track.id ? player : nil
            let duration = activePlayer?.duration ?? track.duration ?? 0
            guard duration.isFinite, duration > 0 else { continue }
            let position = activePlayer?.currentTime ?? track.listeningPosition
            total += duration
            elapsed += position.isFinite ? min(max(0, position), duration) : 0
        }
        return total > 0 ? elapsed / total : 0
    }
}

struct ListeningProgressView: View {
    let tracks: [Track]
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    var body: some View {
        let value = ListeningProgress.value(for: tracks, player: player)
        GeometryReader { geometry in
            Capsule().fill(theme.palette.border)
                .overlay(alignment: .leading) {
                    Capsule().fill(theme.palette.accent).frame(width: geometry.size.width * value)
                }
        }.frame(width: 56, height: 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("收听进度").accessibilityValue("\(Int((value * 100).rounded()))%")
    }
}
