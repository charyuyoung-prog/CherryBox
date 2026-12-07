import CryptoKit
import Foundation
import SwiftData

/// 全局目录选择沿用下载页的最近一层选择规则；只传值到后台。
nonisolated struct OpenListImportScope: Sendable {
    struct Rule: Sendable { let folder: [String]; let selected: Bool }
    let rules: [Rule]
    var roots: [[String]] {
        let selected = rules.filter(\.selected).map(\.folder)
        return selected.filter { folder in !selected.contains { $0 != folder && folder.starts(with: $0) } }
            .sorted { $0.joined(separator: "/") < $1.joined(separator: "/") }
    }
    func includes(_ folder: [String]) -> Bool {
        rules.filter { folder.starts(with: $0.folder) }.max { $0.folder.count < $1.folder.count }?.selected ?? false
    }
}

nonisolated struct OpenListImportIndex: Sendable {
    struct Record: Sendable {
        let id: UUID
        let title: String
        let source: OpenListSource?
        let identity: WorkSalesIdentity?
    }
    enum Match: Equatable, Sendable { case existing(UUID), new, ambiguous }
    let records: [UUID: Record]
    private(set) var importedZIPKeys: Set<String> = []
    private let sources: [OpenListSource: [UUID]]
    private let identities: [WorkSalesIdentity: [UUID]]
    init(_ records: [Record]) {
        self.records = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        sources = Dictionary(grouping: records.filter { $0.source != nil }, by: { $0.source! }).mapValues { $0.map(\.id) }
        identities = Dictionary(grouping: records.filter { $0.identity != nil }, by: { $0.identity! }).mapValues { $0.map(\.id) }
    }
    private struct Stored: Sendable {
        let id: UUID
        let title: String
        let archive: Data?
        let source: Data?
        let platform: String?
    }
    @MainActor static func snapshot(_ works: [Work]) async throws -> Self {
        let stored = works.filter { !$0.isDeleted && $0.trashedAt == nil }.map {
            Stored(id: $0.id, title: $0.customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? $0.officialTitle : $0.customTitle,
                   archive: $0.overviewArchive, source: $0.openListSource, platform: $0.salesPlatform)
        }
        let job = Task.detached(priority: .userInitiated) {
            var records: [Record] = []
            for (i, item) in stored.enumerated() {
                if i % 64 == 0 { try Task.checkCancellation() }
                let identity = WorkSalesIdentity.archivedFields(item.archive).flatMap { WorkSalesIdentity.resolve(fields: $0, platform: item.platform) }
                let title = item.title.isEmpty ? WorkMetadataArchive.read(item.archive)?.importFallbackTitle ?? "" : item.title
                records.append(Record(id: item.id, title: title, source: OpenListSource.read(item.source), identity: identity))
            }
            var index = Self(records)
            index.importedZIPKeys = Set(stored.compactMap {
                WorkSalesIdentity.archivedFields($0.archive)?["OpenList 压缩包来源"]
            })
            return index
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    func hasCode(_ identity: WorkSalesIdentity?) -> Bool {
        identity.map { identities[$0]?.isEmpty == false } ?? false
    }

    func hasSource(_ source: OpenListSource) -> Bool { sources[source]?.isEmpty == false }

    func match(source: OpenListSource, identity: WorkSalesIdentity?) -> Match {
        if let exact = sources[source], !exact.isEmpty {
            guard exact.count == 1, let id = exact.first else { return .ambiguous }
            if let identity, let previous = records[id]?.identity, identity != previous { return .ambiguous }
            return .existing(id)
        }
        guard let identity, let matches = identities[identity], !matches.isEmpty else { return .new }
        return matches.count == 1 ? .existing(matches[0]) : .ambiguous
    }
}

nonisolated struct OpenListImportPlan: Identifiable, Sendable {
    var id: String { zip?.id ?? source.folder.joined(separator: "/") }
    let source: OpenListSource
    let files: [OpenListEntry]
    var metadata: OpenListImportMetadata
    let match: OpenListImportIndex.Match
    var duplicateFolder = false
    var matchingCode = false
    var zip: OpenListEntry? = nil
    var title: String { metadata.overview.fields["标题"] ?? zip?.name ?? source.folder.last ?? "在线作品" }
}

nonisolated enum OpenListImportCatalog {
    static func zipKey(_ entry: OpenListEntry, connection: OpenListConnection) throws -> String {
        let source = try OpenListSource(connection: connection, folder: entry.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return SHA256.hash(data: try encoder.encode(source)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isZIP(_ entry: OpenListEntry) -> Bool {
        !entry.isDirectory && (entry.name as NSString).pathExtension.lowercased() == "zip"
    }

    // DLsite 解包后常按本篇与翻译分层；这类目录名描述的是版本，不是作品标题。
    private static func hasOriginalAndTranslation(_ directories: [OpenListEntry]) -> Bool {
        let names = directories.map { $0.name.lowercased() }
        let translations = ["翻译", "译版", "汉化", "翻譯", "翻訳", "translation", "translated"]
        let originals = ["作品", "本篇", "正篇", "原版", "原作", "オリジナル", "original"]
        return names.contains { name in translations.contains { name.contains($0) } }
            && names.contains { name in originals.contains { name.contains($0) } }
    }

    /// 找到明确作品边界后停止向下发现；音轨细目由每部作品独立扫描，最多4个列目录请求。
    static func discover(client: OpenListClient, root: [String], issue: (@Sendable (String, String) async -> Void)? = nil) async throws -> [(folder: [String], entries: [OpenListEntry]?, direct: Bool)] {
        var pending = [root]; var cursor = 0; var visited = 0
        var result: [(folder: [String], entries: [OpenListEntry]?, direct: Bool)] = []
        while cursor < pending.count {
            try Task.checkCancellation()
            let end = min(cursor + 4, pending.count)
            let batch = Array(pending[cursor..<end]); cursor = end
            let listings = try await withThrowingTaskGroup(of: ([String], [OpenListEntry]?).self) { group in
                for path in batch {
                    group.addTask {
                        if let name = path.last, ZIPImportPreview.filenameCodes(name).count == 1 { return (path, nil) }
                        do { return (path, try await client.list(path: path)) }
                        catch {
                            try Task.checkCancellation()
                            if error is CancellationError { throw error }
                            guard let issue else { throw error }
                            await issue(path.joined(separator: "/"), error.localizedDescription)
                            return (path, [])
                        }
                    }
                }
                var values: [([String], [OpenListEntry]?)] = []
                for try await value in group { values.append(value) }
                return values
            }
            for (path, listing) in listings {
                visited += 1
                guard visited <= 20000 else { throw OpenListError.responseTooLarge }
                guard let listing else {
                    result.append((path, nil, false))
                    guard result.count <= 500 else { throw OpenListError.responseTooLarge }
                    continue
                }
                let entries = listing.filter { !$0.name.hasPrefix(".") && $0.name != "__MACOSX" }
                let hasMetadata = entries.contains { !$0.isDirectory && WorkPresentation.isMetadataDocument(URL(fileURLWithPath: $0.name)) }
                let hasAudio = entries.contains { !$0.isDirectory && WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
                let directories = entries.filter(\.isDirectory)
                if hasMetadata { result.append((path, entries, false)) }
                else {
                    let mediaFolders = !directories.isEmpty && directories.allSatisfy { PendingWorkScan.isMediaFolder($0.name) }
                    if mediaFolders && path != root { result.append((path, entries, false)) }
                    else {
                        if path != root, !hasAudio, hasOriginalAndTranslation(directories) {
                            do {
                                let files = try await OpenListAssociation.contents(client: client, folder: path, rootEntries: entries)
                                let codes = Set(files.flatMap { $0.path.dropFirst(path.count).dropLast().flatMap(ZIPImportPreview.filenameCodes) })
                                let documents = files.filter { WorkPresentation.isMetadataDocument(URL(fileURLWithPath: $0.name)) }
                                let hasAudio = files.contains { WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
                                if hasAudio, codes.count <= 1, documents.isEmpty {
                                    result.append((path, files, false))
                                    guard result.count <= 500 else { throw OpenListError.responseTooLarge }
                                    continue
                                }
                            } catch {
                                try Task.checkCancellation()
                                // 单个分支不可读时继续逐个发现，让可读取的同级分支仍能建档。
                            }
                        }
                        let direct = entries.filter { !$0.isDirectory }
                        if hasAudio || direct.contains(where: isZIP) {
                            result.append((path, direct, true))
                        }
                        guard path.count - root.count < 16 || directories.isEmpty else { throw OpenListError.responseTooLarge }
                        pending += directories.map(\.path)
                    }
                }
                guard result.count <= 500 else { throw OpenListError.responseTooLarge }
            }
        }
        return result.sorted { $0.folder.joined(separator: "/").localizedStandardCompare($1.folder.joined(separator: "/")) == .orderedAscending }
    }

    static func plans(client: OpenListClient, root: [String], index: OpenListImportIndex,
                      issue: (@Sendable (String, String) async -> Void)? = nil,
                      scope: OpenListImportScope? = nil,
                      progress: @escaping @Sendable (String) async -> Void) async throws -> [OpenListImportPlan] {
        await progress("正在查找作品目录…")
        var folders: [(folder: [String], entries: [OpenListEntry]?, direct: Bool)] = []
        for selectedRoot in scope?.roots ?? [root] {
            try Task.checkCancellation()
            let discovered = try await discover(client: client, root: selectedRoot, issue: issue)
            folders += discovered.filter { scope?.includes($0.folder) ?? true }
            guard folders.count <= 500 else { throw OpenListError.responseTooLarge }
        }
        guard !folders.isEmpty else { throw OpenListImportError.noCandidates }
        var plans: [OpenListImportPlan] = []
        var metadataBytes: Int64 = 0
        var seenZIPs: Set<String> = []
        do {
            for (offset, candidate) in folders.enumerated() {
                try Task.checkCancellation()
                await progress("正在核对作品 \(offset + 1)/\(folders.count)")
                do {
                    let source = try OpenListSource(connection: client.connection, folder: candidate.folder)
                    let files = try await OpenListAssociation.contents(client: client, folder: candidate.folder, rootEntries: candidate.entries)
                    let archives = files.filter(isZIP)
                    for archive in archives {
                        let parent = Array(archive.path.dropLast())
                        guard scope?.includes(parent) ?? true else { continue }
                        let key = try zipKey(archive, connection: client.connection)
                        guard !index.importedZIPKeys.contains(key), seenZIPs.insert(key).inserted else { continue }
                        guard plans.count < 500 else { throw OpenListError.responseTooLarge }
                        let zipSource = try OpenListSource(connection: client.connection, folder: parent)
                        let name = (archive.name as NSString).deletingPathExtension
                        let overview = try ZIPImportPreview.resolved(WorkOverview(), sourceName: name)
                        var metadata = try await OpenListImportMetadata.read(client: client, source: zipSource, files: [])
                        metadata.overview = overview
                        plans.append(OpenListImportPlan(source: zipSource, files: [], metadata: metadata, match: .new, matchingCode: index.hasCode(metadata.identity), zip: archive))
                    }
                    guard files.contains(where: { WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }) else {
                        if !archives.isEmpty { continue }
                        throw PendingImportError.noAudio
                    }
                    metadataBytes += files.filter { WorkPresentation.isMetadataDocument(URL(fileURLWithPath: $0.name)) }.map(\.size).max() ?? 0
                    guard metadataBytes <= 128 * 1024 * 1024 else { throw OpenListError.responseTooLarge }
                    guard !index.hasSource(source) else { continue }
                    var metadata = try await OpenListImportMetadata.read(client: client, source: source, files: files)
                    metadata.overview.directMediaOnly = candidate.direct
                    plans.append(OpenListImportPlan(source: source, files: files, metadata: metadata, match: .new,
                                                    matchingCode: index.hasCode(metadata.identity)))
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    guard let issue else { throw error }
                    await issue(candidate.folder.joined(separator: "/"), error.localizedDescription)
                }
            }
            guard !plans.isEmpty else { throw OpenListImportError.noCandidates }
            let identities = Dictionary(grouping: plans.compactMap { plan in plan.metadata.identity.map { ($0, plan.id) } }, by: { $0.0 })
            for i in plans.indices {
                if let identity = plans[i].metadata.identity { plans[i].duplicateFolder = (identities[identity]?.count ?? 0) > 1 }
            }
            return plans
        } catch { plans.forEach { $0.metadata.cleanup() }; throw error }
    }
}
