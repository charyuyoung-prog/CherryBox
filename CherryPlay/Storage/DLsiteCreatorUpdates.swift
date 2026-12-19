import Foundation
import SwiftData

@Model final class DLsiteCreatorSubscription {
    @Attribute(.unique) var id: String
    var kind: String
    var name: String
    var sourceID: String
    var addedAt: Date = Date()
    var checkedAt: Date?
    var seen: Data?
    var frontier: Data?
    var events: Data?
    var lastError: String?
    var verifiedWorks: Data?
    var mutedWorks: [String]?
    var unfollowedAt: Date?
    var dismissedEvents: [String]?
    var recentImportedAt: Date?
    var historyNextPage: Int?
    var historyCutoff: Date?
    var historyEnd: Date?
    init(kind: String, name: String, sourceID: String) {
        self.kind = kind; self.name = name; self.sourceID = sourceID
        id = kind + "|" + sourceID
    }
}

nonisolated struct DLsiteCreatorWork: Codable, Sendable {
    let code: String
    let title: String
    let voices: [String]
    let circleID: String?
    let release: String?
    let url: String
    var cover: String? = nil
    var circle: String? = nil
}
nonisolated struct DLsiteCreatorEvent: Codable, Identifiable, Sendable {
    var id: String { work.code }
    let work: DLsiteCreatorWork
    let detectedAt: Date
    var read = false
    var favorite: Bool? = nil
    var readAt: Date?
    var recent: Bool? = nil
}
nonisolated struct DLsiteCreatorIdentity: Identifiable, Hashable, Sendable {
    var id: String { kind + "|" + sourceID }
    let kind: String
    let name: String
    let sourceID: String
}

