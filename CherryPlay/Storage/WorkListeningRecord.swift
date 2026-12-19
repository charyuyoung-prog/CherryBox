import Foundation
import SwiftData

/// 作品的历史汇总，不包含旧音轨身份、播放位置、名称或文件路径。
nonisolated struct WorkListeningHistory: Codable, Hashable, Sendable {
    var seconds: Double = 0
    var days: [String: Double] = [:]
    var lastListened: Date? = nil
    var valid: Bool {
        seconds.isFinite && seconds >= 0 && days.allSatisfy { ListeningHistory.date($0.key) != nil && $0.value.isFinite && $0.value >= 0 }
            && (lastListened?.timeIntervalSinceReferenceDate.isFinite ?? true)
    }
    mutating func add(_ other: Self) {
        seconds += other.seconds
        for (day, value) in other.days { days[day, default: 0] += value }
        lastListened = [lastListened, other.lastListened].compactMap { $0 }.max()
    }
    static func track(seconds: Double, days: Data?, last: Date?) -> Self {
        var result = Self(seconds: seconds.isFinite ? max(0, seconds) : 0, lastListened: last)
        for day in ListeningHistory.decode(days) { result.days[day.day, default: 0] += day.seconds }
        return result
    }
}

nonisolated enum ManualListeningMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case add = "增加", subtract = "减少", replace = "填写"
    var id: Self { self }

    func change(seconds: Double, from current: Double) -> Double {
        switch self {
        case .add: seconds
        case .subtract: -min(current, seconds)
        case .replace: seconds - current
        }
    }
}

nonisolated struct ManualListeningEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let minutes: Int
    let day: String?
    var trackID: UUID?
    var trackMinutes: Int?
    var adjustmentMode: ManualListeningMode? = nil
    var adjustmentSeconds: Double? = nil

    var trackSeconds: Double { adjustmentSeconds ?? Double(trackMinutes ?? minutes) * 60 }

    var valid: Bool {
        (0...10_000_000).contains(minutes)
            && (minutes > 0 || adjustmentMode == .replace)
            && (adjustmentSeconds.map { $0.isFinite && day != nil && trackMinutes == nil } ?? true)
            && ((adjustmentMode == nil) == (adjustmentSeconds == nil))
            && (day.map { ListeningHistory.date($0) != nil } ?? true)
            && (trackMinutes.map { trackID != nil && $0 > 0 && $0 <= minutes } ?? true)
    }
}

/// 当前音轨计数的快照只用于扣除恢复前已有计数，防止旧版逐轨恢复或重复恢复叠加。
/// 这里只记录当前音轨UUID；不从旧包带回任何音轨对应关系。
nonisolated struct WorkListeningRecord: Codable, Sendable {
    let history: WorkListeningHistory
    let counters: [String: WorkListeningHistory]
    var manualEntries: [ManualListeningEntry]? = nil

    func applyingManual(to history: WorkListeningHistory) -> WorkListeningHistory {
        var total = history
        var changes: [String: Double] = [:]
        for entry in manualEntries ?? [] {
            let seconds = entry.adjustmentSeconds ?? Double(entry.minutes) * 60
            if let day = entry.day {
                changes[day, default: 0] += seconds
            } else {
                total.seconds += seconds
            }
        }
        for (day, change) in changes {
            let old = total.days[day, default: 0]
            let new = max(0, old + change)
            total.days[day] = new
            total.seconds += new - old
        }
        total.seconds = max(0, total.seconds)
        return total
    }

    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data), value.history.valid,
              value.manualEntries?.allSatisfy(\.valid) ?? true,
              Set((value.manualEntries ?? []).map(\.id)).count == (value.manualEntries?.count ?? 0),
              value.counters.allSatisfy({ UUID(uuidString: $0.key) != nil && $0.value.valid }) else { return nil }
        return value
    }
    func contribution(id: UUID, value: WorkListeningHistory) -> WorkListeningHistory {
        guard let previous = counters[id.uuidString] else { return value }
        var result = WorkListeningHistory(seconds: max(0, value.seconds - previous.seconds))
        for (day, seconds) in value.days { result.days[day] = max(0, seconds - (previous.days[day] ?? 0)) }
        if let last = value.lastListened, previous.lastListened.map({ last > $0 }) ?? true { result.lastListened = last }
        return result
    }
    nonisolated static func history(_ work: BackupWork, includesManual: Bool = true) -> WorkListeningHistory {
        let record = read(work.restoredListening)
        var total = record?.history ?? WorkListeningHistory()
        for track in work.tracks {
            let value = WorkListeningHistory.track(seconds: track.playbackSeconds ?? 0, days: track.listeningDays, last: track.lastListenedAt)
            total.add(record?.contribution(id: track.id, value: value) ?? value)
        }
        return includesManual ? record?.applyingManual(to: total) ?? total : total
    }
}

