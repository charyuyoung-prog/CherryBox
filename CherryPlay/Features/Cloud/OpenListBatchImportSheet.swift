import SwiftUI
import SwiftData

/// 全局扫描、同车牌核对与一次确认；单作品页面不使用此布局。
struct OpenListBatchImportSheet: View {
    @Environment(\.appLayout) private var adaptive
    let connection: OpenListConnection
    let folder: [String]
    let onFinished: () -> Void
    var scope: OpenListImportScope? = nil
    @Query private var works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [OpenListImportPlan] = []
    @State private var index = OpenListImportIndex([])
    @State private var selected = Set<String>()
    @State private var operation: Task<Void, Never>?
    @State private var busy = false
    @State private var finished = false
    @State private var phase = ""
    @State private var error: String?
    @State private var metadataReport: String?
    @State private var scanIssues: [String: String] = [:]
    @State private var results: [String: String] = [:]
    @State private var completed = 0
    @State private var importIssues: [String: [String]] = [:]
    @State private var failed = Set<String>()

    var body: some View {
        let review = reviewItems
        return LibraryNavigationStack {
            ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                    HStack {
                        Text("\(selected.count) / \(plans.count) 部作品").appFormFont(.note)
                        Spacer()
                        Button(selected.count == selectable.count ? "取消全选" : "全选") {
                            selected = selected.count == selectable.count ? [] : Set(selectable.map(\.id))
                        }.appFormFont(.note).disabled(busy || finished || plans.isEmpty)
                            .accessibilityIdentifier("openlist.batch.selectAll")
                    }
                    if busy { ProgressView(phase).appFormFont(.note).accessibilityIdentifier("openlist.batch.progress") }
                    if finished { Text("已完成 \(completed) 部作品").appFormFont(.body).accessibilityIdentifier("openlist.batch.result") }
                    if !review.isEmpty {
                        VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                            Text("需要核对 \(review.count) 部作品").appFormFont(.body)
                                .accessibilityIdentifier("openlist.batch.issues")
                            ForEach(review) { item in
                                VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                                    Text(item.title).appFormFont(.body)
                                    Text(item.path).appFormFont(.note).textSelection(.enabled)
                                    Text(item.status).appFormFont(.note)
                                    DisclosureGroup("原因（\(item.details.count)）") {
                                        ForEach(Array(item.details.enumerated()), id: \.offset) { _, detail in
                                            Text(detail).appFormFont(.note).frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }.appFormFont(.note)
                                }
                                if item.id != review.last?.id { Divider() }
                            }
                        }.padding(adaptive.visual(20)).background { HomeSettingsCardSurface(radius: 12) }
                    }
                    if let error { Text(error).appFormFont(.note).foregroundStyle(theme.palette.secondaryText) }
                    LazyVStack(spacing: 0) {
                        ForEach(plans) { plan in
                            planRow(plan)
                            if plan.id != plans.last?.id { Divider().padding(.leading, 48).padding(.trailing, adaptive.visual(10)) }
                        }
                    }.background(theme.editorSurface, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                }.padding(adaptive.visual(20)).id("batch.top")
            }.onChange(of: finished) { _, done in
                if done { scroll.scrollTo("batch.top", anchor: .top) }
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("批量建档与关联")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { operation?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }
                            .accessibilityLabel("取消").accessibilityIdentifier("openlist.batch.cancel")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { if finished { onFinished(); dismiss() } else { run() } } label: {
                            PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                        }.disabled(busy || (!finished && selected.isEmpty))
                            .accessibilityLabel(finished ? "完成并返回" : "确认关联所选作品")
                            .accessibilityIdentifier("openlist.batch.confirm")
                    }
                }
        }
        .importMetadataAlert($metadataReport)
        .task { scan() }.onDisappear {
            let running = operation; let metadata = plans.map(\.metadata)
            running?.cancel()
            Task.detached(priority: .utility) {
                _ = await running?.result
                metadata.forEach { $0.cleanup() }
            }
            }
        }
    }
    private struct ReviewItem: Identifiable {
        let id: String
        let title: String
        let path: String
        let status: String
        let details: [String]
    }
    private var reviewItems: [ReviewItem] {
        var items = scanIssues.map { path, reason in
            ReviewItem(id: path, title: path.components(separatedBy: "/").last ?? path, path: path,
                       status: "未建档 · 扫描失败", details: [reason])
        }
        for plan in plans {
            if let reasons = importIssues[plan.id] {
                items.append(ReviewItem(id: plan.id, title: plan.title, path: plan.id,
                    status: failed.contains(plan.id) ? "未完成 · 建档或关联失败" : "已建档 · 部分资料未同步", details: reasons))
            } else if finished && results[plan.id] == nil {
                items.append(ReviewItem(id: plan.id, title: plan.title, path: plan.id, status: "未处理",
                    details: [plan.match == .ambiguous || plan.duplicateFolder ? "同车牌存在多个候选，尚未确认来源或档案。" : "本次未选择。"]))
            }
        }
        return items.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    private var selectable: [OpenListImportPlan] { plans.filter { $0.match != .ambiguous } }

    @ViewBuilder
    private func planRow(_ plan: OpenListImportPlan) -> some View {
        let isSelected = selected.contains(plan.id)
        let selectionDisabled = busy || finished || plan.match == .ambiguous
        let description = detail(plan) + (results[plan.id].map { " · " + $0 } ?? "")
        if let zip = plan.zip {
            HStack(spacing: 0) {
                NavigationLink {
                    OpenListZIPView(client: OpenListClient(connection: connection), archive: zip)
                } label: {
                    WorkMediaFileRowContent(name: plan.title, symbol: "doc.zipper", detail: description)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityHint("打开 ZIP，试听其中的音轨")
                .accessibilityIdentifier("openlist.batch.preview." + plan.id)
                Button {
                    toggleSelection(plan)
                } label: {
                    WorkMediaFileSelectionMark(selected: isSelected)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(selectionDisabled)
                .accessibilityLabel("选择导入：" + plan.title)
                .accessibilityValue(isSelected ? "已选" : "未选")
                .accessibilityIdentifier("openlist.batch.work." + plan.id)
            }
            .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(8)).buttonStyle(.plain)
        } else {
            Button {
                toggleSelection(plan)
            } label: {
                WorkMediaFileRowContent(name: plan.title, symbol: "folder", detail: description, selected: isSelected)
                    .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(8))
            }
            .buttonStyle(.plain).disabled(selectionDisabled)
            .accessibilityIdentifier("openlist.batch.work." + plan.id)
        }
    }

    private func toggleSelection(_ plan: OpenListImportPlan) {
        if !selected.insert(plan.id).inserted { selected.remove(plan.id) }
    }

    private func detail(_ plan: OpenListImportPlan) -> String {
        if plan.match == .ambiguous { return "多个候选，请单独关联" }
        if plan.matchingCode || plan.duplicateFolder { return "门牌重复 · 可选中继续建档" }
        if plan.zip != nil { return "ZIP · 点开试听，勾选可导入" }
        let code = plan.metadata.identity?.code ?? "无车牌"
        if plan.duplicateFolder { return code + " · 同车牌多个目录" }
        if case .existing(let id) = plan.match { return code + " · 关联：" + (index.records[id]?.title ?? "已有档案") }
        return code + " · 新建档案"
    }
    private func scan() {
        guard !busy else { return }
        busy = true; error = nil; scanIssues = [:]
        let client = OpenListClient(connection: connection)
        operation = Task {
            defer { busy = false }
            do {
                let snapshot = try await OpenListImportIndex.snapshot(works); index = snapshot
                let job = Task.detached(priority: .userInitiated) {
                    try await OpenListImportCatalog.plans(client: client, root: folder, index: snapshot, issue: { path, message in
                        await MainActor.run { scanIssues[path] = message }
                    }, scope: scope) { message in
                        await MainActor.run { phase = message }
                    }
                }
                let loaded = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { loaded.forEach { $0.metadata.cleanup() }; return }
                plans = loaded
                selected = Set(loaded.filter { $0.match != .ambiguous && !$0.duplicateFolder && !$0.matchingCode }.map(\.id))
            } catch is CancellationError { }
            catch {
                if !Task.isCancelled {
                    if scanIssues.isEmpty { scanIssues[folder.joined(separator: "/")] = error.localizedDescription }
                    finished = true
                }
            }
        }
    }
    private func run() {
        let chosen = plans.filter { selected.contains($0.id) }
        busy = true; error = nil
        operation = Task {
            let summary = ImportMetadataSummary()
            defer {
                busy = false
                if !Task.isCancelled { metadataReport = summary.message }
            }
            let client = OpenListClient(connection: connection)
            for (offset, plan) in chosen.enumerated() {
                if Task.isCancelled { return }
                phase = "正在关联 \(offset + 1)/\(chosen.count) · \(plan.title)"
                do {
                    _ = try await OpenListImportCommit.run(plan: plan, index: index, client: client, player: player, context: context, summary: summary) { issues in
                        importIssues[plan.id] = issues
                    }
                    completed += 1; results[plan.id] = importIssues[plan.id] == nil ? "已完成" : "已建档 · 部分资料未同步"
                } catch is CancellationError { return }
                catch { if Task.isCancelled { return }; failed.insert(plan.id); importIssues[plan.id] = [error.localizedDescription]; results[plan.id] = "未完成" }
            }
            finished = true
        }
    }
}

