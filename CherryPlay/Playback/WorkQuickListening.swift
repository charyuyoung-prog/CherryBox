import Foundation

@MainActor enum WorkQuickListening {
    /// 从当前清单选取一条可播放的音轨，失效记录回退到首轨。
    static func start(in content: WorkPresentation, for work: Work, resume: Bool) -> (track: PresentedTrack, resumes: Bool)? {
        guard !work.isHidden else { return nil }
        let records = Dictionary(uniqueKeysWithValues: work.tracks.map { ($0.id, $0) })
        let excluded = WorkAudioManagementStore.excludedPaths(for: work)
        let playable = orderedTracks(content, for: work).filter {
            guard let record = records[$0.id] else { return false }
            return $0.isAvailable && WorkVisibility.allows(record) && !excluded.contains($0.relativePath)
        }
        if resume, let latest = playable.filter({ records[$0.id]?.lastListenedAt != nil }).max(by: {
            let left = records[$0.id]!.lastListenedAt!
            let right = records[$1.id]!.lastListenedAt!
            return left == right ? $0.id.uuidString < $1.id.uuidString : left < right
        }) { return (latest, true) }
        return playable.first.map { ($0, false) }
    }

    static func orderedTracks(_ content: WorkPresentation, for work: Work) -> [PresentedTrack] {
        let positions = Dictionary(uniqueKeysWithValues: work.tracks.map { ($0.id, $0.defaultOrder) })
        return content.groups.flatMap(\.tracks).sorted {
            let left = positions[$0.id] ?? 0, right = positions[$1.id] ?? 0
            if left != right { return left < right }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
