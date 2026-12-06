import Foundation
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

        init(_ source: Source, onlyDays: Set<String>? = nil) {
            let record = WorkListeningRecord.read(source.restoredListening)
            cumulative = record?.history.seconds ?? 0
            days = record?.history.days ?? [:]
            if let onlyDays { days = days.filter { onlyDays.contains($0.key) } }
            for track in source.tracks {
                let baseline = track.id.flatMap { record?.counters[$0.uuidString] }
                cumulative += max(0, (track.cumulative.isFinite ? max(0, track.cumulative) : 0) - (baseline?.seconds ?? 0))
                var trackSeconds = 0.0
                for day in ListeningHistory.decode(track.days) where day.seconds.isFinite && day.seconds > 0 && (onlyDays?.contains(day.day) ?? true) {
                    let seconds = max(0, day.seconds - (baseline?.days[day.day] ?? 0))
                    days[day.day, default: 0] += seconds
                    // 音轨自己的真实按日记录不扣作品总计的恢复基线。
                    trackSeconds += day.seconds
                }
                if let id = track.id, trackSeconds.isFinite, trackSeconds > 0 {
                    trackRanking = ListeningReviewData.rankTracks(trackRanking + [
                        TrackLeader(workID: source.id, trackID: id, seconds: trackSeconds)
                    ])
                }
            }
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

    /// 月报只保留所选日期的汇总和第一名，不创建全历史回顾对象。
    @concurrent static func monthlyOverview(
        sources: [Source], days: Set<String>, excluding excluded: Set<UUID>
    ) async throws -> (totals: [String: Double], winners: [String: UUID], works: [UUID: Double], workDays: [UUID: Set<String>], tracks: [TrackLeader]) {
        var totals: [String: Double] = [:]
        var leaders: [String: (id: UUID, seconds: Double)] = [:]
        var workTotals: [UUID: Double] = [:]
        var workDays: [UUID: Set<String>] = [:]
        var trackRanking: [TrackLeader] = []
        var visited = Set<UUID>()
        for source in sources where !excluded.contains(source.id) && visited.insert(source.id).inserted {
            try Task.checkCancellation()
            let work = WorkTotal(source, onlyDays: days)
            trackRanking = rankTracks(trackRanking + work.trackRanking)
            for (day, seconds) in work.days where seconds.isFinite && seconds > 0 {
                totals[day, default: 0] += seconds
                workTotals[source.id, default: 0] += seconds
                workDays[source.id, default: []].insert(day)
                if let current = leaders[day],
                   current.seconds > seconds || (current.seconds == seconds && current.id.uuidString < source.id.uuidString) {
                    continue
                }
                leaders[day] = (source.id, seconds)
            }
        }
        return (totals, leaders.mapValues(\.id), workTotals, workDays, trackRanking)
    }

}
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

/// 当前音轨计数的快照只用于扣除恢复前已有计数，防止旧版逐轨恢复或重复恢复叠加。
/// 这里只记录当前音轨UUID；不从旧包带回任何音轨对应关系。
nonisolated struct WorkListeningRecord: Codable, Sendable {
    let history: WorkListeningHistory
    let counters: [String: WorkListeningHistory]
    static func read(_ data: Data?) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data), value.history.valid,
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
}
import Foundation

/// 以收听当时的本地公历日期保存；旅行或切换时区后不重写历史归属。
nonisolated struct ListeningDay: Codable, Sendable {
    var day: String
    var seconds: Double
}

nonisolated enum ReviewPeriod: String, CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: Self { self }
    var title: String {
        switch self { case .day: "日"; case .week: "周"; case .month: "月"; case .year: "年"; case .all: "累计" }
    }
    var previousTitle: String {
        switch self { case .day: "昨日"; case .week: "上周"; case .month: "上月"; case .year: "去年"; case .all: "" }
    }
    var component: Calendar.Component {
        switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year; case .all: .day }
    }
}