/// 使用DLsite官方公开作品列表；不请求账号、Cookie或媒体。
nonisolated struct DLsiteCreatorIndex: Sendable {
    static let maximumPage = 60
    let session: URLSession
    init(session: URLSession? = nil) { self.session = session ?? DLsiteMetadataClient().session }
    struct Page: Sendable {
        let codes: [String]
        let identities: [DLsiteCreatorIdentity]
        let total: Int
        var hasMore: Bool? = nil
        var primaryCodes: [String]? = nil
    }
    func page(kind: String, name: String, sourceID: String? = nil, number: Int) async throws -> Page {
        guard ["CV", "社团"].contains(kind), !name.isEmpty, name.count <= 80,
              !name.contains("$"), !name.contains(":"), number > 0, number <= Self.maximumPage else { throw Failure.invalidName }
        var components = URLComponents(string: "https://www.dlsite.com")!
        if kind == "社团", let sourceID, sourceID.range(of: "^RG[0-9]{5,10}$", options: .regularExpression) != nil {
            components.path = "/girls/circle/profile/=/maker_id/\(sourceID)/order/release_d/per_page/30/page/\(number)"
        } else {
            let field = kind == "CV" ? "keyword_creater" : "keyword"
            let query = kind == "CV" ? "\"" + name + "\"" : name
            components.path = "/girls/fsr/=/\(field)/\(query)/order/release_d/per_page/30/page/\(number)"
        }
        let html = try await listingHTML(components.url!)
        let listing = try Self.listing(html, page: number)
        var codes = listing.codes
        if kind == "CV", number == 1 {
            // 商业音声补查最新一页。原有历史分页仍使用 girls 页码。
            components.path = "/garumani/fsr/=/keyword_creater/\"\(name)\"/work_type_category/audio/order/release_d/per_page/30/page/1"
            let commercialHTML = try await listingHTML(components.url!)
            let commercial = try Self.listing(commercialHTML, page: number)
            let primary = Set(codes)
            codes += commercial.codes.filter { $0.hasPrefix("BJ") && !primary.contains($0) }
        }
        var identities: [DLsiteCreatorIdentity] = []
        if kind == "社团" {
            let escaped = NSRegularExpression.escapedPattern(for: name.replacingOccurrences(of: "&", with: "&amp;"))
            let pattern = #"<a\b[^>]*href="https://www\.dlsite\.com/[^" ]*/maker_id/(RG[0-9]{5,10})\.html"[^>]*>\s*"# + escaped + #"\s*</a>"#
            let regex = try NSRegularExpression(pattern: pattern)
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range(at: 1), in: html) {
                    let value = DLsiteCreatorIdentity(kind: kind, name: name, sourceID: String(html[range]))
                    if !identities.contains(value) { identities.append(value) }
                }
            }
        } else if sourceID == nil {
            let official = DLsiteMetadataClient(session: session)
            for code in codes.prefix(10) {
                let work = try await official.fetchCreatorWork(code)
                try Task.checkCancellation()
                if work.voices.contains(name) {
                    identities = [.init(kind: kind, name: name, sourceID: "DLsite:" + name)]; break
                }
            }
        }
        return .init(codes: codes, identities: identities, total: -1, hasMore: listing.more,
                     primaryCodes: codes == listing.codes ? nil : listing.codes)
    }

    private func listingHTML(_ url: URL) async throws -> String {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "www.dlsite.com", http.url?.scheme == "https", data.count <= 2_097_152,
              let html = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
        return html
    }

    static func listing(_ html: String, page: Int) throws -> (codes: [String], more: Bool) {
        let tags = try NSRegularExpression(pattern: #"<a\b[^>]*data-component="search-result-title-link"[^>]*>"#)
        let codePattern = try NSRegularExpression(pattern: #"/product_id/((?:RJ|BJ)[0-9]{5,10})\.html"#)
        var codes: [String] = [], seen = Set<String>()
        for tag in tags.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(tag.range, in: html) else { continue }
            let value = String(html[range])
            if let match = codePattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
               let range = Range(match.range(at: 1), in: value) {
                let code = String(value[range]); if seen.insert(code).inserted { codes.append(code) }
            }
        }
        guard !codes.isEmpty || html.contains("該当する作品") || html.contains("見つかりません") else { throw Failure.incomplete }
        let more = html.range(of: "/page/\(page + 1)(?:/|\"|')", options: .regularExpression) != nil
        return (codes, more)
    }

    enum Failure: LocalizedError {
        case invalidName, unavailable, incomplete, limit, missingRelease, futureRelease
        var errorDescription: String? {
            switch self {
            case .invalidName: "请输入完整的 CV／社团名称（最多80字，不含 $ 或冒号）。"
            case .unavailable: "DLsite官方列表暂不可用，请稍后手动重试。"
            case .incomplete: "DLsite列表未完整读取，旧检查基线已保留。"
            case .limit: "新增候选超过本次检查范围，未推进基线；请稍后重试。"
            case .futureRelease: "候选作品尚未发售，保留至下次手动检查。"
            case .missingRelease: "官方发售日期暂缺，保留候选待下次核验。"
            }
        }
    }
}

