import Foundation

/// 使用库存数量和已保存的关联状态，不在筛选或卡片绘制时访问媒体文件。
nonisolated enum LibraryAudioFilter: String, CaseIterable, Identifiable {
    static let selectionKey = "library.audioFilter"
    static let defaultHideWithoutAudioKey = "library.defaultHideWithoutAudio"
    // 保留旧 rawValue，兼容已经保存的筛选偏好；nonArchive 只用于默认过滤。
    case all, nonArchive, withAudio, online, withoutAudio, missingAudio, withoutCharacters
    static let allCases: [Self] = [.all, .withAudio, .online, .withoutAudio]
    /// 无角色仅用于作品页，人物与其他来源筛选继续使用原四项。
    static let workCases: [Self] = allCases + [.missingAudio, .withoutCharacters]
    var checksLocalAudio: Bool { self == .withoutAudio || self == .missingAudio }
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .nonArchive: "本地或在线"
        case .withAudio: "本地"
        case .online: "在线"
        case .withoutAudio: "纯档案"
        case .missingAudio: "音频缺失"
        case .withoutCharacters: "无角色"
        }
    }
    func matches(audioCount: Int, fileCount: Int? = nil, hasOpenListSource: Bool = false, hasCharacters: Bool = true) -> Bool {
        switch self {
        case .withoutCharacters: !hasCharacters
        case .all: true
        case .nonArchive: (fileCount ?? audioCount) > 0 || hasOpenListSource
        case .withAudio: (fileCount ?? audioCount) > 0
        case .online: hasOpenListSource
        case .withoutAudio: (fileCount ?? audioCount) == 0 && !hasOpenListSource
        case .missingAudio: false
        }
    }
    /// 角色关联多部作品时，有任一部符合即可；重复关联不会增加人数。
    func matches(workIDs: [UUID], audioCounts: [UUID: Int], fileCounts: [UUID: Int] = [:], openListWorkIDs: Set<UUID> = []) -> Bool {
        self == .all || workIDs.contains { id in
            audioCounts[id].map { matches(audioCount: $0, fileCount: fileCounts[id], hasOpenListSource: openListWorkIDs.contains(id)) } ?? false
        }
    }
}