@MainActor enum WorkListeningStore {
    static func track(_ track: Track, includesDays: Bool = true) -> WorkListeningHistory {
        .track(seconds: track.playbackSeconds, days: includesDays ? track.listeningDays : nil, last: track.lastListenedAt)
    }
    static func history(_ work: Work, tracks: [Track]? = nil, includesDays: Bool = true) -> WorkListeningHistory {
        let record = WorkListeningRecord.read(work.restoredListening)
        let needsDays = includesDays || (record?.manualEntries?.contains { $0.adjustmentSeconds != nil } ?? false)
        let total = baseHistory(work, tracks: tracks, record: record, includesDays: needsDays)
        return record?.applyingManual(to: total) ?? total
    }

    private static func baseHistory(_ work: Work, tracks: [Track]?, record: WorkListeningRecord?, includesDays: Bool) -> WorkListeningHistory {
        var total = record?.history ?? WorkListeningHistory()
        for item in tracks ?? WorkVisibility.visibleTracks(in: work) {
            let value = track(item, includesDays: includesDays)
            total.add(record?.contribution(id: item.id, value: value) ?? value)
        }
        return total
    }

    static func daySeconds(_ day: String, for work: Work, trackID: UUID?, excluding entryID: UUID? = nil) -> Double {
        var record = WorkListeningRecord.read(work.restoredListening)
        record?.manualEntries?.removeAll { $0.id == entryID }
        if let trackID {
            let track = work.tracks.first { $0.id == trackID && !$0.isDeleted }
            let recorded = ListeningHistory.decode(track?.listeningDays).first { $0.day == day }?.seconds ?? 0
            let entries = (record?.manualEntries ?? []).filter { $0.trackID == trackID && $0.day == day }
            return max(0, entries.reduce(recorded) { $0 + $1.trackSeconds })
        }
        let base = baseHistory(work, tracks: nil, record: record, includesDays: true)
        return (record?.applyingManual(to: base) ?? base).days[day, default: 0]
    }

    static func saveManual(_ entry: ManualListeningEntry, for work: Work, in context: ModelContext) throws {
        let previous = work.restoredListening
        let saved = WorkListeningRecord.read(previous)
        guard entry.valid, let day = entry.day, day <= ListeningHistory.key(.now),
              previous == nil || saved != nil else {
            throw WorkRelinkError.changed
        }
        var entry = entry
        if let mode = entry.adjustmentMode {
            let current = daySeconds(day, for: work, trackID: entry.trackID, excluding: entry.id)
            entry.adjustmentSeconds = mode.change(seconds: Double(entry.minutes) * 60, from: current)
        }
        var record = saved ?? WorkListeningRecord(history: WorkListeningHistory(), counters: [:])
        var entries = record.manualEntries ?? []
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        record.manualEntries = entries
        work.restoredListening = try BackupManifest.encoder().encode(record)
        do { try context.save() }
        catch {
            work.restoredListening = previous
            throw error
        }
    }

    static func recovering(_ history: WorkListeningHistory, manualEntries incoming: [ManualListeningEntry]? = nil, for work: Work) throws -> Data {
        let old = WorkListeningRecord.read(work.restoredListening)
        var entries = old?.manualEntries ?? []
        let knownIDs = Set(entries.map(\.id))
        entries += (incoming ?? []).filter { !knownIDs.contains($0.id) }
        let manualEntries = entries.isEmpty ? nil : entries
        if let data = work.restoredListening, old?.history == history, old?.manualEntries == manualEntries { return data }
        let counters = Dictionary(work.tracks.filter { !$0.isDeleted }.map { ($0.id.uuidString, track($0)) }, uniquingKeysWith: { first, _ in first })
        let record = WorkListeningRecord(history: history, counters: counters, manualEntries: manualEntries)
        return try BackupManifest.encoder().encode(record)
    }
}