@MainActor enum DLsiteCreatorUpdates {
    /// 初次最多建立最近150条收录基线；后续遇到完整已知页即停止，最多检查300条。
    /// 到达上限或分页异常会报错，不把截断结果当成检查完成。
    static func refresh(_ row: DLsiteCreatorSubscription, index: DLsiteCreatorIndex = .init(),
                        official: DLsiteMetadataClient = .init(), pause: Duration = .seconds(1),
                        save: () throws -> Void) async throws {
        let known = try seen(row)
        let boundary = Set(try (row.frontier ?? row.seen).map { try JSONDecoder().decode([String].self, from: $0) } ?? [])
        var candidates = Set<String>(), reached = false
        var total: Int?
        for number in 1...10 {
            let page = try await index.page(kind: row.kind, name: row.name, sourceID: row.sourceID, number: number)
            if let total, total >= 0, page.total >= 0, total != page.total { throw DLsiteCreatorIndex.Failure.incomplete }
            total = page.total
            candidates.formUnion(page.codes)
            if (page.hasMore.map { !$0 } ?? (number * 20 >= page.total)) || (row.checkedAt != nil && !page.codes.isEmpty && page.codes.allSatisfy(boundary.contains)) || (row.checkedAt == nil && number == 5) {
                reached = true; break
            }
            try await Task.sleep(for: pause)
        }
        guard reached else { throw DLsiteCreatorIndex.Failure.limit }
        try Task.checkCancellation()
        if row.checkedAt == nil {
            try establish(candidates.sorted(), for: row, at: .now)
        } else {
            var failure: Error?
            for code in candidates.subtracting(known).sorted() {
                do {
                    let work = try await official.fetchCreatorWork(code)
                    try Task.checkCancellation()
                    try record(work, for: row, at: .now)
                } catch {
                    try Task.checkCancellation()
                    failure = error
                }
                // 保存错误必须终止，不继续改写已经失效的上下文。
                try save()
                try await Task.sleep(for: pause)
            }
            if let failure { throw failure }
            row.frontier = try JSONEncoder().encode(candidates.sorted())
            row.checkedAt = .now; row.lastError = nil
        }
        try save()
    }
    /// 用户主动回看最近30天；最多核对最近150条官网候选，不改动已读事件或已有增量边界。
    static func recent(_ row: DLsiteCreatorSubscription, index: DLsiteCreatorIndex = .init(),
                       official: DLsiteMetadataClient = .init(), at date: Date = .now,
                       pause: Duration = .seconds(1), maxPages: Int = 5, progress: (Int, Int) -> Void,
                       save: () throws -> Void) async throws -> (added: Int, limited: Bool) {
        guard (1...5).contains(maxPages) else { throw DLsiteCreatorIndex.Failure.limit }
        var candidates = Set<String>(), total: Int?, limited = false
        for number in 1...maxPages {
            let page = try await index.page(kind: row.kind, name: row.name, sourceID: row.sourceID, number: number)
            try Task.checkCancellation()
            if let total, total >= 0, page.total >= 0, total != page.total { throw DLsiteCreatorIndex.Failure.incomplete }
            total = page.total; candidates.formUnion(page.codes)
            if page.hasMore.map({ !$0 }) ?? (number * 20 >= page.total) { break }
            if number == maxPages { limited = true; break }
            try await Task.sleep(for: pause)
        }
        let before = try log(row).count
        let existing = Set(try log(row).map(\.id))
        let codes = candidates.subtracting(existing).sorted()
        var failure: Error?
        for (offset, code) in codes.enumerated() {
            try Task.checkCancellation(); progress(offset + 1, codes.count)
            do {
                let work = try await official.fetchCreatorWork(code)
                try Task.checkCancellation()
                try record(work, for: row, at: date, recentSince: DLsiteWatchValues.recentCutoff(at: date))
            } catch { try Task.checkCancellation(); failure = error }
            try save()
            if offset + 1 < codes.count { try await Task.sleep(for: pause) }
        }
        if let failure { throw failure }
        if row.checkedAt == nil { row.frontier = try JSONEncoder().encode(candidates.sorted()) }
        row.checkedAt = date; row.lastError = nil
        try save()
        return (try log(row).count - before, limited)
    }

