import Foundation
import SwiftData

/// 目标随作品档案保存，保留设定时的统计单位。
nonisolated struct PurchaseListeningGoal: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case cost, duration

        var title: String { self == .cost ? "小时均价" : "收听时间" }
    }

    let amount: Decimal
    let unit: String
    // Old archives contain only an hourly cost goal.
    var kind: Kind?
    var targetKind: Kind { kind ?? .cost }

    var targetLabel: String {
        switch targetKind {
        case .cost: PurchaseUnit(code: unit).money(amount) + "/h"
        case .duration: NSDecimalNumber(decimal: amount).stringValue + " 分钟"
        }
    }

    @MainActor static func save(_ text: String, kind: Kind, unit: PurchaseUnit, for works: [Work],
                                in context: ModelContext) throws {
        let goal: Self?
        if text.isEmpty {
            goal = nil
        } else {
            guard let amount = PurchaseStatistics.price(text), amount > 0 else {
                throw GoalError.invalidAmount
            }
            goal = Self(amount: amount, unit: kind == .cost ? unit.code : "min", kind: kind == .cost ? nil : kind)
        }
        let updates = try works.compactMap { work -> (work: Work, previous: Data?, updated: Data)? in
            let previous = work.overviewArchive
            guard !work.isDeleted, !work.isHidden, work.trashedAt == nil,
                  var archive = WorkMetadataArchive.read(previous) else {
                throw WorkInfoEditing.EditError.changed
            }
            guard archive.purchaseListeningGoal != goal else { return nil }
            archive.purchaseListeningGoal = goal
            return (work, previous, try archive.encoded())
        }
        guard !updates.isEmpty else { return }
        for update in updates { update.work.overviewArchive = update.updated }
        do { try context.save() }
        catch {
            for update in updates { update.work.overviewArchive = update.previous }
            throw error
        }
    }

    private enum GoalError: LocalizedError {
        case invalidAmount
        var errorDescription: String? { "目标须大于 0。留空可移除目标。" }
    }
}

nonisolated struct PurchaseListeningEntry: Identifiable {
    let purchase: PurchaseRecord
    let title: String
    let seconds: Double
    let hasListened: Bool
    let price: Decimal
    let hourlyCost: Decimal?

    var id: UUID { purchase.id }

    init?(purchase: PurchaseRecord, title: String, seconds: Double,
          lastListened: Date?, thresholds: ListeningThresholds) {
        guard let price = purchase.price else { return nil }
        let seconds = seconds.isFinite ? max(0, seconds) : 0
        let listened = seconds >= 60 && thresholds.hasListenedToWork(seconds: seconds, lastListened: lastListened)
        let cost = listened ? price * 3600 / Decimal(seconds) : Decimal.nan
        self.purchase = purchase
        self.title = title
        self.seconds = seconds
        self.hasListened = listened
        self.price = price
        self.hourlyCost = cost.isNaN ? nil : cost
    }

    struct GoalProgress {
        let remainingSeconds: Double
        let fraction: Double
        var isAchieved: Bool { fraction >= 1 }
    }

    func goalProgress(in unit: PurchaseUnit) -> GoalProgress? {
        guard let goal = purchase.listeningGoal, goal.amount > 0 else { return nil }
        let required: Double
        switch goal.targetKind {
        case .cost:
            guard goal.unit == unit.code else { return nil }
            required = NSDecimalNumber(decimal: price / goal.amount).doubleValue * 3600
        case .duration:
            required = NSDecimalNumber(decimal: goal.amount).doubleValue * 60
        }
        guard required.isFinite else { return nil }
        if required <= 0 {
            return GoalProgress(remainingSeconds: 0, fraction: seconds > 0 ? 1 : 0)
        }
        return GoalProgress(remainingSeconds: max(0, required - seconds),
                            fraction: min(1, max(0, seconds / required)))
    }
}

nonisolated struct PurchaseListeningSort {
    enum Metric: String, CaseIterable {
        case imported = "最近导入"
        case title = "作品名称"
        case listening = "累计收听"
        case spending = "累计花费"
        case cost = "小时均价"
    }

    var metric: Metric = .imported
    var ascending = false

    func ordered(_ entries: [PurchaseListeningEntry]) -> [PurchaseListeningEntry] {
        switch metric {
        case .imported:
            return entries.sorted { ascending ? $0.purchase.importedAt < $1.purchase.importedAt : $0.purchase.importedAt > $1.purchase.importedAt }
        case .title:
            return entries.sorted { lhs, rhs in
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        case .listening:
            return entries.sorted { ascending ? $0.seconds < $1.seconds : $0.seconds > $1.seconds }
        case .spending:
            return entries.sorted { ascending ? $0.price < $1.price : $0.price > $1.price }
        case .cost:
            return entries.sorted { lhs, rhs in
                guard let left = lhs.hourlyCost else { return false }
                guard let right = rhs.hourlyCost else { return true }
                return ascending ? left < right : left > right
            }
        }
    }
}

nonisolated enum PurchaseListeningStatus: String, CaseIterable, Identifiable {
    case all = "全部", played = "已收听", unplayed = "未收听"
    var id: Self { self }

    func matches(_ entry: PurchaseListeningEntry) -> Bool {
        switch self {
        case .all: true
        case .played: entry.hasListened
        case .unplayed: !entry.hasListened
        }
    }
}

nonisolated enum PurchaseListeningGoalFilter: String, CaseIterable, Identifiable {
    case all = "不限目标", achieved = "已达标", pending = "未达标", unset = "未设目标"
    var id: Self { self }

    func matches(_ entry: PurchaseListeningEntry, in unit: PurchaseUnit) -> Bool {
        if self == .all { return true }
        guard entry.purchase.listeningGoal != nil else { return self == .unset }
        guard let progress = entry.goalProgress(in: unit) else { return false }
        return progress.isAchieved ? self == .achieved : self == .pending
    }
}

/// 两个回顾入口共用购买档案解析和旧资料回退。
nonisolated struct PreparedPurchaseRecords {
    let sources: [HomeGreetingCatalog.Snapshot]
    let records: [PurchaseRecord]
    let failedIDs: Set<UUID>

    static func load(_ sources: [HomeGreetingCatalog.Snapshot]) async -> Self? {
        let catalog = await HomeGreetingCatalog.shared.load(sources, includingPeople: false, includingInformation: true)
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached {
            var records = catalog.sources.filter { !catalog.unreadableIDs.contains($0.id) }.map { source in
                PurchaseRecord(id: source.id, overview: source.overview, source: source,
                               preparedInformation: catalog.information[source.id])
            }
            var failed = Set<UUID>()
            for source in sources where catalog.unreadableIDs.contains(source.id) {
                guard !Task.isCancelled else { return nil as Self? }
                do {
                    let overview = try WorkPresentation.overview(relativePath: source.directory, archivedData: source.archive)
                    let resolved = PickSource(id: source.id, overview: overview, customCV: source.cv, customCVAliases: source.aliases,
                                              customRoleCVs: source.roleCVs, supportingCast: source.cast)
                    records.append(PurchaseRecord(id: source.id, overview: overview, source: resolved))
                } catch {
                    failed.insert(source.id)
                }
            }
            return Self(sources: sources, records: records, failedIDs: failed)
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }
}
