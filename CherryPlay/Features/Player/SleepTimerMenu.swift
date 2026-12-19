import SwiftUI

struct PlayerSleepTimerButton: View {
    var toolHitWidth: CGFloat? = nil
    var symbolColor: Color? = nil
    var outlineColor: Color? = nil
    let action: () -> Void
    @Environment(PlaybackStore.self) private var player

    var body: some View {
        Button(action: action) {
            if let toolHitWidth {
                RosterToolIcon(symbol: "timer", active: true, subdued: true, enlarged: true, hitWidth: toolHitWidth, symbolColor: symbolColor, outlineColor: outlineColor)
            } else {
                SleepTimerIndicator()
            }
        }
            .disabled(player.currentTrack == nil)
            .accessibilityLabel("睡眠倒计时")
            .accessibilityValue(SleepTimerIndicator.status(for: player))
    }
}

struct SleepTimerIndicator: View {
    @Environment(PlaybackStore.self) private var player

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "timer")
            if let remaining = player.sleepTimerRemaining {
                Text(Self.timeLabel(remaining)).font(.system(size: 10, weight: .medium)).monospacedDigit()
            } else if player.stopsAtTrackEnd {
                Text("曲末").font(.system(size: 10, weight: .medium))
            }
        }.frame(width: 44, height: 44).contentShape(Rectangle())
    }

    static func status(for player: PlaybackStore) -> String {
        player.sleepTimerRemaining.map { "剩余 \(timeLabel($0))" }
            ?? (player.stopsAtTrackEnd ? "当前曲目结束后暂停" : "未开启")
    }

    static func timeLabel(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
