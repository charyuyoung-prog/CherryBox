import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class ImportCoordinator {
    private(set) var isBatchImporting = false
    private(set) var batchIndex = 0
    private(set) var batchTotal = 0
    private(set) var batchResults: [String] = []
    private var batchCancelled = false
    func dismissBatchResults() { batchResults = [] }
    func importArchives(_ urls: [URL], context: ModelContext, archiveOnly: Bool) async -> Work? {
        guard !isBatchImporting, !isImporting, urls.count <= 100 else { error = "每批最多选择 100 个压缩包。"; return nil }
        isBatchImporting = true; batchCancelled = false; batchResults = []; batchTotal = urls.count
        defer { isBatchImporting = false }
        var last: Work?
        for (index, url) in urls.enumerated() {
            if batchCancelled || Task.isCancelled { break }
            batchIndex = index + 1
            let work = await importZIP(url, context: context, archiveOnly: archiveOnly, automaticNew: true)
            if let work { last = work; batchResults.append(url.lastPathComponent + " · 完成") }
            else { batchResults.append(url.lastPathComponent + " · " + (error ?? (batchCancelled ? "已取消" : "已跳过"))) }
            error = nil
        }
        if batchResults.count < urls.count { batchResults.append("剩余 \(urls.count - batchResults.count) 个未处理；此前成功的作品保留。") }
        return last
    }
    private(set) var isImporting = false
    private(set) var isImportingMetadata = false
    private(set) var message = ""
    private(set) var progress = 0.0
    var error: String?
    var metadataSummary: ImportMetadataSummary?
    private(set) var metadataNotice: String?
    private(set) var preview: ZIPImportPreview?
    private(set) var candidates: [Work] = []
    private var previewTask: Task<ZIPImportPreview, Error>?
    private var decision: CheckedContinuation<UUID?, Never>?
    private var cancelled = false
    private var createsNew = false
    private var savesArchiveOnly = false
    private var importsIntoExisting = false

    func chooseExisting(_ id: UUID, importMedia: Bool = false) { importsIntoExisting = importMedia; decide(id, new: false) }
    func chooseNew(archiveOnly: Bool = false) { savesArchiveOnly = savesArchiveOnly || archiveOnly; decide(nil, new: true) }
    private func decide(_ id: UUID?, new: Bool) {
        guard let decision else { return }
        createsNew = new
        self.decision = nil
        decision.resume(returning: id)
    }
    private var task: Task<ImportedFiles, Error>?
    private var recordTask: Task<WorkPresentation, Error>?
    private var coverTask: Task<WorkCoverArchiveStore.Prepared, Error>?
    private var metadataTask: Task<(WorkOverview, PreparedWorkArtwork?), Error>?

    func cancel() {
        cancelled = true
        if isBatchImporting { batchCancelled = true }
        previewTask?.cancel(); task?.cancel(); recordTask?.cancel(); coverTask?.cancel(); metadataTask?.cancel()
        decide(nil, new: false)
    }

    func importMetadata(_ url: URL, context: ModelContext) async -> Work? {
        guard !isImporting, !isBatchImporting else { return nil }
        isImporting = true; isImportingMetadata = true
        cancelled = false; createsNew = false; error = nil
        message = "正在读取作品信息"; progress = 0
        defer {
            isImporting = false; isImportingMetadata = false; previewTask = nil
            preview = nil; candidates = []
        }
        do {
            let reader = Task.detached(priority: .utility) { try WorkMetadataFileImport.read(url) }
            previewTask = reader
            let inspected = try await reader.value
            guard !cancelled, !Task.isCancelled else { return nil }
            if let identity = inspected.identity { candidates = try WorkSalesIdentityStore.candidates(for: identity, in: context) }
            let allowsSeparate = !candidates.isEmpty
            preview = inspected
            let selected = await withCheckedContinuation { decision = $0 }
            guard !cancelled, !Task.isCancelled else { return nil }
            if let selected {
                guard let work = candidates.first(where: { $0.id == selected }), !work.isDeleted,
                      work.trashedAt == nil, WorkSalesIdentityStore.identity(for: work) == inspected.identity else { throw ZIPImportPreviewError.changed }
                return work
            }
            guard createsNew else { return nil }
            preview = nil; message = "正在保存作品档案"
            let verifier = Task.detached(priority: .utility) { try WorkMetadataFileImport.read(url) }
            previewTask = verifier
            let current = try await verifier.value
            guard !cancelled, !Task.isCancelled else { return nil }
            guard try WorkMetadataArchive(current.overview).encoded() == WorkMetadataArchive(inspected.overview).encoded() else { throw ZIPImportPreviewError.changed }
            return try PendingWorkImport.saveArchive(current.overview, context: context, allowDuplicate: allowsSeparate)
        } catch is CancellationError { return nil }
        catch { self.error = "未能从「\(url.lastPathComponent)」建立作品档案。\n" + error.localizedDescription; return nil }
    }

    private func enrichZIP(_ overview: WorkOverview, code: String?) async throws -> (WorkOverview, PreparedWorkArtwork?) {
        guard let code else { return (overview, nil) }
        message = "正在采集 DLsite 作品资料"
        let fetch = Task { try await DLsiteMetadataClient.enrichImport(overview, code: code, summary: metadataSummary) }
        metadataTask = fetch
        defer { metadataTask = nil }
        let result = try await withTaskCancellationHandler { try await fetch.value } onCancel: { fetch.cancel() }
        if cancelled || Task.isCancelled {
            WorkArtworkUpdateStore.discard(result.1)
            throw CancellationError()
        }
        if result.0.fields["资料来源"] == nil {
            metadataNotice = "识别到 \(code)，但 DLsite 资料采集失败。作品已按本地资料建档。"
        } else if result.1 == nil {
            metadataNotice = "已采集 DLsite 文字资料，封面未能取得。"
        }
        return result
    }

    // 扫描入口已完成来源与重复编号确认，可直接走同一套解包、采集和存档流程。
    func importScannedZIP(_ url: URL, context: ModelContext, archiveOnly: Bool = false, allowDuplicate: Bool = false,
                          scanPath: String? = nil, remoteZIPKey: String? = nil) async throws -> Work {
        let work = await importZIP(url, context: context, archiveOnly: archiveOnly, automaticNew: true,
                                   scanPath: scanPath, remoteZIPKey: remoteZIPKey, confirmedDuplicate: allowDuplicate,
                                   scanned: true)
        if let work { return work }
        try Task.checkCancellation()
        throw PendingImportError.zip(error ?? "未能导入 ZIP，请重新扫描。")
    }

    func importZIP(_ url: URL, context: ModelContext, archiveOnly: Bool = false, automaticNew: Bool = false,
                   scanPath: String? = nil, remoteZIPKey: String? = nil, confirmedDuplicate: Bool = false,
                   scanned: Bool = false) async -> Work? {
        guard !isImporting else { return nil }
        isImporting = true
        cancelled = false; createsNew = false; importsIntoExisting = false; error = nil; metadataNotice = nil
        savesArchiveOnly = archiveOnly
        progress = 0
        message = "正在准备导入"
        defer {
            isImporting = false; task = nil; recordTask = nil; previewTask = nil; coverTask = nil
            preview = nil; candidates = []
        }
        let reader = Task.detached(priority: .utility) { try ZIPImportPreview.read(url) }
        previewTask = reader
        let inspected: ZIPImportPreview
        var existing: Work?
        var expectedArchive: Data?
        var allowsDuplicateNew = false
        do {
            inspected = try await withTaskCancellationHandler { try await reader.value } onCancel: { reader.cancel() }
            guard !cancelled, !Task.isCancelled else { return nil }
            if let identity = inspected.identity {
                candidates = try WorkSalesIdentityStore.candidates(for: identity, in: context)
            }
            allowsDuplicateNew = scanned ? confirmedDuplicate : !candidates.isEmpty
            let selected: UUID?
            if scanned {
                guard candidates.isEmpty || confirmedDuplicate else { throw ZIPImportPreviewError.changed }
                guard archiveOnly || inspected.audioFileCount > 0 else { throw ZIPImportPreviewError.noPlayableAudio }
                createsNew = true; selected = nil
            } else if automaticNew && candidates.isEmpty && (archiveOnly || inspected.audioFileCount > 0) { createsNew = true; selected = nil }
            else {
                preview = inspected
                selected = await withCheckedContinuation { decision = $0 }
            }
            guard !cancelled else { return nil }
            if let selected {
                guard let work = candidates.first(where: { $0.id == selected }), !work.isDeleted,
                      work.trashedAt == nil, WorkSalesIdentityStore.identity(for: work) == inspected.identity else {
                    throw ZIPImportPreviewError.changed
                }
                if !importsIntoExisting { return work }
                guard !archiveOnly, WorkZIPArchiveStore.isEmpty(work) else { throw PendingImportError.notEmpty }
                existing = work; expectedArchive = work.overviewArchive
            }
            guard createsNew || existing != nil else { return nil }
            preview = nil; candidates = []
            if savesArchiveOnly {
                let (enriched, cover) = try await enrichZIP(inspected.overview, code: inspected.automaticMetadataCode)
                var overview = enriched
                defer { WorkArtworkUpdateStore.discard(cover) }
                overview.cover = cover?.file ?? overview.cover
                overview.fields["OpenList 压缩包来源"] = remoteZIPKey
                try Self.validateZIPSource(scanPath: scanPath, remoteZIPKey: remoteZIPKey, context: context)
                return try PendingWorkImport.saveArchive(overview, context: context, allowDuplicate: allowsDuplicateNew, libraryScanPath: scanPath)
            }
        } catch is CancellationError { return nil }
        catch { self.error = error.localizedDescription; return nil }
        let worker = Task.detached(priority: .userInitiated) { [self] in
            try ZIPImporter.run(source: url) { message, progress in
                Task { @MainActor in
                    self.message = message
                    self.progress = progress
                }
            }
        }
        task = worker
        do {
            let imported = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            var inserted: Work?
            var preparedCover: WorkCoverArchiveStore.Prepared?
            do {
                if cancelled || Task.isCancelled { throw CancellationError() }
                // 作品与音轨在同一次保存中落库，导入成功时便已有稳定记录。
                message = "正在保存音轨记录"
                let scanner = Task { try await TrackStore.scan(relativePath: imported.mediaDirectory) }
                recordTask = scanner
                var presentation = try await withTaskCancellationHandler { try await scanner.value } onCancel: { scanner.cancel() }
                if scanner.isCancelled || cancelled { throw CancellationError() }
                presentation.overview = try inspected.validatedOverview(presentation.overview)
                presentation.groups = presentation.groups.compactMap { group in
                    var copy = group
                    copy.tracks = copy.tracks.filter { $0.duration.map { $0.isFinite && $0 > 0 } == true }
                    return copy.tracks.isEmpty ? nil : copy
                }
                guard presentation.trackCount > 0 else { throw ZIPImportPreviewError.noPlayableAudio }
                let (overview, fetchedCover) = try await enrichZIP(presentation.overview,
                    code: existing == nil ? inspected.automaticMetadataCode : nil)
                defer { WorkArtworkUpdateStore.discard(fetchedCover) }
                presentation.overview = overview
                presentation.overview.fields["OpenList 压缩包来源"] = remoteZIPKey
                let title = (presentation.overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let work = existing ?? Work(customTitle: "")
                let input = try existing.map { try WorkZIPArchiveStore.archive(presentation, for: $0, expectedArchive: expectedArchive) }
                    ?? WorkMetadataArchive(presentation.overview)
                let owner = work.id, directory = imported.mediaDirectory, fallback = presentation.overview.cover
                let usesBuiltinFallback = existing == nil
                let copier = Task.detached(priority: .utility) {
                    try WorkCoverArchiveStore.prepareImport(owner: owner, directory: directory, archive: input,
                                                            fallback: fallback, usesBuiltinFallback: usesBuiltinFallback, preferredCover: fetchedCover?.file)
                }
                coverTask = copier
                preparedCover = try await withTaskCancellationHandler { try await copier.value } onCancel: { copier.cancel() }
                try Task.checkCancellation()
                guard !cancelled else { throw CancellationError() }
                guard let preparedCover, !preparedCover.unavailable else { throw ZIPImportPreviewError.changed }
                if let existing, let identity = inspected.identity {
                    try WorkZIPArchiveStore.attach(presentation, imported: imported, to: existing,
                        expectedArchive: expectedArchive, identity: identity, preparedArchive: preparedCover.archive, in: context)
                    return existing
                }
                if !allowsDuplicateNew, let identity = inspected.identity,
                   !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty { throw ZIPImportPreviewError.changed }
                presentation.overview = preparedCover.archive.applying(to: presentation.overview,
                    mediaRoot: try WorkFiles.url(for: imported.mediaDirectory))
                try Self.validateZIPSource(scanPath: scanPath, remoteZIPKey: remoteZIPKey, context: context)
                work.libraryScanPath = scanPath
                work.mediaDirectory = imported.mediaDirectory
                work.fileCount = imported.fileCount; work.audioCount = presentation.trackCount
                // 原文标题才写入官方字段，临时名称随文字档案独立保存。
                work.officialTitle = title
                work.salesPlatform = WorkSalesIdentity.resolve(fields: presentation.overview.fields, platform: nil)?.platform
                context.insert(work); inserted = work
                try TrackStore.saveRecords(from: presentation, for: work, context: context)
                return work
            } catch {
                preparedCover?.discard()
                if let inserted { context.delete(inserted) }
                // 仅清除此任务新建的 UUID 媒体目录。
                let storagePath = imported.mediaDirectory.split(separator: "/").prefix(2).joined(separator: "/")
                if let directory = try? WorkFiles.url(for: storagePath) {
                    try? FileManager.default.removeItem(at: directory)
                }
                throw error
            }
        } catch is CancellationError {
            return nil
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    private static func validateZIPSource(scanPath: String?, remoteZIPKey: String?, context: ModelContext) throws {
        guard scanPath != nil || remoteZIPKey != nil else { return }
        if let scanPath { try WorkFolderAssociation.checkOwnership(paths: [scanPath], context: context) }
        if let remoteZIPKey {
            let works = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil }))
            guard !works.contains(where: {
                WorkSalesIdentity.archivedFields($0.overviewArchive)?["OpenList 压缩包来源"] == remoteZIPKey
            }) else { throw ZIPImportPreviewError.changed }
        }
    }

}
