import Foundation
import SwiftData

/// 预算按实际月份／年份及当前统计单位分别保存，不换算或混用单位。
@Model final class DLsiteWatchBudget {
    @Attribute(.unique) var key: String
    var amount: String
    init(key: String, amount: Decimal) { self.key = key; self.amount = NSDecimalNumber(decimal: amount).stringValue }
}

nonisolated enum DLsiteWatchBudgetValues {
    static func key(yearly: Bool, at date: Date, unit: String) -> String {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: date)
        return unit + "|" + String(parts.year ?? 0) + (yearly ? "|year" : "|month|" + String(parts.month ?? 0))
    }
    static func amount(_ text: String) throws -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        guard value.range(of: "^[0-9]+(?:\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
              let amount = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), amount <= 1_000_000_000 else {
            throw ReadError.invalid
        }
        return amount
    }
    struct Allocation {
        let total: Decimal?
        let carried: Decimal
    }

    static func allocation(at date: Date, enabledSince: Date?, unit: String,
                           values: [String: String], spending: [String: PurchaseDaySummary],
                           calendar: Calendar = ListeningHistory.calendar) -> Allocation {
        func monthStart(_ date: Date) -> Date { calendar.dateInterval(of: .month, for: date)?.start ?? date }
        func decimal(_ text: String?) -> Decimal? {
            text.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        }
        func base(_ key: String) -> Decimal? {
            decimal(values[key] ?? values["default|" + unit])
        }

        let target = monthStart(date)
        let targetKey = key(yearly: false, at: target, unit: unit)
        guard let enabledSince, monthStart(enabledSince) < target else {
            return Allocation(total: base(targetKey), carried: 0)
        }
        var month = monthStart(enabledSince)
        var carried: Decimal = 0
        while month < target {
            let monthKey = key(yearly: false, at: month, unit: unit)
            let summary = spending[monthKey] ?? PurchaseDaySummary()
            let manual = decimal(values["spending|" + monthKey])
            if let spent = manual ?? summary.amount {
                carried = max(0, (base(monthKey) ?? 0) + carried - spent)
            } else {
                carried = 0
            }
            guard let next = calendar.date(byAdding: .month, value: 1, to: month), next > month else { break }
            month = next
        }
        let amount = base(targetKey)
        return Allocation(total: amount.map { $0 + carried } ?? (carried > 0 ? carried : nil), carried: carried)
    }

    enum ReadError: LocalizedError {
        case invalid
        var errorDescription: String? { "请输入不超过十亿的非负金额，最多两位小数；留空取消预算。" }
    }
    struct Usage {
        let remaining: Decimal
        let fraction: Double
    }
    static func usage(spending: Decimal?, budget: Decimal?) -> Usage? {
        guard let spending, let budget else { return nil }
        let fraction = budget == 0 ? (spending == 0 ? 0.0 : 1.0) : NSDecimalNumber(decimal: spending / budget).doubleValue
        return .init(remaining: budget - spending, fraction: min(1, max(0, fraction)))
    }
}

