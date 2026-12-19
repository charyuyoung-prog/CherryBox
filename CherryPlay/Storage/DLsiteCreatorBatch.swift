import Foundation

nonisolated struct DLsiteCreatorVerification: Codable, Sendable {
    let work: DLsiteCreatorWork
    let checkedAt: Date
}
nonisolated struct DLsiteCreatorBatchDetail: Decodable, Sendable {
    let regist_date: String?
    let work_image: String?
    var release: String? { regist_date.map { String($0.prefix(10)) } }
}

extension DLsiteMetadataClient {
    /// RSSHub同一接口，一次读取最多30部公开明细；缺项由调用方报告，不逐部补抓历史。
    func creatorBatch(_ codes: [String]) async throws -> [String: DLsiteCreatorBatchDetail] {
        guard !codes.isEmpty, codes.count <= 30, codes.allSatisfy({ Self.code(from: $0) == $0 }) else { throw DLsiteCreatorIndex.Failure.incomplete }
        var url = URLComponents(string: "https://www.dlsite.com/home-touch/product/info/ajax")!
        url.queryItems = [.init(name: "product_id", value: codes.joined(separator: ","))]
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "www.dlsite.com", http.url?.scheme == "https", data.count <= 4_194_304 else { throw DLsiteCreatorIndex.Failure.unavailable }
        let values = try JSONDecoder().decode([String: DLsiteCreatorBatchDetail].self, from: data)
        return values.filter { codes.contains($0.key) }
    }
}

@MainActor enum DLsiteCreatorBatch {
    struct Report { var added = 0; var failed = 0; var limited = 0; var lists = 0; var batches = 0; var details = 0 }
    private static let historyPageBatch = 10

    private struct Query: Sendable { let id: String; let kind: String; let name: String; let sourceID: String; let page: Int }
    private struct PageReply: Sendable { let id: String; let value: Result<DLsiteCreatorIndex.Page, Error> }
    private struct DetailReply: Sendable { let codes: [String]; let value: Result<[String: DLsiteCreatorBatchDetail], Error> }
    private struct WorkReply: Sendable { let code: String; let value: Result<DLsiteCreatorWork, Error> }
    private struct State {
        let row: DLsiteCreatorSubscription
        let known: Set<String>
        let boundary: Set<String>
        let existing: Set<String>
        let missingCovers: Set<String>
        let cutoff: Date
        let end: Date
        let recent: Bool
        var candidates = Set<String>()
        var selected = Set<String>()
        var done = false
        var limited = false
        var error: String?
    }

