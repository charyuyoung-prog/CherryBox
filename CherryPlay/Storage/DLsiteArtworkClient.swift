import Foundation

/// 每次导入单独汇总，只计实际请求的文字资料。封面获取和本地入库另行处理。
@MainActor final class ImportMetadataSummary {
    private var succeeded = 0
    private var failed = 0

    func record(success: Bool) {
        if success { succeeded += 1 } else { failed += 1 }
    }

    var message: String? {
        guard succeeded + failed > 0 else { return nil }
        return "成功 \(succeeded) 部，失败 \(failed) 部。"
    }
}

extension DLsiteMetadataClient {
    /// 仅在用户发起的新建档案流程使用。采集失败时保留本地导入资料。
    static func enrichImport(_ original: WorkOverview, code: String?,
                             summary: ImportMetadataSummary? = nil) async throws -> (WorkOverview, PreparedWorkArtwork?) {
        guard let code, !original.hasSourceMetadataDocument else { return (original, nil) }
        let client = Self()
        let draft: DLsiteMetadataDraft
        do { draft = try await client.fetch(code) }
        catch {
            try Task.checkCancellation()
            summary?.record(success: false)
            return (original, nil)
        }
        summary?.record(success: true)
        var overview = original
        var fields = ["车牌": draft.code, "销售平台": "DLsite", "资料来源": draft.productURL.absoluteString]
        fields["标题"] = draft.title
        fields["社团"] = draft.circle
        if !draft.voiceActors.isEmpty { fields["声优"] = draft.voiceActors.joined(separator: "、") }
        fields["发售日"] = draft.releaseDate
        fields["翻译"] = draft.translator
        if !draft.scenarioWriters.isEmpty { fields["编剧"] = draft.scenarioWriters.joined(separator: "、") }
        if !draft.illustrators.isEmpty { fields["插画"] = draft.illustrators.joined(separator: "、") }
        fields[DLsiteMetadataDraft.officialPriceField] = draft.officialPriceJPY.map { String($0) }
        overview.fields.merge(fields) { existing, _ in existing }
        if let title = overview.fields["标题"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            overview.importFallbackTitle = nil
        }
        var cover: PreparedWorkArtwork?
        do { cover = try await client.fetchCover(for: draft) }
        catch { try Task.checkCancellation() }
        return (overview, cover)
    }

    /// 仅在用户主动获取资料后调用；图片验证复用本地封面流程，失败不阻止文字建档。
    func fetchCover(for draft: DLsiteMetadataDraft) async throws -> PreparedWorkArtwork? {
        guard let url = draft.coverURL else { return nil }
        return try await fetchArtwork(url)
    }

    func fetchArtwork(_ url: URL) async throws -> PreparedWorkArtwork {
        guard url.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { throw WorkArtworkUpdateError.format }
        var request = URLRequest(url: url)
        request.setValue("https://www.dlsite.com/", forHTTPHeaderField: "Referer")
        let (download, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: download) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == "https", ["img.dlsite.jp", "img.dlsite.com"].contains(http.url?.host?.lowercased() ?? "") else {
            throw WorkArtworkUpdateError.format
        }
        guard (200...299).contains(http.statusCode) else { throw DLsiteMetadataError.httpStatus(http.statusCode) }
        let extensions = ["image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/heic": "heic"]
        guard let ext = extensions[response.mimeType?.lowercased() ?? ""] else { throw WorkArtworkUpdateError.format }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CherryDLsite-" + UUID().uuidString)
        StorageStagingActivity.begin(directory)
        defer { StorageStagingActivity.end(directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("cover").appendingPathExtension(ext)
        try FileManager.default.moveItem(at: download, to: file)
        let worker = Task.detached(priority: .userInitiated) { try WorkArtworkUpdateStore.prepare(file) }
        let prepared = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        if Task.isCancelled { WorkArtworkUpdateStore.discard(prepared); throw CancellationError() }
        return prepared
    }
}
