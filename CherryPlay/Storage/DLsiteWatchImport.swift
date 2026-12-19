import Foundation

nonisolated struct DLsiteWatchSnapshot: Sendable {
    let code: String
    let title: String
    let creators: String
    let cover: URL?
    let price: Int?
    let originalPrice: Int?
    var circle: String? = nil
    var productURL: URL? = nil
    var language: String? = nil
    var discount: Int? = nil
    var discountEndsAt: Date? = nil
    var historyCode: String? = nil
    let checkedAt: Date

    func withPricing(originalPrice: Int?, discount: Int?) -> Self {
        Self(code: code, title: title, creators: creators, cover: cover, price: price,
             originalPrice: originalPrice, circle: circle, productURL: productURL, language: language,
             discount: discount, discountEndsAt: discountEndsAt, historyCode: historyCode, checkedAt: checkedAt)
    }
}

/// 非法、布尔、缺失金额都不视为免费；允许接口的整数与数字字符串。
nonisolated struct DLsiteWatchAmount: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if (try? box.decode(Bool.self)) != nil { value = nil; return }
        let amount = (try? box.decode(Int.self)) ?? (try? box.decode(String.self)).flatMap(Int.init)
        value = amount.flatMap { $0 >= 0 ? $0 : nil }
    }
}

nonisolated struct DLsiteWatchImport {
    static let limit = 20
    let codes: [String]
    let invalidLines: [Int]
    let duplicateCount: Int
    var canImport: Bool { !codes.isEmpty && codes.count <= Self.limit && invalidLines.isEmpty }

    init(_ text: String) {
        var seen = Set<String>(), codes: [String] = [], invalid: [Int] = [], duplicates = 0
        for (index, line) in text.components(separatedBy: .newlines).enumerated() {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            guard let code = DLsiteMetadataClient.code(from: value) else {
                invalid.append(index + 1); continue
            }
            if seen.insert(code).inserted { codes.append(code) } else { duplicates += 1 }
        }
        self.codes = codes; invalidLines = invalid; duplicateCount = duplicates
    }
}

nonisolated enum DLsiteWatchValues {
    static func releaseDate(_ text: String?) -> Date? {
        guard let text, text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.dateFormat = "yyyy-MM-dd"; formatter.isLenient = false
        return formatter.date(from: text)
    }
    static func recentCutoff(at date: Date, days: Int = 30) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: date)) ?? date
    }

    static func deadline(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date) + "止"
    }
    static func discount(price: Int?, original: Int?) -> Int? {
        guard let price, let original, original > 0, price < original else { return nil }
        return min(price == 0 ? 100 : 99, Int(((1 - Double(price) / Double(original)) * 100).rounded()))
    }
    static func language(translation: String?, options: String?) -> String? {
        let names = ["JPN": "日语", "ENG": "英语", "CHI_HANS": "简体中文", "CHI_HANT": "繁体中文", "KOR": "韩语"]
        if let translation, !translation.isEmpty {
            return names[translation.uppercased()] ?? Locale(identifier: "zh_CN").localizedString(forLanguageCode: translation) ?? translation
        }
        let values = (options ?? "").split(separator: "#").compactMap { names[String($0)] }
        return values.isEmpty ? nil : values.joined(separator: "／")
    }
}

/// 往日每天一个最低价，今天最多保留最低价与最新价。
nonisolated struct DLsiteWatchPriceSample: Codable, Equatable, Sendable {
    let date: Date
    let price: Int
    let originalPrice: Int?

    /// 每个有采样的自然日保留当天最低价，同价时保留最近一次采样。
    static func compacted(_ values: [Self], calendar: Calendar = .current) -> [Self] {
        let days = Dictionary(grouping: values, by: { calendar.startOfDay(for: $0.date) })
        return days.values.compactMap { points in
            points.min {
                if $0.price != $1.price { return $0.price < $1.price }
                return $0.date > $1.date
            }
        }.sorted { $0.date < $1.date }
    }

    /// 图表只绘制连续同价区间的首尾，跨年和缺采样日期保留边界。
    static func trendPoints(_ dailySamples: [Self], calendar: Calendar = .current) -> [Self] {
        let daily = compacted(dailySamples, calendar: calendar).map {
            Self(date: calendar.startOfDay(for: $0.date), price: $0.price, originalPrice: $0.originalPrice)
        }
        func continues(_ left: Self, _ right: Self) -> Bool {
            left.price == right.price && calendar.isDate(left.date, equalTo: right.date, toGranularity: .year)
                && calendar.date(byAdding: .day, value: 1, to: left.date) == right.date
        }
        return daily.indices.compactMap { index in
            let point = daily[index]
            guard index > 0, index + 1 < daily.count,
                  continues(daily[index - 1], point), continues(point, daily[index + 1]) else { return point }
            return nil
        }
    }

    static func appending(to data: Data?, previous: Self?, sample: Self) throws -> Data {
        var values = try data.map { try JSONDecoder().decode([Self].self, from: $0) } ?? []
        if values.last == sample, let data { return data }
        if values.isEmpty, let previous { values.append(previous) }
        if values.last != sample { values.append(sample) }
        return try JSONEncoder().encode(compacted(values))
    }
}

