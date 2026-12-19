import Foundation
import SwiftData

/// 收听记录的只读汇总；不补填旧累计的日期，不写回原记录。
nonisolated struct ListeningReviewData: Sendable {
    struct TrackSource: Hashable, Sendable {
        let cumulative: Double
        let days: Data?
        var id: UUID? = nil
    }
    struct Source: Hashable, Sendable {
        let id: UUID
        let tracks: [TrackSource]
        var restoredListening: Data? = nil
    }
    fileprivate struct WorkTotal: Sendable {
        var cumulative = 0.0
        var days: [String: Double] = [:]
        var trackRanking: [TrackLeader] = []

        init(_ source: Source, onlyDays: Set<String>? = nil, includeHistory: Bool = false,
             comparisonDays: Set<String> = []) {
            let totalDays = onlyDays.map { $0.union(comparisonDays) }
            let record = WorkListeningRecord.read(source.restoredListening)
            let history = record?.history
            cumulative = history?.seconds ?? 0
            days = history?.days ?? [:]
            var manualTrackSeconds: [UUID: [String: Double]] = [:]
            for entry in record?.manualEntries ?? [] {
                guard let id = entry.trackID, let day = entry.day, onlyDays?.contains(day) ?? true else { continue }
                manualTrackSeconds[id, default: [:]][day, default: 0] += entry.trackSeconds
            }
            if let totalDays, !includeHistory { days = days.filter { totalDays.contains($0.key) } }
            for track in source.tracks {
                let baseline = track.id.flatMap { record?.counters[$0.uuidString] }
                cumulative += max(0, (track.cumulative.isFinite ? max(0, track.cumulative) : 0) - (baseline?.seconds ?? 0))
                var trackDays = track.id.flatMap { manualTrackSeconds[$0] } ?? [:]
                for day in ListeningHistory.decode(track.days) where day.seconds.isFinite && day.seconds > 0 {
                    let inPeriod = onlyDays?.contains(day.day) ?? true
                    guard inPeriod || includeHistory || comparisonDays.contains(day.day) else { continue }
                    let seconds = max(0, day.seconds - (baseline?.days[day.day] ?? 0))
                    days[day.day, default: 0] += seconds
                    // 音轨自己的真实按日记录不扣作品总计的恢复基线。
                    if inPeriod { trackDays[day.day, default: 0] += day.seconds }
                }
                let trackSeconds = trackDays.values.reduce(0) { $0 + max(0, $1) }
                if let id = track.id, trackSeconds.isFinite, trackSeconds > 0 {
                    trackRanking = ListeningReviewData.rankTracks(trackRanking + [
                        TrackLeader(workID: source.id, trackID: id, seconds: trackSeconds)
                    ])
                }
            }
            if let record {
                let result = record.applyingManual(to: WorkListeningHistory(seconds: cumulative, days: days))
                cumulative = result.seconds
                days = result.days.filter { includeHistory || (totalDays?.contains($0.key) ?? true) }
            }
        }
    }
    /// 在调用方的 context 内冻结值，不把 SwiftData 对象传给计算任务。
    nonisolated static func monthlySources(in context: ModelContext, excluding excluded: Set<UUID>, including included: Set<UUID>? = nil, includeHistory: Bool = false) throws -> [Source] {
        let query = FetchDescriptor<Work>(predicate: #Predicate { !$0.isHidden && $0.trashedAt == nil })
        return try context.fetch(query).compactMap { work in
            try Task.checkCancellation()
            guard !excluded.contains(work.id), included?.contains(work.id) ?? true else { return nil }
            let manualTrackIDs = Set((WorkListeningRecord.read(work.restoredListening)?.manualEntries ?? []).compactMap(\.trackID))
            let tracks = WorkVisibility.visibleTracks(in: work).compactMap { track -> TrackSource? in
                guard track.listeningDays != nil || manualTrackIDs.contains(track.id) || (includeHistory && track.playbackSeconds > 0) else { return nil }
                return TrackSource(cumulative: includeHistory ? track.playbackSeconds : 0, days: track.listeningDays, id: track.id)
            }
            guard !tracks.isEmpty || work.restoredListening != nil else { return nil }
            return Source(id: work.id, tracks: tracks, restoredListening: work.restoredListening)
        }
    }

    struct TrackLeader: Sendable {
        let workID: UUID
        let trackID: UUID
        let seconds: Double
    }

    private static func rankTracks(_ tracks: [TrackLeader]) -> [TrackLeader] {
        Array(tracks.sorted {
            $0.seconds == $1.seconds ? $0.trackID.uuidString < $1.trackID.uuidString : $0.seconds > $1.seconds
        }.prefix(3))
    }

    struct MonthlyWork: Sendable {
        var seconds = 0.0
        var days: Set<String> = []
    }

    struct SummaryTotals: Sendable {
        var totals: [String: Double] = [:]
        var comparisonSeconds = 0.0
        var winners: [String: UUID] = [:]
        var works: [UUID: Double] = [:]
        var workDays: [UUID: Set<String>] = [:]
        var tracks: [TrackLeader] = []
        var monthlyWorks: [String: [UUID: MonthlyWork]] = [:]
        var firstWorkDays: [UUID: String] = [:]
        var listenedWorks: Set<UUID> = []
        var cumulativeSecondsByWork: [UUID: Double] = [:]
    }

    @concurrent static func monthlyOverview(
        sources: [Source], days: Set<String>, excluding excluded: Set<UUID>, includeHistory: Bool = false,
        comparisonDays: Set<String> = []
    ) async throws -> SummaryTotals {
        var result = SummaryTotals()
        var leaders: [String: (id: UUID, seconds: Double)] = [:]
        var visited = Set<UUID>()
        for source in sources where !excluded.contains(source.id) && visited.insert(source.id).inserted {
            try Task.checkCancellation()
            let work = WorkTotal(source, onlyDays: days, includeHistory: includeHistory, comparisonDays: comparisonDays)
            result.tracks = rankTracks(result.tracks + work.trackRanking)
            if includeHistory, work.cumulative.isFinite, work.cumulative > 0 {
                result.listenedWorks.insert(source.id)
                result.cumulativeSecondsByWork[source.id] = work.cumulative
            }
            for (day, seconds) in work.days where seconds.isFinite && seconds > 0 {
                if comparisonDays.contains(day) { result.comparisonSeconds += seconds }
                if includeHistory {
                    result.listenedWorks.insert(source.id)
                    if day < (result.firstWorkDays[source.id] ?? "9999") {
                        result.firstWorkDays[source.id] = day
                    }
                }
                guard days.contains(day) else { continue }
                if includeHistory {
                    let month = String(day.prefix(7))
                    result.monthlyWorks[month, default: [:]][source.id, default: MonthlyWork()].seconds += seconds
                    result.monthlyWorks[month, default: [:]][source.id, default: MonthlyWork()].days.insert(day)
                }
                result.totals[day, default: 0] += seconds
                result.works[source.id, default: 0] += seconds
                result.workDays[source.id, default: []].insert(day)
                if let current = leaders[day],
                   current.seconds > seconds || (current.seconds == seconds && current.id.uuidString < source.id.uuidString) {
                    continue
                }
                leaders[day] = (source.id, seconds)
            }
        }
        result.winners = leaders.mapValues(\.id)
        return result
    }

    let revision = UUID()
    private var works: [UUID: WorkTotal] = [:]
    private var dates: [String: Date] = [:]
    var dailyTotals: [String: Double] = [:]
    var hasListened: Bool { works.values.contains { $0.cumulative > 0 } }

    init(sources: [Source]) {
        var seen = Set<UUID>()
        self.init(totals: sources.filter { seen.insert($0.id).inserted }.map { ($0.id, WorkTotal($0)) })
    }
    fileprivate init(totals: [(UUID, WorkTotal)]) {
        for (id, total) in totals {
            works[id] = total
            for (day, seconds) in total.days { dailyTotals[day, default: 0] += seconds }
        }
        let calendar = ListeningHistory.calendar
        for day in dailyTotals.keys { dates[day] = ListeningHistory.date(day, calendar: calendar) }
    }

    /// 回顾页从已准备的逐作品汇总生成展示结果，原汇总仍供首页复用。
    @concurrent func excludingFromReview(_ ids: Set<UUID>) async throws -> Self {
        guard !ids.isDisjoint(with: works.keys) else { return self }
        var included: [(UUID, WorkTotal)] = []
        for (id, total) in works {
            try Task.checkCancellation()
            if !ids.contains(id) { included.append((id, total)) }
        }
        return Self(totals: included)
    }

    func secondsByWork(during interval: DateInterval?) -> [UUID: Double] {
        guard let interval else { return works.mapValues(\.cumulative) }
        let included = Set(dates.compactMap { key, date in date >= interval.start && date < interval.end ? key : nil })
        return works.mapValues { total in
            total.days.reduce(0) { $0 + (included.contains($1.key) ? $1.value : 0) }
        }
    }

    struct CalendarRank: Sendable {
        let workID: UUID
        let seconds: Double
    }

    /// 在已有逐作品汇总上一次建立按日排序的索引，日期切换只查当天的结果。
    @concurrent func calendarRanks() async throws -> [String: [CalendarRank]] {
        var rankings: [String: [CalendarRank]] = [:]
        for (id, work) in works {
            try Task.checkCancellation()
            for (day, seconds) in work.days where seconds.isFinite && seconds > 0 && dates[day] != nil {
                rankings[day, default: []].append(CalendarRank(workID: id, seconds: seconds))
            }
        }
        for day in Array(rankings.keys) {
            try Task.checkCancellation()
            rankings[day]?.sort {
                $0.seconds == $1.seconds ? $0.workID.uuidString < $1.workID.uuidString : $0.seconds > $1.seconds
            }
        }
        return rankings
    }

}

/// 首页与回顾共用逐作品汇总；仅保留最近一次请求的作品，不积累历史范围。
actor ListeningReviewCache {
    static let shared = ListeningReviewCache()

    struct Result: Sendable {
        let review: ListeningReviewData
        let rebuiltWorks: Int
        let reusedWorks: Int
        let decodedTracks: Int
        let rebuiltReview: Bool
    }
    private struct Entry {
        let source: ListeningReviewData.Source
        let total: ListeningReviewData.WorkTotal
    }
    private var cached: [UUID: Entry] = [:]
    private var lastIDs: [UUID] = []
    private var lastTimeZone: TimeZone?
    private var lastReview: ListeningReviewData?

    func load(_ sources: [ListeningReviewData.Source]) throws -> Result {
        var next: [UUID: Entry] = [:]
        var totals: [(UUID, ListeningReviewData.WorkTotal)] = []
        var rebuilt = 0, reused = 0, decoded = 0
        for source in sources where next[source.id] == nil {
            try Task.checkCancellation()
            let entry: Entry
            if let old = cached[source.id], old.source == source {
                entry = old
                reused += 1
            } else {
                entry = Entry(source: source, total: ListeningReviewData.WorkTotal(source))
                rebuilt += 1
                decoded += source.tracks.count
            }
            next[source.id] = entry
            totals.append((source.id, entry.total))
        }
        try Task.checkCancellation()
        let ids = totals.map(\.0)
        let timeZone = TimeZone.current
        let rebuildReview = rebuilt > 0 || ids != lastIDs || timeZone != lastTimeZone || lastReview == nil
        let review = rebuildReview ? ListeningReviewData(totals: totals) : lastReview!
        cached = next
        lastIDs = ids
        lastTimeZone = timeZone
        lastReview = review
        return Result(review: review, rebuiltWorks: rebuilt, reusedWorks: reused,
                      decodedTracks: decoded, rebuiltReview: rebuildReview)
    }
}
