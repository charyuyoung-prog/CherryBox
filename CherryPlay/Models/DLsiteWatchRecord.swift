import Foundation
import SwiftData

/// 独立关注数据，不关联或更改作品、音轨及购入记录。
@Model final class DLsiteWatchRecord {
    @Attribute(.unique) var code: String
    var title: String = ""
    var creators: String = ""
    var circle: String?
    var productURL: String?
    var previousPrice: Int?
    var lastValidPrice: Int?
    var lastValidPriceAt: Date?
    var priceSamples: Data?
    var priceLogError: String?
    var coverURL: String?
    var coverOwner: UUID?
    var coverFilename: String?
    var coverError: String?
    var language: String?
    var lowestObservedPrice: Int?
    var historyLookupCode: String?
    var historySourceCode: String?
    var historicalOriginalPrice: Int?
    var latestDiscountOriginalPrice: Int?
    var historyPricingVersion: Int?
    var historicalLow: Int?
    var historicalLowDate: Date?
    var historyCheckedAt: Date?
    var historyDetailsFetched: Bool = false
    var latestDiscountStart: Date?
    var latestDiscountEnd: Date?
    var latestDiscountPrice: Int?
    var historyError: String?
    var watchesEditions: Bool = false
    var editionStoppedAt: Date?
    var editionMigrated: Bool?
    var editionDismissedKeys: [String]?
    var editionBaseline: Data?
    var editionEvents: Data?
    var editionSeenKeys: Data?
    var editionCheckedAt: Date?
    var editionError: String?
    var activityTags: [String]?
    var targetPrice: Int?
    var targetDiscount: Int?
    var targetWasReached: Bool = false
    var targetReachedAt: Date?
    var folder: String?
    var folderNames: [String]?
    var assignedFolders: [String] { folderNames ?? folder.map { [$0] } ?? [] }
    var discountEndsAt: Date?
    var discount: Int?
    var price: Int?
    var originalPrice: Int?
    var checkedAt: Date?
    var lastError: String?
    var addedAt: Date = Date()

    init(code: String) { self.code = code }
    /// 在同一保存事务内记录有效价格；缺价不冒充持平，也不丢上次有效比较基准。
    @discardableResult @MainActor func recordPrice(_ snapshot: DLsiteWatchSnapshot) -> Bool {
        let previousValue = lastValidPrice ?? price
        let previousDate = lastValidPriceAt ?? (price == nil ? nil : checkedAt)
        if let current = snapshot.price {
            let previous = previousValue.flatMap { value in previousDate.map {
                DLsiteWatchPriceSample(date: $0, price: value, originalPrice: originalPrice)
            } }
            do {
                priceSamples = try DLsiteWatchPriceSample.appending(to: priceSamples, previous: previous,
                    sample: .init(date: snapshot.checkedAt, price: current, originalPrice: snapshot.originalPrice))
                priceLogError = nil
            } catch { priceLogError = "价格采样记录暂未保存，旧记录已保留" }
            previousPrice = previousValue
            lastValidPrice = current; lastValidPriceAt = snapshot.checkedAt
            lowestObservedPrice = min(lowestObservedPrice ?? previousValue ?? current, current)
        } else { previousPrice = nil }
        price = snapshot.price; originalPrice = snapshot.originalPrice; checkedAt = snapshot.checkedAt
        guard let reached = DLsiteWatchCardStatus.reached(price: snapshot.price, originalPrice: snapshot.originalPrice,
            discount: snapshot.discount, target: targetPrice, targetDiscount: targetDiscount) else { return false }
        let newlyReached = reached && !targetWasReached
        targetWasReached = reached
        if newlyReached { targetReachedAt = snapshot.checkedAt }
        return newlyReached
    }

}

/// 用户创建的关注文件夹；删除文件夹只解除分类，不删除关注作品。
@Model final class DLsiteWatchFolder {
    @Attribute(.unique) var id: UUID
    var name: String
    var position: Int?
    var addedAt: Date = Date()
    init(name: String) { id = UUID(); self.name = name }
}

/// 本地活动标签目录，与官方促销数据分开保存。
@Model final class DLsiteWatchTag {
    @Attribute(.unique) var id: UUID
    var name: String
    init(id: UUID = UUID(), name: String) { self.id = id; self.name = name }
}
