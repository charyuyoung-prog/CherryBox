import Foundation

nonisolated struct DLsiteWatchHistory: Sendable {
    let price: Int
    let originalPrice: Int?
    let latestDiscountOriginalPrice: Int?
    let date: Date?
    let checkedAt: Date
    let latestDiscountStart: Date?
    let latestDiscountEnd: Date?
    let latestDiscountPrice: Int?
    static let source = "DLwatcher"
    static func productURL(code: String) -> URL? {
        guard DLsiteMetadataClient.code(from: code) == code else { return nil }
        return URL(string: "https://dlwatcher.com/product/\(code)")
    }

    static func parse(_ data: Data, code: String) throws -> Self {
        struct Response: Decodable {
            struct Low: Decodable {
                struct Price: Decodable { let price: DLsiteWatchAmount?; let regularPrice: DLsiteWatchAmount? }
                let priceInfo: Price?
                let start: String?
                let end: String?
            }
            let productId: String
            let lowestPrice: Low?
            let latestDiscountPrice: Low?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.productId == code else { throw DLsiteMetadataError.mismatchedCode }
        guard let amount = response.lowestPrice?.priceInfo?.price?.value else { throw DLsiteWatchHistoryError.notListed }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ value: String?) -> Date? {
            value.flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        }
        let latest = response.latestDiscountPrice
        let latestPrice = latest?.priceInfo?.price?.value
        return Self(price: amount, originalPrice: response.lowestPrice?.priceInfo?.regularPrice?.value,
                    latestDiscountOriginalPrice: latest?.priceInfo?.regularPrice?.value, date: date(response.lowestPrice?.start), checkedAt: Date(),
                    latestDiscountStart: latestPrice == nil ? nil : date(latest?.start),
                    latestDiscountEnd: latestPrice == nil ? nil : date(latest?.end), latestDiscountPrice: latestPrice)
    }
}

nonisolated enum DLsiteWatchHistoryError: LocalizedError {
    case notListed
    var errorDescription: String? { "DLwatcher 暂无收录" }
}

extension DLsiteMetadataClient {
    func fetchWatchHistory(_ code: String) async throws -> DLsiteWatchHistory {
        guard Self.code(from: code) == code else { throw DLsiteMetadataError.invalidCode }
        let url = URL(string: "https://dlwatcher.com/product/\(code).json")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              http.url?.host == "dlwatcher.com", http.url?.scheme == "https",
              data.count <= 2 * 1024 * 1024 else { throw DLsiteMetadataError.invalidResponse }
        if http.statusCode == 404 { throw DLsiteWatchHistoryError.notListed }
        guard (200...299).contains(http.statusCode) else { throw DLsiteMetadataError.httpStatus(http.statusCode) }
        return try DLsiteWatchHistory.parse(data, code: code)
    }

    /// 只在手动查询事件保存采用的封面；继续使用原有验证和持久图片入口。
    func storeWatchCover(_ url: URL, owner: UUID) async throws -> ArchivedWorkImage {
        let prepared = try await fetchArtwork(url)
        defer { WorkArtworkUpdateStore.discard(prepared) }
        let worker = Task.detached(priority: .utility) {
            try ArchiveAssets.storeWorkImage(owner: owner, source: prepared.file)
        }
        let image = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        if Task.isCancelled {
            if let file = try? image.url() { try? FileManager.default.removeItem(at: file) }
            throw CancellationError()
        }
        return image
    }
}
