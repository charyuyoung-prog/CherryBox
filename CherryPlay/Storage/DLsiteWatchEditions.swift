import Foundation
import SwiftData

nonisolated struct DLsiteWatchEdition: Codable, Hashable, Sendable {
    let code: String
    let language: String
    let label: String
    var key: String { code + "|" + language }
}
nonisolated struct DLsiteWatchEditionEvent: Codable, Identifiable, Sendable {
    let id: String
    let code: String
    let language: String
    let detectedAt: Date
    var read = false
    var favorite: Bool? = nil
    var readAt: Date?
    var recent: Bool? = nil
    var releasedOn: String? = nil
    var url: URL? {
        guard DLsiteMetadataClient.code(from: code) == code else { return nil }
        return URL(string: "https://www.dlsite.com/maniax/work/=/product_id/\(code).html")
    }
}

@MainActor protocol DLsiteEditionState: AnyObject {
    var watchesEditions: Bool { get set }
    var editionStoppedAt: Date? { get set }
    var editionBaseline: Data? { get set }
    var editionEvents: Data? { get set }
    var editionSeenKeys: Data? { get set }
    var editionDismissedKeys: [String]? { get set }
    var editionCheckedAt: Date? { get set }
    var editionError: String? { get set }
}
extension DLsiteWatchRecord: DLsiteEditionState {}

/// 译本监测独立于心愿清单；保留与旧记录相同的监测字段以原样迁入。
@Model final class DLsiteEditionSubscription: DLsiteEditionState {
    @Attribute(.unique) var code: String
    var title: String
    var coverURL: String?
    var creators: String?
    var circle: String?
    var addedAt: Date = Date()
    var watchesEditions = true
    var recentImportedAt: Date?
    var editionStoppedAt: Date?
    var editionBaseline: Data?
    var editionEvents: Data?
    var editionSeenKeys: Data?
    var editionDismissedKeys: [String]?
    var editionCheckedAt: Date?
    var editionError: String?
    init(code: String, title: String, coverURL: String? = nil) { self.code = code; self.title = title; self.coverURL = coverURL }
}

@MainActor enum DLsiteWatchEditions {
    static func setMonitoring(_ enabled: Bool, for work: any DLsiteEditionState, preservingBaseline: Bool = false, at date: Date = .now) {
        if enabled && !work.watchesEditions && !preservingBaseline { work.editionBaseline = nil }
        if !enabled && work.watchesEditions { work.editionStoppedAt = date }
        if enabled { work.editionStoppedAt = nil }
        work.watchesEditions = enabled
    }

