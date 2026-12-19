import Foundation
import SwiftData

struct DLsiteWatchTagDraft: Identifiable {
    var id: UUID
    var name: String
}

@MainActor enum DLsiteWatchEditing {
    struct Invalid: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    static var revision: Int { UserDefaults.standard.integer(forKey: "dlsiteWatch.editRevision") }
    static func notifyChanged() { changed() }
    private static func changed() { UserDefaults.standard.set(revision &+ 1, forKey: "dlsiteWatch.editRevision") }

    static func target(_ text: String) throws -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let amount = Int(value), amount <= 1_000_000_000 else {
            throw Invalid(reason: "请输入非负整数日元金额；留空可取消心理价位。")
        }
        return amount
    }
    static func savePreferences(code: String, targetText: String, tagIDs: Set<UUID>, targetKind: DLsiteWatchGoalKind = .price, context: ModelContext) throws {
        let amount: Int?
        if targetKind == .price { amount = try target(targetText) }
        else {
            let text = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { amount = nil }
            else {
                guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(text), (0...100).contains(value) else {
                    throw Invalid(reason: "请输入0–100的整数折扣（% OFF）；留空可取消目标。")
                }
                amount = value
            }
        }
        let targetPrice = targetKind == .price ? amount : nil
        let targetDiscount = targetKind == .discount ? amount : nil
        let selectedCode = code
        var query = FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { $0.code == selectedCode }); query.fetchLimit = 1
        guard let record = try context.fetch(query).first else { throw Invalid(reason: "关注记录已不存在。") }
        let tags = try context.fetch(FetchDescriptor<DLsiteWatchTag>())
        guard tagIDs.isSubset(of: Set(tags.map(\.id))) else { throw Invalid(reason: "标签已变化，请重新打开整理页面。") }
        do {
            if record.targetPrice != targetPrice || record.targetDiscount != targetDiscount {
                record.targetPrice = targetPrice; record.targetDiscount = targetDiscount; record.targetWasReached = false; record.targetReachedAt = nil
            }
            record.activityTags = tags.filter { tagIDs.contains($0.id) }.map(\.name).sorted()
            try context.save(); changed()
        } catch { context.rollback(); throw error }
    }
    static func saveTags(_ drafts: [DLsiteWatchTagDraft], context: ModelContext) throws {
        var names = Set<String>(), ids = Set<UUID>()
        for draft in drafts {
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 40, name == draft.name,
                  names.insert(name.folding(options: [.caseInsensitive], locale: .current)).inserted,
                  ids.insert(draft.id).inserted else { throw Invalid(reason: "标签名称需为 1–40 个字，且不能重复。") }
        }
        let old = try context.fetch(FetchDescriptor<DLsiteWatchTag>())
        let records = try context.fetch(FetchDescriptor<DLsiteWatchRecord>())
        var renamed: [String: String] = [:], deleted = Set<String>()
        for tag in old {
            if let next = drafts.first(where: { $0.id == tag.id }) { renamed[tag.name] = next.name }
            else { deleted.insert(tag.name) }
        }
        do {
            for record in records {
                let before = record.activityTags ?? []
                let after = Set(before.filter { !deleted.contains($0) }.map { renamed[$0] ?? $0 }).sorted()
                if before != after { record.activityTags = after }
            }
            for tag in old {
                if let next = drafts.first(where: { $0.id == tag.id }) { tag.name = next.name }
                else { context.delete(tag) }
            }
            for draft in drafts where !old.contains(where: { $0.id == draft.id }) {
                context.insert(DLsiteWatchTag(id: draft.id, name: draft.name))
            }
            try context.save(); changed()
        } catch { context.rollback(); throw error }
    }
}
