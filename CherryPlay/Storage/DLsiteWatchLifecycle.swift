import Foundation
import SwiftData

struct DLsiteWatchRemoval: Identifiable {
    let id = UUID()
    let codes: Set<String>
    var folderID: UUID?
    let title: String
}

@MainActor enum DLsiteWatchLifecycle {
    /// 仅清理独立关注图片；已有作品图采用不同owner，不触碰媒体或作品档案。
    private static func cleanup(_ covers: [ArchivedWorkImage], context: ModelContext) {
        for cover in covers {
            let owner = cover.owner, name = cover.filename
            let stillUsed = (try? context.fetchCount(FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { $0.coverOwner == owner && $0.coverFilename == name }))) ?? 1
            if stillUsed == 0, let url = try? cover.url() { try? FileManager.default.removeItem(at: url) }
        }
    }
    static func remove(_ removal: DLsiteWatchRemoval, context: ModelContext) throws {
        let codes = Array(removal.codes)
        let rows = try context.fetch(FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { codes.contains($0.code) }))
        var folder: DLsiteWatchFolder?
        if let selected = removal.folderID {
            var query = FetchDescriptor<DLsiteWatchFolder>(predicate: #Predicate { $0.id == selected }); query.fetchLimit = 1
            guard let found = try context.fetch(query).first else { throw DLsiteWatchEditing.Invalid(reason: "文件夹已变化，请重新确认。") }
            let members = try context.fetch(FetchDescriptor<DLsiteWatchRecord>()).filter { $0.assignedFolders.contains(found.name) }
            guard Set(members.map(\.code)) == removal.codes else { throw DLsiteWatchEditing.Invalid(reason: "文件夹内容已变化，请重新确认。") }
            folder = found
        }
        let covers = rows.compactMap { row in row.coverOwner.flatMap { owner in row.coverFilename.map { ArchivedWorkImage(owner: owner, filename: $0) } } }
        do {
            for row in rows { context.delete(row) }
            if let folder { context.delete(folder) }
            try context.save()
            cleanup(covers, context: context); DLsiteWatchEditing.notifyChanged()
        } catch { context.rollback(); throw error }
    }
    /// 已购建档和移出关注在同一事务保存；失败保留关注，不生成半成品档案。
    static func purchase(code: String, title: String, date: Date, amountText: String, context: ModelContext) async throws -> UUID {
        let amount: Decimal?
        do { amount = try DLsiteWatchBudgetValues.amount(amountText) }
        catch { throw DLsiteWatchEditing.Invalid(reason: "购入金额请填非负数字，最多两位小数；未填写时留空。") }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw WorkTitleError.empty }
        let selected = code
        var request = FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { $0.code == selected }); request.fetchLimit = 1
        guard let record = try context.fetch(request).first else { throw DLsiteWatchEditing.Invalid(reason: "这部作品已不在关注清单中。") }
        let identity = WorkSalesIdentity(platform: WorkSalesIdentity.dlsite, code: code)
        guard try WorkSalesIdentityStore.candidates(for: identity, in: context).isEmpty else {
            throw DLsiteWatchEditing.Invalid(reason: "这个编号已有作品档案。请在已有档案补充购入资料，完成后使用「直接删除」移出关注，避免重复建档。")
        }
        let work = Work(customTitle: title)
        work.officialTitle = record.title; work.salesPlatform = WorkSalesIdentity.dlsite
        work.trackRecordsVersion = 1
        var archive = WorkMetadataArchive(WorkOverview())
        archive.fields = ["车牌": code, "销售平台": "DLsite", "标题": record.title, "声优": record.creators]
        archive.fields["社团"] = record.circle
        archive.fields["资料来源"] = record.productURL
        archive.fields[DLsiteMetadataDraft.officialPriceField] = record.originalPrice.map(String.init)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = .current; formatter.dateFormat = "yyyy-MM-dd"
        archive.userFields = ["购入时间": formatter.string(from: date)]
        archive.userFields?["购入价"] = amount.map { NSDecimalNumber(decimal: $0).stringValue }
        let oldCover = record.coverOwner.flatMap { owner in record.coverFilename.map { ArchivedWorkImage(owner: owner, filename: $0) } }
        let source = oldCover.flatMap { try? $0.url() } ?? BuiltinCatCover.randomURL
        var copied: ArchivedWorkImage?
        var saved = false
        defer { if !saved, let url = try? copied?.url() { try? FileManager.default.removeItem(at: url) } }
        if let source {
            let owner = work.id
            let worker = Task.detached { try ArchiveAssets.storeWorkImage(owner: owner, source: source) }
            copied = try? await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        }
        if copied == nil, !Task.isCancelled, let fallback = BuiltinCatCover.randomURL, fallback != source {
            let owner = work.id
            let worker = Task.detached { try ArchiveAssets.storeWorkImage(owner: owner, source: fallback) }
            copied = try? await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        }
        try Task.checkCancellation()
        guard !record.isDeleted else { throw DLsiteWatchEditing.Invalid(reason: "关注记录已变化，请重新打开。") }
        archive.coverImage = copied
        work.overviewArchive = try archive.encoded()
        do {
            context.insert(work); context.delete(record)
            try context.save(); saved = true
            cleanup(oldCover.map { [$0] } ?? [], context: context)
            DLsiteWatchEditing.notifyChanged()
            return work.id
        } catch { context.rollback(); throw error }
    }
}
