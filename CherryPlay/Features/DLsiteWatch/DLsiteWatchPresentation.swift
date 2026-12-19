import Foundation

/// 在读取／刷新事件中准备单部关注资料；列表和详情共用相同口径。
@MainActor enum DLsiteWatchPresentation {
    static func item(_ record: DLsiteWatchRecord) -> DLsiteWatchView.WorkItem {
        let updated = record.checkedAt.map { "更新于 " + $0.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))) }
        let status = record.lastError.map { error in
            "查询未完成：" + error + (updated.map { " · 旧资料" + $0 } ?? "")
        } ?? updated ?? "待查询"
        let localCover = record.coverOwner.flatMap { owner in
            record.coverFilename.flatMap { try? ArchivedWorkImage(owner: owner, filename: $0).url() }
        }
        let historyTime = record.historyCheckedAt.map { "查询于 " + $0.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN"))) }
        let historyStatus = record.historyError.map { $0 + (historyTime.map { " · 旧记录" + $0 } ?? "") } ?? historyTime
        let historyCode = record.historyLookupCode ?? record.code
        let matchesHistory = (record.historySourceCode ?? record.code) == historyCode
        return DLsiteWatchView.WorkItem(id: record.code, title: record.title.isEmpty ? record.code : record.title,
            creators: record.creators, cover: localCover,
            price: record.price, originalPrice: record.originalPrice, discount: record.discount, discountEndsAt: record.discountEndsAt, discountDeadlineText: record.discountEndsAt.map(DLsiteWatchValues.deadline),
            activityTags: record.activityTags ?? [], targetPrice: record.targetPrice, targetDiscount: record.targetDiscount, folder: record.folder, folderNames: record.assignedFolders, status: [status, record.coverError, record.priceLogError].compactMap { $0 }.joined(separator: " · "),
            language: record.language, lowestObserved: record.lowestObservedPrice ?? record.price,
            historicalLow: matchesHistory ? record.historicalLow : nil, historicalLowDate: matchesHistory ? record.historicalLowDate : nil,
            historyStatus: historyStatus, circle: record.circle,
            priceChange: record.price.flatMap { current in record.previousPrice.map { current - $0 } },
            productURL: record.productURL.flatMap(URL.init(string:)),
            latestDiscountStart: matchesHistory ? record.latestDiscountStart : nil, latestDiscountEnd: matchesHistory ? record.latestDiscountEnd : nil,
            latestDiscountPrice: matchesHistory ? record.latestDiscountPrice : nil,
            historicalOriginalPrice: matchesHistory ? record.historicalOriginalPrice : nil,
            latestDiscountOriginalPrice: matchesHistory ? record.latestDiscountOriginalPrice : nil,
            lowestObservedOriginalPrice: record.price == (record.lowestObservedPrice ?? record.price) ? record.originalPrice : nil,
            addedAt: record.addedAt, refreshedAt: record.checkedAt,
            collectionIssue: [record.lastError, record.coverError, record.priceLogError].compactMap { $0 }.joined(separator: " · "),
            historyIssue: record.historyError, historyCode: historyCode)
    }
}

extension DLsiteWatchPresentation {
    enum Sort: String, CaseIterable {
        case name = "名称", added = "加入时间", price = "当前价格", discount = "最高折扣", expiry = "折扣失效时间"
    }
    struct GroupItem: Identifiable {
        let id: String
        let title: String
        let codes: Set<String>
    }
    struct ShelfItem: Identifiable {
        let id: String
        let title: String
        let count: Int
        let covers: [URL]
    }
    /// 根据当前排序挑选最多三张独立封面；全部作品也是一个可进入的收纳盒。
    static func shelf(_ groups: [GroupItem], works: [DLsiteWatchView.WorkItem]) -> [ShelfItem] {
        let all = GroupItem(id: "all", title: "全部作品", codes: Set(works.map(\.id)))
        return ([all] + groups).map { group in
            var covers: [URL] = [], seen = Set<URL>()
            for work in works where group.codes.contains(work.id) {
                if let cover = work.cover, seen.insert(cover).inserted { covers.append(cover) }
                if covers.count == 3 { break }
            }
            return ShelfItem(id: group.id, title: group.title, count: group.codes.count, covers: covers)
        }
    }
    static func matching(_ works: [DLsiteWatchView.WorkItem], tag: String?) -> [DLsiteWatchView.WorkItem] {
        guard let tag else { return works }
        return works.filter { $0.activityTags.contains(tag) }
    }
    static func sorted(_ works: [DLsiteWatchView.WorkItem], by field: Sort, ascending: Bool) -> [DLsiteWatchView.WorkItem] {
        func compare<T: Comparable>(_ a: T?, _ b: T?) -> ComparisonResult {
            // 缺失值在正倒序中都排最后。
            switch (a, b) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedDescending
            case (_, nil): return .orderedAscending
            case let (a?, b?): return a == b ? .orderedSame : ((a < b) == ascending ? .orderedAscending : .orderedDescending)
            }
        }
        return works.sorted { a, b in
            let result: ComparisonResult
            switch field {
            case .name:
                let order = a.title.localizedStandardCompare(b.title)
                result = ascending || order == .orderedSame ? order : (order == .orderedAscending ? .orderedDescending : .orderedAscending)
            case .added: result = compare(a.addedAt, b.addedAt)
            case .price: result = compare(a.price, b.price)
            case .discount: result = compare(a.discount, b.discount)
            case .expiry: result = compare(a.discount == nil ? nil : a.discountEndsAt, b.discount == nil ? nil : b.discountEndsAt)
            }
            return result == .orderedSame ? a.id < b.id : result == .orderedAscending
        }
    }
    static func automaticGroups(_ works: [DLsiteWatchView.WorkItem], cv: Bool) -> [GroupItem] {
        var members: [String: Set<String>] = [:]
        for work in works {
            let names = cv ? work.creators.split(separator: "、").map(String.init) : [work.circle ?? ""]
            let valid = Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            for name in valid.isEmpty ? [cv ? "未填写 CV" : "未填写社团"] : Array(valid) {
                members[name, default: []].insert(work.id)
            }
        }
        return members.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map {
            GroupItem(id: $0, title: $0, codes: members[$0] ?? [])
        }
    }
}
