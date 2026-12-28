import Foundation
import SwiftData

/// 列表共用收听摘要；只在作品／持久化音轨记录变化后读取，不随绘制或播放时钟重算。
@MainActor final class PreparedListening {
    struct Value: Equatable {
        let seconds: Double
        let lastListened: Date?
    }
    private let state = ObservedPreparation([UUID: Value]())
    var values: [UUID: Value] { state.value }
    var preparationCount: Int { state.preparationCount }
    func connect(_ works: [Work], range: RosterDateRange = RosterDateRange(), includesHiddenTracks: Bool = false) {
        state.connect {
            var values: [UUID: Value] = [:]
            for work in works where !work.isDeleted {
                let tracks = includesHiddenTracks ? work.tracks : nil
                let history = WorkListeningStore.history(work, tracks: tracks, includesDays: range.isActive)
                values[work.id] = Value(seconds: range.isActive ? range.seconds(in: history.days) : history.seconds, lastListened: history.lastListened)
            }
            return values
        }
    }
    func disconnect() { state.disconnect() }
}