@MainActor enum OpenListImportCommit {
    static func run(plan: OpenListImportPlan, index: OpenListImportIndex, client: OpenListClient,
                    player: PlaybackStore, context: ModelContext, summary: ImportMetadataSummary? = nil,
                    imageIssues: ([String]) -> Void = { _ in }) async throws -> Work {
        if let zip = plan.zip {
            let target = plan.metadata.container.appendingPathComponent(zip.name)
            defer { try? FileManager.default.removeItem(at: target) }
            let key = try OpenListImportCatalog.zipKey(zip, connection: client.connection)
            try await client.download(zip, to: target)
            let importer = ImportCoordinator()
            importer.metadataSummary = summary
            let work = try await importer.importScannedZIP(target, context: context, allowDuplicate: plan.matchingCode || plan.duplicateFolder, remoteZIPKey: key)
            if let notice = importer.metadataNotice { imageIssues([notice]) }
            return work
        }
        switch plan.match {
        case .ambiguous: throw OpenListImportError.ambiguous
        case .existing(let id):
            guard let previous = index.records[id],
                  let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first,
                  work.trashedAt == nil, OpenListSource.read(work.openListSource) == previous.source,
                  WorkSalesIdentityStore.identity(for: work) == previous.identity else { throw OpenListImportError.changed }
            try player.prepareOpenListSync(for: work)
            defer { player.finishOpenListSync(context: context) }
            try await OpenListAssociation.apply(source: plan.source, files: plan.files, to: work, context: context, inventory: .all, replacingSource: true, separatesRecords: true)
            return work
        case .new:
            var metadata = plan.metadata
            var issues = try await metadata.addImages(client: client, source: plan.source, files: plan.files)
            let folders = Set(plan.files.flatMap { $0.path.dropFirst(plan.source.folder.count).dropLast() })
            let code = ZIPImportPreview.automaticCode(metadata.overview, names: [plan.source.folder.last ?? ""] + folders.sorted())
            let (overview, cover) = try await DLsiteMetadataClient.enrichImport(metadata.overview, code: code, summary: summary)
            defer { WorkArtworkUpdateStore.discard(cover) }
            metadata.overview = overview
            if let cover {
                let name = "_DLsiteCover-" + cover.filename
                do {
                    try FileManager.default.copyItem(at: cover.file, to: metadata.directory.appendingPathComponent(name))
                    metadata.overview.imagePaths["cover"] = name
                    metadata.overview.defaultCoverPath = name
                } catch { issues.append("DLsite 封面未能保存。") }
            } else if code != nil {
                issues.append(overview.fields["资料来源"] == nil ? "DLsite 资料采集失败。" : "DLsite 封面未能取得。")
            }
            try Task.checkCancellation()
            let work = try await OpenListAssociation.create(source: plan.source, files: plan.files, context: context, metadata: metadata, allowDuplicate: plan.matchingCode || plan.duplicateFolder)
            if !issues.isEmpty { imageIssues(issues) }
            return work
        }
    }
}