    /// 第一次只保存基线；旧日志坏掉时保留原数据，不重置为一份空基线。
    static func record(_ editions: [DLsiteWatchEdition], for work: any DLsiteEditionState, at date: Date) throws {
        let previous = try work.editionBaseline.map { try JSONDecoder().decode([DLsiteWatchEdition].self, from: $0) }
        var events = try work.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        var seen = Set(try work.editionSeenKeys.map { try JSONDecoder().decode([String].self, from: $0) } ?? [])
        seen.formUnion(previous?.map(\.key) ?? [])
        seen.formUnion(events.map(\.id))
        seen.formUnion(work.editionDismissedKeys ?? [])
        for edition in editions {
            if previous != nil && seen.insert(edition.key).inserted {
                events.append(.init(id: edition.key, code: edition.code, language: edition.label, detectedAt: date))
            } else { seen.insert(edition.key) }
        }
        // 先编码成功，再替换持久值。
        let baseline = try JSONEncoder().encode(editions)
        let log = try JSONEncoder().encode(events)
        let seenData = try JSONEncoder().encode(seen.sorted())
        work.editionBaseline = baseline; work.editionEvents = log; work.editionSeenKeys = seenData
        work.editionCheckedAt = date; work.editionError = nil
    }
    /// 只导入官方发售日期在最近30天内的译本；不把现有全部版本冒充新增。
    static func recordRecent(_ edition: DLsiteWatchEdition, releasedAt: Date, for work: any DLsiteEditionState, at date: Date, days: Int = 30, selectedStart: Date? = nil, selectedEnd: Date? = nil) throws {
        guard edition.language.uppercased() != "JPN", releasedAt >= (selectedStart ?? DLsiteWatchValues.recentCutoff(at: date, days: days)), releasedAt <= min(date, selectedEnd ?? date) else { return }
        var events = try work.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        guard !events.contains(where: { $0.id == edition.key }), !(work.editionDismissedKeys ?? []).contains(edition.key) else { return }
        var seen = Set(try work.editionSeenKeys.map { try JSONDecoder().decode([String].self, from: $0) } ?? [])
        seen.insert(edition.key)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "Asia/Tokyo"); formatter.dateFormat = "yyyy-MM-dd"
        events.append(.init(id: edition.key, code: edition.code, language: edition.label, detectedAt: date, recent: true, releasedOn: formatter.string(from: releasedAt)))
        let log = try JSONEncoder().encode(events), keys = try JSONEncoder().encode(seen.sorted())
        work.editionEvents = log; work.editionSeenKeys = keys
    }

    static func clearArchive(for work: any DLsiteEditionState, only code: String? = nil) throws {
        let events = try work.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        let read = Set(events.filter { $0.read && (code == nil ? $0.favorite != true : $0.id == code) }.map(\.id))
        guard !read.isEmpty else { return }
        let log = try JSONEncoder().encode(events.filter { !read.contains($0.id) })
        let oldSeen = try work.editionSeenKeys.map { try JSONDecoder().decode([String].self, from: $0) } ?? []
        let seen = try JSONEncoder().encode(Set(oldSeen).union(read).sorted())
        work.editionEvents = log; work.editionSeenKeys = seen
        work.editionDismissedKeys = Set(work.editionDismissedKeys ?? []).union(read).sorted()
    }
    /// 只迁一次；清空独立监测记录后不会从旧心愿记录重新冒出来。
    static func migrate(_ old: [DLsiteWatchRecord], into existing: [DLsiteEditionSubscription], context: ModelContext) throws -> [DLsiteEditionSubscription] {
        var result = existing, indexed = Dictionary(uniqueKeysWithValues: existing.map { ($0.code, $0) })
        for work in old where work.editionMigrated != true {
            guard work.watchesEditions || work.editionBaseline != nil || work.editionEvents != nil || work.editionStoppedAt != nil else { continue }
            if indexed[work.code] == nil {
                let row = DLsiteEditionSubscription(code: work.code, title: work.title.isEmpty ? work.code : work.title, coverURL: work.coverURL)
                row.creators = work.creators; row.circle = work.circle
                row.addedAt = work.addedAt; row.watchesEditions = work.watchesEditions; row.editionStoppedAt = work.editionStoppedAt
                row.editionBaseline = work.editionBaseline; row.editionEvents = work.editionEvents; row.editionSeenKeys = work.editionSeenKeys
                row.editionDismissedKeys = work.editionDismissedKeys; row.editionCheckedAt = work.editionCheckedAt; row.editionError = work.editionError
                context.insert(row); result.append(row); indexed[row.code] = row
            }
            work.editionMigrated = true
        }
        try context.save()
        return result.sorted { $0.addedAt == $1.addedAt ? $0.code < $1.code : $0.addedAt > $1.addedAt }
    }
    static func markRead(_ id: String, for work: any DLsiteEditionState, at date: Date = .now) throws {
        try setRead(true, id: id, for: work, at: date)
    }
    static func setFavorite(_ favorite: Bool, id: String, for row: any DLsiteEditionState) throws {
        var events = try row.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        events[index].favorite = favorite ? true : nil
        row.editionEvents = try JSONEncoder().encode(events)
    }

    static func setRead(_ read: Bool, id: String, for work: any DLsiteEditionState, at date: Date = .now) throws {
        var events = try work.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        if let index = events.firstIndex(where: { $0.id == id }) {
            events[index].read = read
            events[index].readAt = read ? (events[index].readAt ?? date) : nil
        }
        work.editionEvents = try JSONEncoder().encode(events)
    }
    /// 只在进入页面时清理：未读不删除；旧已读记录从首次迁移起保留30天。
    @discardableResult static func cleanArchive(for work: any DLsiteEditionState, at date: Date = .now, calendar: Calendar = .current) throws -> Bool {
        guard work.editionEvents != nil || work.editionBaseline != nil else { return false }
        var events = try work.editionEvents.map { try JSONDecoder().decode([DLsiteWatchEditionEvent].self, from: $0) } ?? []
        let oldSeen = Set(try work.editionSeenKeys.map { try JSONDecoder().decode([String].self, from: $0) } ?? [])
        let baseline = try work.editionBaseline.map { try JSONDecoder().decode([DLsiteWatchEdition].self, from: $0) } ?? []
        let seen = oldSeen.union(events.map(\.id)).union(baseline.map(\.key))
        var changed = work.editionSeenKeys == nil || seen != oldSeen
        for index in events.indices where events[index].read && events[index].readAt == nil {
            events[index].readAt = date; changed = true
        }
        let cutoff = calendar.date(byAdding: .day, value: -30, to: date) ?? date.addingTimeInterval(-30 * 86400)
        let kept = events.filter { $0.favorite == true || !$0.read || $0.readAt.map { $0 > cutoff } != false }
        changed = changed || kept.count != events.count
        guard changed else { return false }
        let log = try JSONEncoder().encode(kept), keys = try JSONEncoder().encode(seen.sorted())
        work.editionEvents = log; work.editionSeenKeys = keys
        work.editionDismissedKeys = Set(work.editionDismissedKeys ?? []).union(events.filter { event in !kept.contains(where: { $0.id == event.id }) }.map(\.id)).sorted()
        return true
    }
}