nonisolated enum ReviewNumber {
    static func compact(_ value: Decimal, fractionDigits: Int = 2, startingAt minimum: Decimal = 10_000) -> String {
        let magnitude = abs(value)
        let locale = Locale(identifier: "zh_CN")
        guard magnitude >= minimum else {
            return value.formatted(.number.precision(.fractionLength(0...fractionDigits)).locale(locale))
        }
        let divisor: Decimal
        let suffix: String
        switch magnitude {
        case 1_000_000_000...: (divisor, suffix) = (1_000_000_000, "B")
        case 1_000_000...: (divisor, suffix) = (1_000_000, "M")
        default: (divisor, suffix) = (1_000, "K")
        }
        return (value / divisor).formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + suffix
    }
}

/// 进入日历时按周期汇总，点选日期时直接查对应的周、月、年。
nonisolated struct ReviewCalendarTotals<Value> {
    static var periods: [ReviewPeriod] { [.week, .month, .year] }
    private var values: [ReviewPeriod: [Date: Value]] = [:]

    init(_ daily: [String: Value], zero: Value, merge: (inout Value, Value) -> Void) {
        let calendar = ListeningHistory.calendar
        for (key, value) in daily {
            guard let date = ListeningHistory.date(key, calendar: calendar) else { continue }
            for period in Self.periods {
                guard let start = ListeningHistory.interval(period, at: date, calendar: calendar)?.start else { continue }
                merge(&values[period, default: [:]][start, default: zero], value)
            }
        }
    }

    func value(for period: ReviewPeriod, at date: Date) -> Value? {
        guard let start = ListeningHistory.interval(period, at: date)?.start else { return nil }
        return values[period]?[start]
    }
}