/// 匹配只改变记录承接方式，始终保留用户选定的旧音轨身份。
nonisolated enum TrackRecordInheritance: String, CaseIterable, Identifiable, Sendable {
    case inherit = "纯继承"
    case add = "叠加记录"
    var id: Self { self }
    var explanation: String {
        switch self {
        case .inherit: "采用旧记录，新音轨已有的收听记录不计入。换文件后从头播放。"
        case .add: "合并旧记录与新音轨的收听时长和每日统计。换文件后从头播放。"
        }
    }
}

/// 将文件同步后产生的临时身份合入用户选定的旧记录。
nonisolated enum InventoryTrackMerge {
    static func absorb(_ current: Track, into original: Track, work: Work,
                       archive: inout WorkMetadataArchive, context: ModelContext, preserveOriginalPosition: Bool = false,
                       recordMode: TrackRecordInheritance = .add) throws {
        let originalID = original.id.uuidString, currentID = current.id.uuidString
        guard original.playbackSeconds.isFinite, original.playbackSeconds >= 0,
              current.playbackSeconds.isFinite, current.playbackSeconds >= 0,
              original.listeningDays.map(ListeningHistory.valid) ?? true,
              current.listeningDays.map(ListeningHistory.valid) ?? true else { throw WorkRelinkError.changed }
        let old = WorkListeningHistory.track(seconds: original.playbackSeconds, days: original.listeningDays, last: original.lastListenedAt)
        let new = WorkListeningHistory.track(seconds: current.playbackSeconds, days: current.listeningDays, last: current.lastListenedAt)
        var total = old
        if recordMode == .add { total.add(new) }
        guard total.valid else { throw WorkRelinkError.changed }
        let days = total.days.isEmpty ? nil : try JSONEncoder().encode(
            total.days.keys.sorted().map { ListeningDay(day: $0, seconds: total.days[$0] ?? 0) })
        var restored = work.restoredListening
        guard restored == nil || WorkListeningRecord.read(restored) != nil else { throw WorkRelinkError.changed }
        if let record = WorkListeningRecord.read(restored) {
            var counters = record.counters
            let oldContribution = record.contribution(id: original.id, value: old)
            let newContribution = record.contribution(id: current.id, value: new)
            var contribution = oldContribution
            if recordMode == .add { contribution.add(newContribution) }
            var baseline = WorkListeningHistory(seconds: max(0, total.seconds - contribution.seconds))
            baseline.days = total.days
            for (day, value) in contribution.days { baseline.days[day] = max(0, (total.days[day] ?? 0) - value) }
            if contribution.lastListened == nil { baseline.lastListened = total.lastListened }
            counters[originalID] = baseline
            counters.removeValue(forKey: currentID)
            let entries = record.manualEntries?.map { entry in
                var entry = entry
                if entry.trackID == current.id { entry.trackID = original.id }
                return entry
            }
            restored = try BackupManifest.encoder().encode(
                WorkListeningRecord(history: record.history, counters: counters, manualEntries: entries))
        }

        if recordMode == .add, !preserveOriginalPosition, let last = new.lastListened, old.lastListened.map({ last > $0 }) ?? true {
            original.listeningPosition = current.listeningPosition
        }
        original.playbackSeconds = total.seconds
        original.listeningDays = days
        original.lastListenedAt = total.lastListened
        if recordMode == .add { original.laterPosition = [original.laterPosition, current.laterPosition].compactMap { $0 }.min() }
        // 媒体时长始终采用当前文件，不参与收听统计的继承或叠加。
        original.duration = current.duration
        original.defaultOrder = current.defaultOrder
        work.restoredListening = restored
        if let metadata = archive.trackEdits?.removeValue(forKey: currentID),
           archive.trackEdits?[originalID] == nil { archive.trackEdits?[originalID] = metadata }
        archive.lastAudioPaths?.removeValue(forKey: currentID)
        archive.inventoryCandidateTrackIDs?.removeAll { $0 == currentID }
        if archive.inventoryCandidateTrackIDs?.isEmpty == true { archive.inventoryCandidateTrackIDs = nil }

        var collections = Set(original.collectionItems.compactMap { $0.collection?.id })
        for member in current.collectionItems {
            if let id = member.collection?.id, !collections.insert(id).inserted {
                member.track = nil
                member.collection = nil
                context.delete(member)
            } else {
                member.track = original
            }
        }
        current.collectionItems = []
        current.work = nil
        context.delete(current)
    }
}