/// DLsite 未带时区的促销日期采用来源日本时间，展示再按设备时区转换。
nonisolated struct DLsiteWatchPricing: Decodable {
    let price: DLsiteWatchAmount?
    let official_price: DLsiteWatchAmount?
    let discount_end_date: String?
    var end: Date? { end(at: .now) }
    func end(at now: Date) -> Date? {
        guard let text = discount_end_date?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.isLenient = false
        for format in ["yyyy/MM/dd HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        // 公开价格接口也会只给月日；以日本当前日期附近的年份还原，避免跨年错一年。
        guard text.range(of: #"^\d{1,2}/\d{1,2} \d{1,2}:\d{2}$"#, options: .regularExpression) != nil else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        let year = calendar.component(.year, from: now)
        formatter.dateFormat = "yyyy/M/d H:mm"
        return ((year - 1)...(year + 1)).compactMap { formatter.date(from: "\($0)/" + text) }
            .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }
}

nonisolated enum DLsiteWatchGoalKind: String, CaseIterable {
    case price = "心理价", discount = "心理折扣"
}

/// 列表展示状态在进入、刷新和排序事件准备；不把未知史低或未设心理价当成达标。
nonisolated struct DLsiteWatchCardStatus: Equatable, Sendable {
    let lowLabel: String?
    let target: Int?
    let targetDiscount: Int?
    var targetText: String? { targetDiscount.map { "\($0)% OFF" } ?? target.map { "¥\($0)" } }
    let reachedTarget: Bool
    let joinedDays: Int?
    init(price: Int?, historicalLow: Int?, target: Int?, discount: Int? = nil, originalPrice: Int? = nil, targetDiscount: Int? = nil, addedAt: Date?, at now: Date = .now, calendar: Calendar = .current) {
        if let price, let historicalLow, price >= 0, historicalLow >= 0, price <= historicalLow {
            lowLabel = price < historicalLow ? "新低" : "史低"
        } else { lowLabel = nil }
        let cleanTarget = target.flatMap { $0 >= 0 ? $0 : nil }
        let cleanDiscount = targetDiscount.flatMap { (0...100).contains($0) ? $0 : nil }
        self.target = cleanDiscount == nil ? cleanTarget : nil
        self.targetDiscount = cleanDiscount
        reachedTarget = Self.reached(price: price, originalPrice: originalPrice, discount: discount, target: cleanTarget, targetDiscount: cleanDiscount) ?? false
        joinedDays = addedAt.flatMap { date in
            guard date.timeIntervalSinceReferenceDate.isFinite else { return nil }
            return max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0) + 1)
        }
    }
    static func reached(price: Int?, originalPrice: Int? = nil, discount: Int? = nil, target: Int?, targetDiscount: Int? = nil) -> Bool? {
        guard let price, price >= 0 else { return nil }
        if let targetDiscount, (0...100).contains(targetDiscount) {
            let knownDiscount = discount.flatMap { (0...100).contains($0) ? $0 : nil }
                ?? DLsiteWatchValues.discount(price: price, original: originalPrice)
                ?? originalPrice.flatMap { $0 > 0 && price == $0 ? 0 : nil }
            return knownDiscount.map { $0 >= targetDiscount }
        }
        guard let target, target >= 0 else { return nil }
        return price <= target
    }

}