    static func log(_ row: DLsiteCreatorSubscription) throws -> [DLsiteCreatorEvent] {
        try row.events.map { try JSONDecoder().decode([DLsiteCreatorEvent].self, from: $0) } ?? []
    }
    static func seen(_ row: DLsiteCreatorSubscription) throws -> Set<String> {
        Set(try row.seen.map { try JSONDecoder().decode([String].self, from: $0) } ?? [])
    }
    static func establish(_ codes: [String], for row: DLsiteCreatorSubscription, at date: Date) throws {
        let encoded = try JSONEncoder().encode(Array(try seen(row).union(codes)).sorted())
        let frontier = try JSONEncoder().encode(codes.sorted())
        row.seen = encoded; row.frontier = frontier
        row.checkedAt = date; row.lastError = nil
    }
    /// 官方署名不符直接略过；旧作品补收录不冒充上新。缺发售日期保留待核验。
    static func record(_ work: DLsiteCreatorWork, for row: DLsiteCreatorSubscription, at date: Date, recentSince: Date? = nil) throws {
        var known = try seen(row), events = try log(row)
        guard !(row.dismissedEvents ?? []).contains(work.code) else { return }
        if recentSince == nil { guard !known.contains(work.code) else { return } }
        else { guard !events.contains(where: { $0.id == work.code }) else { return } }
        let matches = row.kind == "CV" ? work.voices.contains(row.name) : work.circleID == row.sourceID
        if matches {
            guard let releasedAt = DLsiteWatchValues.releaseDate(work.release) else { throw DLsiteCreatorIndex.Failure.missingRelease }
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            guard releasedAt <= date else { throw DLsiteCreatorIndex.Failure.futureRelease }
            if releasedAt >= (recentSince ?? calendar.startOfDay(for: row.addedAt)) {
                events.append(.init(work: work, detectedAt: date, recent: recentSince == nil ? nil : true))
            }
        }
        known.insert(work.code)
        let encodedEvents = try JSONEncoder().encode(events)
        let encodedSeen = try JSONEncoder().encode(known.sorted())
        row.events = encodedEvents; row.seen = encodedSeen
    }
    static func setFollowing(_ following: Bool, for row: DLsiteCreatorSubscription, at date: Date = .now) {
        row.unfollowedAt = following ? nil : date
    }
    static func clearArchive(_ row: DLsiteCreatorSubscription, only code: String? = nil) throws {
        let events = try log(row)
        let cleared = Set(events.filter { $0.read && (code == nil ? $0.favorite != true : $0.id == code) }.map(\.id))
        guard !cleared.isEmpty else { return }
        let encoded = try JSONEncoder().encode(events.filter { !cleared.contains($0.id) })
        let known = try JSONEncoder().encode(try seen(row).union(cleared).sorted())
        row.events = encoded; row.seen = known
        row.dismissedEvents = Set(row.dismissedEvents ?? []).union(cleared).sorted()
    }
    static func setFavorite(_ favorite: Bool, id: String, for row: DLsiteCreatorSubscription) throws {
        var events = try log(row)
        guard let index = events.firstIndex(where: { $0.id == id }) else { return }
        events[index].favorite = favorite ? true : nil
        row.events = try JSONEncoder().encode(events)
    }

    static func setRead(_ read: Bool, code: String, for row: DLsiteCreatorSubscription, at date: Date = .now) throws {
        var events = try log(row)
        guard let index = events.firstIndex(where: { $0.id == code }) else { return }
        events[index].read = read; events[index].readAt = read ? (events[index].readAt ?? date) : nil
        row.events = try JSONEncoder().encode(events)
    }
    @discardableResult static func cleanArchive(_ row: DLsiteCreatorSubscription, at date: Date = .now) throws -> Bool {
        let events = try log(row)
        let cutoff = date.addingTimeInterval(-30 * 86400)
        let kept = events.filter { $0.favorite == true || !$0.read || ($0.readAt ?? date) > cutoff }
        guard kept.count != events.count else { return false }
        // 去重键独立于动态保留，清理归档后不重复提醒。
        let known = try seen(row).union(events.map(\.id))
        let encodedEvents = try JSONEncoder().encode(kept)
        let encodedSeen = try JSONEncoder().encode(known.sorted())
        row.events = encodedEvents; row.seen = encodedSeen
        row.dismissedEvents = Set(row.dismissedEvents ?? []).union(events.filter { event in !kept.contains(where: { $0.id == event.id }) }.map(\.id)).sorted()
        return true
    }
}