nonisolated enum ListeningHistory {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current; value.firstWeekday = 2; value.minimumDaysInFirstWeek = 4
        return value
    }
    static func key(_ date: Date, calendar: Calendar = calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    static func date(_ key: String, calendar: Calendar = calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              self.key(date, calendar: calendar) == key else { return nil }
        return date
    }
    static func decode(_ data: Data?) -> [ListeningDay] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ListeningDay].self, from: data)) ?? []
    }
    static func valid(_ data: Data) -> Bool {
        guard let days = try? JSONDecoder().decode([ListeningDay].self, from: data),
              Set(days.map(\.day)).count == days.count else { return false }
        return days.allSatisfy { date($0.day) != nil && $0.seconds.isFinite && $0.seconds >= 0 }
    }
    /// 增量是真实播放秒数，按午夜边界拆分，不把拖动距离记入日期。
    static func adding(_ seconds: Double, endingAt end: Date, to data: Data?, calendar: Calendar = calendar) -> Data? {
        guard seconds.isFinite, seconds > 0, end.timeIntervalSinceReferenceDate.isFinite else { return data }
        var values = Dictionary(uniqueKeysWithValues: decode(data).map { ($0.day, $0.seconds) })
        var cursor = end.addingTimeInterval(-seconds)
        while cursor < end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)), next > cursor else { return data }
            let boundary = min(end, next)
            values[key(cursor, calendar: calendar), default: 0] += boundary.timeIntervalSince(cursor)
            cursor = boundary
        }
        return try? JSONEncoder().encode(values.keys.sorted().map { ListeningDay(day: $0, seconds: values[$0] ?? 0) })
    }
    static func interval(_ period: ReviewPeriod, at date: Date, calendar: Calendar = calendar) -> DateInterval? {
        period == .all ? nil : calendar.dateInterval(of: period.component, for: date)
    }
    static func contains(_ day: ListeningDay, in interval: DateInterval?, calendar: Calendar = calendar) -> Bool {
        guard let interval else { return true }
        guard let date = date(day.day, calendar: calendar) else { return false }
        return date >= interval.start && date < interval.end
    }
    static func shifted(_ date: Date, period: ReviewPeriod, by offset: Int, calendar: Calendar = calendar) -> Date {
        calendar.date(byAdding: period.component, value: offset, to: date) ?? date
    }
    static func chartDays(_ period: ReviewPeriod, at date: Date, calendar: Calendar = calendar) -> [Date] {
        let count = period == .month ? 30 : 7
        let start = period == .week ? interval(.week, at: date, calendar: calendar)?.start ?? date
            : calendar.date(byAdding: .day, value: 1 - count, to: calendar.startOfDay(for: date)) ?? date
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
    static func elapsedDays(_ interval: DateInterval, now: Date = Date(), calendar: Calendar = calendar) -> Int {
        let last = min(interval.end.addingTimeInterval(-1), now)
        guard last >= interval.start else { return 0 }
        return (calendar.dateComponents([.day], from: interval.start, to: calendar.startOfDay(for: last)).day ?? 0) + 1
    }
    /// 六个自然月，包含所选月份；从月初移动，避免31日造成月份偏移。
    static func chartMonths(at date: Date, calendar: Calendar = calendar) -> [Date] {
        let start = interval(.month, at: date, calendar: calendar)?.start ?? date
        return (-5...0).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
    }
    /// 任意起止日期补齐自然周；范围之外的格由界面留空。
    static func heatmapWeeks(from start: Date, through end: Date, calendar: Calendar = calendar) -> [[Date]] {
        guard start <= end,
              let firstWeek = interval(.week, at: start, calendar: calendar)?.start,
              let lastWeek = interval(.week, at: end, calendar: calendar)?.start else { return [] }
        let count = (calendar.dateComponents([.day], from: firstWeek, to: lastWeek).day ?? 0) / 7
        return (0...count).map { offset in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: offset * 7 + $0, to: firstWeek) }
        }
    }
    /// 周一为首列，补齐整周的月历格；相邻月份用空格呈现。
    static func calendarDays(in month: Date, calendar: Calendar = calendar) -> [Date?] {
        guard let interval = interval(.month, at: month, calendar: calendar),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let offset = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let days = (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        let trailing = (7 - (offset + count) % 7) % 7
        return Array(repeating: nil, count: offset) + days + Array(repeating: nil, count: trailing)
    }
    /// 固定时长刻度，使跨月颜色也可直接比较。
    static func heatLevel(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        if seconds < 1800 { return 1 }
        if seconds < 3600 { return 2 }
        if seconds < 7200 { return 3 }
        return 4
    }
    static func checkInDuration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        if seconds < 1 { return "<1s" }
        if seconds < 60 { return "\(Int(seconds))s" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        return hoursMinutes(seconds)
    }

    static func hoursMinutes(_ seconds: Double, compact: Bool = false) -> String {
        let minutes = seconds.isFinite && seconds > 0 ? Int(min(seconds / 60, Double(Int.max / 2))) : 0
        let hours = minutes / 60
        if compact, hours >= 10_000 { return ReviewNumber.compact(Decimal(minutes) / 60) + "h" }
        return "\(hours)h\(minutes % 60)m"
    }
}
@main struct QA {
 static func main() async throws {
  let a=UUID(uuidString:"00000000-0000-0000-0000-000000000001")!, b=UUID(uuidString:"00000000-0000-0000-0000-000000000002")!
  let t1=UUID(uuidString:"00000000-0000-0000-0000-000000000011")!, t2=UUID(uuidString:"00000000-0000-0000-0000-000000000012")!, t3=UUID(uuidString:"00000000-0000-0000-0000-000000000013")!
  func data(_ values:[ListeningDay]) throws -> Data { try JSONEncoder().encode(values) }
  let days:Set<String>=["2026-11-01","2026-11-02"]
  let one=ListeningReviewData.Source(id:a,tracks:[.init(cumulative:99999,days:try data([.init(day:"2026-11-01",seconds:100),.init(day:"2026-10-01",seconds:9999)]),id:t1),.init(cumulative:50,days:try data([.init(day:"2026-11-02",seconds:50)]),id:t2)])
  let two=ListeningReviewData.Source(id:b,tracks:[.init(cumulative:120,days:try data([.init(day:"2026-11-01",seconds:120)]),id:t3)])
  var result=try await ListeningReviewData.monthlyOverview(sources:[one,two,one],days:days,excluding:[])
  precondition(result.tracks.first?.trackID==t3 && result.tracks.first?.seconds==120 && result.works[a]==150 && result.works[b]==120)
  print("PASS 月份过滤、按时长选轨、跨作品、重复作品去重、原作品总计保留")
  result=try await ListeningReviewData.monthlyOverview(sources:[one,two],days:days,excluding:[b])
  precondition(result.tracks.first?.trackID==t1 && result.tracks.first?.seconds==100 && result.works[b]==nil)
  print("PASS 排除作品同步排除音轨")
  let record=WorkListeningRecord(history:.init(seconds:500,days:["2026-11-01":500]),counters:[t1.uuidString:.init(seconds:90,days:["2026-11-01":90]),t2.uuidString:.init(seconds:50,days:["2026-11-02":50])])
  var restored=one;restored.restoredListening=try JSONEncoder().encode(record)
  result=try await ListeningReviewData.monthlyOverview(sources:[restored],days:days,excluding:[])
  precondition(result.tracks.first?.trackID==t1 && result.tracks.first?.seconds==100 && result.works[a]==510)
  print("PASS 修正：音轨100秒保留，作品总计仍为510秒，恢复历史不归给音轨")
  let history=ListeningReviewData.Source(id:a,tracks:[],restoredListening:restored.restoredListening)
  result=try await ListeningReviewData.monthlyOverview(sources:[history],days:days,excluding:[])
  precondition(result.tracks.isEmpty && result.works[a]==500)
  let tie=ListeningReviewData.Source(id:a,tracks:[.init(cumulative:120,days:two.tracks[0].days,id:t1)])
  for sources in [[tie,two],[two,tie]] {
   let value=try await ListeningReviewData.monthlyOverview(sources:sources,days:days,excluding:[])
   precondition(value.tracks.first?.trackID==t1)
  }
  print("PASS 仅作品历史无音轨、同分顺序稳定")
  result=try await ListeningReviewData.monthlyOverview(sources:[.init(id:a,tracks:[.init(cumulative:100,days:Data("bad".utf8),id:t1)])],days:days,excluding:[])
  precondition(result.tracks.isEmpty && result.totals.isEmpty)
  print("PASS 无有效逐轨记录返回空排行")
  let ranked=try await ListeningReviewData.monthlyOverview(sources:[one,two],days:days,excluding:[])
  precondition(ranked.tracks.map(\.trackID)==[t3,t1,t2])
  let fourth=ListeningReviewData.Source(id:UUID(),tracks:[.init(cumulative:20,days:try data([.init(day:"2026-11-01",seconds:20)]),id:UUID())])
  let limited=try await ListeningReviewData.monthlyOverview(sources:[one,two,fourth],days:days,excluding:[])
  precondition(limited.tracks.count==3 && limited.tracks.map(\.trackID)==[t3,t1,t2])
  var fullyCovered=one
  let full=WorkListeningRecord(history:.init(seconds:150,days:["2026-11-01":100,"2026-11-02":50]),counters:[t1.uuidString:.init(seconds:100,days:["2026-11-01":100]),t2.uuidString:.init(seconds:50,days:["2026-11-02":50])])
  fullyCovered.restoredListening=try JSONEncoder().encode(full)
  let preserved=try await ListeningReviewData.monthlyOverview(sources:[fullyCovered],days:days,excluding:[])
  precondition(preserved.tracks.map(\.seconds)==[100,50] && preserved.works[a]==150)
  print("PASS 前三名顺序、仅保留三首、恢复基线完全覆盖时真实音轨仍显示")
 }
}