    /// SwiftData始终留在MainActor；并发闭包仅携带公开查询值与Sendable网络结果。
    static func run(_ rows: [DLsiteCreatorSubscription], recent: Bool, recentDays: Int = 30, continuingHistory: Bool = false, selectedStart: Date? = nil, selectedEnd: Date? = nil, index: DLsiteCreatorIndex = .init(),
                    official: DLsiteMetadataClient = .init(), at now: Date = .now,
                    progress: (String) -> Void, save: () throws -> Void) async throws -> Report {
        let rows = rows.filter {
            $0.unfollowedAt == nil && (!continuingHistory || ($0.historyNextPage != nil && $0.historyCutoff != nil))
        }
        let isLongHistory = recent && recentDays > 30
        let tracksHistory = isLongHistory || continuingHistory
        var report = Report(), states: [String: State] = [:]
        var verified: [String: DLsiteCreatorVerification] = [:]
        var before = 0
        for row in rows {
            let events = try DLsiteCreatorUpdates.log(row); before += events.count
            let backfill = tracksHistory || recent || row.recentImportedAt == nil
            let cache = try row.verifiedWorks.map { try JSONDecoder().decode([String: DLsiteCreatorVerification].self, from: $0) } ?? [:]
            verified.merge(cache) { $0.checkedAt > $1.checkedAt ? $0 : $1 }
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            states[row.id] = State(row: row, known: try DLsiteCreatorUpdates.seen(row), boundary: Set(try (row.frontier ?? row.seen).map { try JSONDecoder().decode([String].self, from: $0) } ?? []), existing: Set(events.map(\.id)).union(row.dismissedEvents ?? []), missingCovers: Set(events.filter { $0.work.cover == nil }.map(\.id)),
                                  cutoff: (continuingHistory ? row.historyCutoff : nil) ?? (backfill ? (selectedStart ?? DLsiteWatchValues.recentCutoff(at: now, days: recent ? recentDays : 30)) : calendar.startOfDay(for: row.addedAt)),
                                  end: min(now, (continuingHistory ? row.historyEnd : selectedEnd) ?? now), recent: backfill)
        }
        var dates: [String: DLsiteCreatorBatchDetail] = [:]
        let maxPages = recent && recentDays <= 30 && !continuingHistory ? 5 : historyPageBatch
        let firstPages = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, continuingHistory ? ($0.historyNextPage ?? 1) : 1) })
        for offset in 0..<maxPages {
            try Task.checkCancellation()
            let queries = states.values.filter { !$0.done }.compactMap { state -> Query? in
                let page = (firstPages[state.row.id] ?? 1) + offset
                guard page <= DLsiteCreatorIndex.maximumPage else { return nil }
                return Query(id: state.row.id, kind: state.row.kind, name: state.row.name, sourceID: state.row.sourceID, page: page)
            }
            if queries.isEmpty { break }
            let pageByID = Dictionary(uniqueKeysWithValues: queries.map { ($0.id, $0.page) })
            let pageLabel = queries.count == 1 ? "第\(queries[0].page)页" : "本轮第\(offset + 1)批"
            progress("读取 \(queries.count) 位创作者 · " + pageLabel)
            report.lists += queries.count
            let replies = await parallel(queries) { query -> PageReply in
                do { return PageReply(id: query.id, value: .success(try await index.page(kind: query.kind, name: query.name, sourceID: query.sourceID, number: query.page))) }
                catch { return PageReply(id: query.id, value: .failure(error)) }
            }
            try Task.checkCancellation()
            var pages: [String: DLsiteCreatorIndex.Page] = [:]
            for reply in replies {
                guard var state = states[reply.id], let page = pageByID[reply.id] else { continue }
                switch reply.value {
                case .failure(let error): state.done = true; state.error = error.localizedDescription
                case .success(let value):
                    state.candidates.formUnion(value.codes)
                    if !state.recent && state.row.checkedAt == nil {
                        state.done = value.hasMore == false || page == 5
                    } else if !state.recent && !value.codes.isEmpty && value.codes.allSatisfy(state.boundary.contains) {
                        state.done = true
                        if !state.missingCovers.isDisjoint(with: value.codes) { pages[reply.id] = value }
                    } else { pages[reply.id] = value }
                }
                states[reply.id] = state
            }
            let missing = Set(pages.values.flatMap(\.codes)).subtracting(dates.keys).sorted()
            let chunks = stride(from: 0, to: missing.count, by: 30).map { Array(missing[$0..<min($0 + 30, missing.count)]) }
            report.batches += chunks.count
            if !chunks.isEmpty { progress("批量读取 \(missing.count) 部作品日期") }
            let batches = await parallel(chunks) { codes -> DetailReply in
                do { return DetailReply(codes: codes, value: .success(try await official.creatorBatch(codes))) }
                catch { return DetailReply(codes: codes, value: .failure(error)) }
            }
            try Task.checkCancellation()
            var failedCodes = Set<String>()
            for batch in batches {
                switch batch.value {
                case .success(let values): dates.merge(values) { _, new in new }
                case .failure: failedCodes.formUnion(batch.codes)
                }
            }
            for (id, value) in pages {
                guard var state = states[id], let page = pageByID[id] else { continue }
                let primaryCodes = value.primaryCodes ?? value.codes
                let orderedDates = primaryCodes.compactMap { DLsiteWatchValues.releaseDate(dates[$0]?.release) }
                for code in value.codes {
                    guard let releasedAt = DLsiteWatchValues.releaseDate(dates[code]?.release), !failedCodes.contains(code) else {
                        state.error = "部分作品日期未返回，本次读取未完成。"; state.done = true; continue
                    }
                    if releasedAt >= state.cutoff && releasedAt <= state.end && !(state.recent ? state.existing.contains(code) : state.known.contains(code)) {
                        state.selected.insert(code)
                    }
                }
                let sorted = zip(orderedDates, orderedDates.dropFirst()).allSatisfy { $0.0 >= $0.1 }
                // 只有完整、按发售倒序的日期页才可据截止日提前停止；不靠编号猜日期。
                if value.hasMore == false || (orderedDates.count == primaryCodes.count && sorted && orderedDates.last.map { $0 < state.cutoff } == true) { state.done = true }
                if !state.done && (offset == maxPages - 1 || page == DLsiteCreatorIndex.maximumPage) { state.done = true; state.limited = true }
                states[id] = state
            }
        }
        let selected = Set(states.values.flatMap { $0.selected })
        let needed = selected.filter { code in
            guard let value = verified[code] else { return true }
            return value.work.release != dates[code]?.release || now.timeIntervalSince(value.checkedAt) > 86400
        }.sorted()
        report.details = needed.count
        if !needed.isEmpty { progress("核验 \(needed.count) 部近期新候选（最多3个并发）") }
        let works = await parallel(needed) { code -> WorkReply in
            do { return WorkReply(code: code, value: .success(try await official.fetchCreatorWork(code))) }
            catch { return WorkReply(code: code, value: .failure(error)) }
        }
        try Task.checkCancellation()
        var failures: [String: String] = [:]
        for reply in works {
            switch reply.value {
            case .success(var work):
                if work.cover == nil { work.cover = dates[reply.code]?.work_image }
                verified[reply.code] = .init(work: work, checkedAt: now)
            case .failure(let error): failures[reply.code] = error.localizedDescription
            }
        }
        for row in rows {
            try Task.checkCancellation()
            guard var state = states[row.id] else { continue }
            for code in state.selected.sorted() {
                if let failure = failures[code] { state.error = failure; continue }
                guard let value = verified[code] else { state.error = "候选未完成核验，可稍后重试。"; continue }
                if let release = DLsiteWatchValues.releaseDate(value.work.release), release > state.end { continue }
                do { try DLsiteCreatorUpdates.record(value.work, for: row, at: now, recentSince: state.recent ? state.cutoff : nil) }
                catch { state.error = error.localizedDescription }
            }
            var log = try DLsiteCreatorUpdates.log(row), changedCover = false
            for position in log.indices where log[position].work.cover == nil {
                let event = log[position]
                if let cover = dates[event.id]?.work_image {
                    var work = event.work; work.cover = cover
                    log[position] = .init(work: work, detectedAt: event.detectedAt, read: event.read, favorite: event.favorite, readAt: event.readAt, recent: event.recent)
                    changedCover = true
                }
            }
            if changedCover { row.events = try JSONEncoder().encode(log) }
            let cache = state.candidates.compactMap { code in verified[code].map { (code, $0) } }.sorted { $0.1.checkedAt > $1.1.checkedAt }.prefix(300)
            if !continuingHistory {
                row.verifiedWorks = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: cache))
            }
            if tracksHistory && state.error == nil {
                let next = (firstPages[row.id] ?? 1) + maxPages
                row.historyNextPage = state.limited && next <= DLsiteCreatorIndex.maximumPage ? next : nil
                row.historyCutoff = row.historyNextPage == nil ? nil : state.cutoff
                row.historyEnd = row.historyNextPage == nil ? nil : state.end
            }
            if state.limited { report.limited += 1 }
            if let error = state.error { row.lastError = error; report.failed += 1 }
            else if state.limited {
                row.lastError = tracksHistory && row.historyNextPage == nil
                    ? "已达到历史回读总上限，成功记录已保留。"
                    : "已达到本次页数上限，成功记录已保留，检查尚未完成。"
            }
            else {
                if state.recent { row.recentImportedAt = now }
                if !continuingHistory && (!state.recent || row.checkedAt == nil) { row.frontier = try JSONEncoder().encode(state.candidates.sorted()) }
                if !state.recent && row.checkedAt == nil { try DLsiteCreatorUpdates.establish(state.candidates.sorted(), for: row, at: now) }
                if !continuingHistory { row.checkedAt = now }
                row.lastError = nil
            }
            try save()
        }
        report.added = try rows.reduce(0) { try $0 + DLsiteCreatorUpdates.log($1).count } - before
        return report
    }

    nonisolated private static func parallel<Input: Sendable, Output: Sendable>(_ inputs: [Input], operation: @escaping @Sendable (Input) async -> Output) async -> [Output] {
        await withTaskGroup(of: Output.self) { group in
            var next = 0, output: [Output] = []
            for _ in 0..<min(3, inputs.count) { let item = inputs[next]; next += 1; group.addTask { await operation(item) } }
            while let value = await group.next() {
                output.append(value)
                if !Task.isCancelled && next < inputs.count { let item = inputs[next]; next += 1; group.addTask { await operation(item) } }
            }
            return output
        }
    }
}