enum LibraryDisplayMode: String, CaseIterable, Identifiable {
    case grid, compact, list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .grid: "两列封面"
        case .compact: "三列紧凑"
        case .list: "标题列表"
        }
    }
    /// 固定循环顺序，沿用已有显示方式与保存值。
    var next: Self {
        switch self { case .grid: .compact; case .compact: .list; case .list: .grid }
    }
    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .compact: "square.grid.2x2.fill"
        case .list: "list.bullet"
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case imported, listened, title, released, purchased, random, totalListening, totalSpending
    var id: String { rawValue }
    var title: String {
        switch self {
        case .imported: "最近导入"
        case .listened: "最近收听"
        case .title: "作品名"
        case .released: "发售时间"
        case .purchased: "购入日期"
        case .random: "随机"
        case .totalListening: "累计收听"
        case .totalSpending: "累计消费"
        }
    }

    /// 固定批次决定顺序；重新绘制、筛选和切换视图不会重新洗牌。
    nonisolated static func randomRank(_ identity: String, seed: UInt64) -> UInt64 {
        var value = UInt64(14695981039346656037) ^ seed
        for byte in identity.utf8 { value = (value ^ UInt64(byte)) &* 1099511628211 }
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

/// 卡片、搜索与排序共用资料，不在每张卡片里重新扫描文件。
nonisolated struct LibraryWorkInfo: Sendable {
    var cover: URL?
    var actors: String
    let supportingActors: Set<String>
    var circle: String
    var released: Date?
    var purchased: Date?
    var price: Decimal?
    let searchableFields: String

    init(overview: WorkOverview, customCV: String? = nil, customCVAliases: Data? = nil, source: PickSource? = nil) {
        cover = overview.cover
        if let source {
            let credits = WorkSupportingCast.credits(for: source)
            actors = credits.filter { !$0.supporting }.map(\.name).joined(separator: "、")
            supportingActors = Set(credits.filter(\.supporting).map(\.name))
        } else {
            actors = WorkCV.names(overview: overview, customCV: customCV, customCVAliases: customCVAliases).joined(separator: "、")
            supportingActors = []
        }
        circle = (overview.effectiveFields["社团"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        released = Self.releaseDate(in: overview)
        purchased = Self.purchaseDate(in: overview)
        price = PurchaseStatistics.price(overview.effectiveFields["购入价"])
        let fields = overview.effectiveFields.filter { !["声优", "聲優", "cv"].contains(PickCatalog.normalized($0.key)) }
        searchableFields = Self.searchText(fields.values.joined(separator: "\n"))
    }

    static func searchText(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
    }

    /// 只按明确的分隔符拆分，不按空格、中点或半角斜线拆分名字。
    func names(for category: LibraryCategory) -> [String] {
        let text = category == .actors ? actors : circle
        return Self.names(in: text)
    }

    func attributedPrice(for category: LibraryCategory) -> Decimal? {
        price.map { $0 / purchaseDivisor(for: category) }
    }

    func purchaseDivisor(for category: LibraryCategory) -> Decimal {
        category == .actors ? Decimal(max(1, names(for: .actors).count)) : 1
    }

    /// 供出演管理使用的完整名单。
    func catalogNames(for category: LibraryCategory) -> [String] {
        let leads = names(for: category)
        guard category == .actors, !supportingActors.isEmpty else { return leads }
        return leads + supportingActors.sorted()
    }

    func categoryFilters(for category: LibraryCategory) -> [LibraryCategoryFilter] {
        let visible = names(for: category)
        // 只有确实没有署名的作品才进入「无 CV」，仅助演的作品不进入花名册索引。
        if visible.isEmpty && (category != .actors || supportingActors.isEmpty) {
            return [LibraryCategoryFilter(category: category, name: category.unassignedTitle, isUnassigned: true)]
        }
        return visible.map { LibraryCategoryFilter(category: category, name: $0) }
    }

    /// 只显示社团时不构造完整摘要，避免绘制触发日期／金额解析。
    static func circleNames(in overview: WorkOverview) -> [String] {
        names(in: overview.effectiveFields["社团"] ?? "")
    }

    private static func names(in text: String) -> [String] {
        let names = WorkCV.split(text)
        return Array(Set(names.map { $0.precomposedStringWithCanonicalMapping }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func purchaseDate(in overview: WorkOverview) -> Date? {
        let fields = overview.effectiveFields
        return date(fields["购入时间"] ?? fields["购入日期"])
    }

    static func releaseDate(in overview: WorkOverview) -> Date? {
        let fields = overview.effectiveFields
        for key in ["发售日", "发售日期"] {
            guard let value = fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            // 发售排序与筛选只用日历日期，兼容旧资料中的时分秒。
            let pattern = #"^([0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2})(?:[ T]+[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?)?$"#
            guard let match = value.range(of: pattern, options: .regularExpression) else { continue }
            let day = value[match].prefix { $0 != " " && $0 != "T" }
            if let result = date(String(day)) { return result }
        }
        return nil
    }

    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines)) { return date }
        }
        return nil
    }
}

enum LibraryCategory: String, CaseIterable, Identifiable {
    case actors, works, circles
    var id: String { rawValue }
    var unassignedTitle: String { self == .actors ? "无 CV" : "无社团" }
    var title: String {
        switch self {
        case .works: "作品"
        case .actors: "CV"
        case .circles: "社团"
        }
    }
}

struct LibraryCategoryFilter: Hashable {
    let category: LibraryCategory
    let name: String
    var isUnassigned = false
    // 与真实同名作者／社团分开保存封面和页码，已有普通分类键不变。
    var coverName: String { isUnassigned ? "\0unassigned" : name }
    var batchContributorName: String {
        guard !isUnassigned, category == .actors || category == .circles else { return "" }
        return name
    }
    func matches(_ information: LibraryWorkInfo?, supportingOnly: Bool = false) -> Bool {
        guard let information else { return false }
        if supportingOnly { return category == .actors && !isUnassigned && information.supportingActors.contains(name) }
        if isUnassigned { return information.catalogNames(for: category).isEmpty }
        return information.names(for: category).contains(name)
    }
}