@MainActor enum DLsiteWatchBudgetStore {
    static func effective(at date: Date, unit: String, context: ModelContext) throws -> Decimal? {
        let key = DLsiteWatchBudgetValues.key(yearly: false, at: date, unit: unit)
        // 空字符串是明确取消本月预算，与没有月覆盖值区分。
        let selected = key
        var query = FetchDescriptor<DLsiteWatchBudget>(predicate: #Predicate { $0.key == selected }); query.fetchLimit = 1
        if let record = try context.fetch(query).first { return Decimal(string: record.amount, locale: Locale(identifier: "en_US_POSIX")) }
        return try read(key: "default|" + unit, context: context)
    }
    static func saveMonth(at date: Date, unit: String, budget: String, spending: String, future: Bool, updatesBudget: Bool = true, updatesSpending: Bool = true, carryStart: Date? = nil, context: ModelContext) throws {
        let amount = try (updatesBudget ? DLsiteWatchBudgetValues.amount(budget) : nil)
        let manual = try (updatesSpending ? DLsiteWatchBudgetValues.amount(spending) : nil)
        func put(_ key: String, _ value: Decimal?) throws {
            let selected = key
            var query = FetchDescriptor<DLsiteWatchBudget>(predicate: #Predicate { $0.key == selected }); query.fetchLimit = 1
            let record = try context.fetch(query).first ?? {
                let created = DLsiteWatchBudget(key: key, amount: 0); context.insert(created); return created
            }()
            record.amount = value.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        }
        do {
            if future && updatesBudget {
                // 固定仍参与结转的历史月份，避免新默认额度反向改变旧月份余额。
                let calendar = ListeningHistory.calendar
                let target = calendar.dateInterval(of: .month, for: date)?.start ?? date
                let recent = calendar.date(byAdding: .month, value: -2, to: target) ?? target
                var past = min(recent, carryStart.flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? recent)
                while past < target {
                    let value = try effective(at: past, unit: unit, context: context)
                    try put(DLsiteWatchBudgetValues.key(yearly: false, at: past, unit: unit), value)
                    guard let next = calendar.date(byAdding: .month, value: 1, to: past), next > past else { break }
                    past = next
                }
                try put("default|" + unit, amount)
            }
            let key = DLsiteWatchBudgetValues.key(yearly: false, at: date, unit: unit)
            if updatesBudget { try put(key, amount) }
            if updatesSpending { try put("spending|" + key, manual) }
            let recentCutoff = ListeningHistory.calendar.date(byAdding: .month, value: -2, to: Date()) ?? Date()
            let cutoffDate = min(recentCutoff, carryStart ?? recentCutoff)
            let cutoffParts = ListeningHistory.calendar.dateComponents([.year, .month], from: cutoffDate)
            let cutoff = (cutoffParts.year ?? 0) * 12 + (cutoffParts.month ?? 0)
            for record in try context.fetch(FetchDescriptor<DLsiteWatchBudget>()) {
                let normalized = record.key.hasPrefix("spending|") ? String(record.key.dropFirst(9)) : record.key
                let parts = normalized.split(separator: "|", omittingEmptySubsequences: false)
                if parts.count == 4, parts[0] == unit, parts[2] == "month",
                   let year = Int(parts[1]), let month = Int(parts[3]), year * 12 + month < cutoff {
                    context.delete(record)
                }
            }
            try context.save()
        } catch { context.rollback(); throw error }
    }
    static func read(key: String, context: ModelContext) throws -> Decimal? {
        let selected = key
        var query = FetchDescriptor<DLsiteWatchBudget>(predicate: #Predicate { $0.key == selected }); query.fetchLimit = 1
        return try context.fetch(query).first.flatMap { Decimal(string: $0.amount, locale: Locale(identifier: "en_US_POSIX")) }
    }
    static func save(key: String, text: String, context: ModelContext) throws -> Decimal? {
        let amount = try DLsiteWatchBudgetValues.amount(text), selected = key
        var query = FetchDescriptor<DLsiteWatchBudget>(predicate: #Predicate { $0.key == selected }); query.fetchLimit = 1
        let existing = try context.fetch(query).first
        do {
            if let amount {
                if let existing { existing.amount = NSDecimalNumber(decimal: amount).stringValue }
                else { context.insert(DLsiteWatchBudget(key: key, amount: amount)) }
            } else if let existing { context.delete(existing) }
            try context.save(); return amount
        } catch { context.rollback(); throw error }
    }
}

/// 已采用消费记录的柱条输入；复用月总结4／5–44高度，未知金额不编造支出。
nonisolated enum DLsiteWatchSpendingBars {
    static func prepare(_ totals: [String: PurchaseDaySummary], at date: Date,
                        yearly: Bool, calendar: Calendar = ListeningHistory.calendar) -> [Double] {
        let amounts: [Decimal]
        if yearly {
            var months = Array(repeating: Decimal.zero, count: 12)
            let year = calendar.component(.year, from: date)
            for (key, value) in totals {
                guard let day = ListeningHistory.date(key, calendar: calendar) else { continue }
                let parts = calendar.dateComponents([.year, .month], from: day)
                if parts.year == year, let month = parts.month { months[month - 1] += value.spending }
            }
            amounts = months
        } else {
            amounts = ListeningHistory.calendarDays(in: date, calendar: calendar).compactMap { $0 }.map {
                totals[ListeningHistory.key($0, calendar: calendar)]?.spending ?? 0
            }
        }
        let peak = amounts.max() ?? 0
        return amounts.map { value in
            guard value > 0, peak > 0 else { return 4 }
            let fraction = NSDecimalNumber(decimal: value / peak).doubleValue
            return fraction.isFinite ? 5 + 39 * min(1, max(0, fraction)) : 4
        }
    }
}
