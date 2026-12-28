import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct PendingWorkScanView: View {
    @Environment(\.appLayout) private var adaptive
    var archiveOnly = false
    var recoveryWorkIDs: Set<UUID>? = nil
    var onRecovered: (UUID) -> Void = { _ in }
    var singleWork = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @State private var selectedFolder = ScanFolderStore.Selection.defaultFolder
    @State private var choosingFolder = false
    @State private var preparingFolder = true
    @State private var folderReady = false
    @State private var result: PendingWorkScan.Result?
    @State private var matches: [WorkSalesIdentity: [String]] = [:]
    @State private var worker: Task<PendingWorkScan.Result, Error>?
    @State private var scanning = false
    @State private var operation: Task<Void, Never>?
    @State private var imported: Set<String> = []
    @State private var associated: Set<String> = []
    @State private var savedArchives: Set<String> = []
    @State private var groupingPending: Set<String> = []
    @State private var archivePending: Set<String> = []
    @State private var status = ""
    @State private var error: String?
    @State private var metadataReport: String?
    @State private var conflicts: Set<String> = []
    @State private var confirmationPending: Set<String> = []
    @State private var linkedFolderCount = 0
    @State private var associationEntry: PendingWorkScan.Entry?
    @State private var recoveryCandidates: [String: Set<UUID>] = [:]
    @State private var recoveryBatch: [String: UUID] = [:]
    @State private var recovered: Set<UUID> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                sourceSection
                if scanning {
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        ProgressView {
                            Text(status).appFormFont(.note)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        secondaryButton("取消扫描") { operation?.cancel(); worker?.cancel() }
                    }.padding(adaptive.visual(20)).background { HomeSettingsCardSurface(radius: 12) }
                }
                if let error {
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        heading("未能完成")
                        Text(error).appFormFont(.note).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20))
                            .background { HomeSettingsCardSurface(radius: 12) }
                    }
                }
                if let result {
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        if linkedFolderCount > 0 { note("已关联来源 · \(linkedFolderCount) 项，本次保留原档案与音轨整理") }
                        heading("识别作品 · \(result.entries.count) 部")
                        let batch = result.entries.filter { entry in
                            !associated.contains(entry.id) && recoveryBatch[entry.id].map { !recovered.contains($0) } == true
                        }
                        if !batch.isEmpty {
                            secondaryButton("一键关联 · \(batch.count) 部") { operation = Task { await associateBatch(batch) } }
                                .disabled(scanning)
                                .accessibilityIdentifier("pending.associateBatch")
                        }
                        if result.entries.isEmpty {
                            Text("暂无可识别作品").appFormFont(.body)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20))
                                .background { HomeSettingsCardSurface(radius: 12) }
                        }
                        LazyVStack(spacing: adaptive.visual(12)) {
                            ForEach(result.entries) { entry in entryCard(entry) }
                        }
                    }
                    if !result.issues.isEmpty {
                        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                            heading("待处理 · \(result.issues.count) 项")
                            LazyVStack(spacing: adaptive.visual(12)) {
                                ForEach(Array(result.issues.enumerated()), id: \.offset) { _, issue in
                                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                                        Text(issue.id.isEmpty ? "资料库根目录" : issue.id)
                                            .appFormFont(.body).textSelection(.enabled)
                                        note(issue.message)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20))
                                        .background { HomeSettingsCardSurface(radius: 12) }
                                }
                            }
                        }
                    }
                } else if !scanning {
                    Text("尚未扫描").appFormFont(.note)
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).padding(.vertical, adaptive.visual(20))
                }
            }.playbackContentPadding().padding(adaptive.visual(20)).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .styledNavigationTitle(singleWork ? "导入单部作品" : "扫描资料库").navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    PageActionSymbol(symbol: "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回").accessibilityIdentifier("pending.back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { operation = Task { await scan() } } label: {
                    PageActionSymbol(symbol: "doc.text.magnifyingglass", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.disabled(scanning || preparingFolder || !folderReady)
                    .accessibilityLabel(recoveryWorkIDs != nil ? "扫描资料库" : (archiveOnly ? "扫描建档" : "扫描入库"))
                    .accessibilityIdentifier("pending.scan")
            }
        }
        .importMetadataAlert($metadataReport)
        .task {
            if singleWork {
                preparingFolder = false
                choosingFolder = true
                return
            }
            await prepareFolder()
            if recoveryWorkIDs != nil { await scan() }
        }
        .sheet(item: $associationEntry) { entry in
            PendingWorkConflictView(entry: entry, recoveryCandidates: recoveryCandidates[entry.id]?.subtracting(recovered),
                                    onAttached: { markAssociated(entry, workID: $0) }, onCreateSeparate: recoveryWorkIDs == nil ? {
                operation = Task { await createSeparate(entry, asArchiveOnly: archivePending.contains(entry.id)) }
            } : nil)
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): operation = Task { await selectFolder(url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { self.error = error.localizedDescription }
            }
        }
        .onDisappear { operation?.cancel(); worker?.cancel() }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
            heading("扫描位置")
            Text(folderReady ? selectedFolder.name : (singleWork ? "请选择作品文件夹" : "扫描位置暂不可用"))
                .appFormFont(.body).foregroundStyle(theme.palette.primaryText)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, adaptive.visual(20)).padding(.vertical, adaptive.visual(12))
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background {
                    if theme == .day {
                        RoundedRectangle(cornerRadius: adaptive.visual(14)).fill(.white)
                    } else {
                        HomeSettingsCardSurface(radius: 14)
                    }
                }
            secondaryButton(singleWork ? "选择作品文件夹" : "更换扫描文件夹") { choosingFolder = true }
                .disabled(scanning || preparingFolder).accessibilityIdentifier("pending.chooseFolder")
            if !singleWork && !selectedFolder.isDefault {
                secondaryButton("使用默认资料库") { operation = Task { await selectFolder(nil) } }
                    .disabled(scanning || preparingFolder).accessibilityIdentifier("pending.defaultFolder")
                note("当前使用自选文件夹。切换扫描位置不会改变已有故事的关联。")
            }
            if singleWork {
                note("所选文件夹作为一部作品扫描，包含下级目录中的音频。")
            } else if recoveryWorkIDs == nil {
                note("将作品文件夹、ZIP 或作品信息 TXT／MD 放入此处，再点右上角扫描。")
                if !archiveOnly {
                    note("文件留在原文件夹，App 保存档案与收听记录。移动或改名后需重新关联；不会因文件缺失清除档案。")
                }
            }
        }
    }

    private func entryCard(_ entry: PendingWorkScan.Entry) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(12)) {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                Text(entry.title).appFormFont(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if imported.contains(entry.id) {
                    Text(associated.contains(entry.id) ? "已关联" : (archiveOnly || savedArchives.contains(entry.id) ? "档案已建立" : "已入库"))
                        .appFormFont(.note).foregroundStyle(theme.palette.accent)
                }
                note(entry.identity.map { "DLsite · " + $0.code } ?? (entry.code.isEmpty ? "尚未填写车牌" : entry.code))
                Text(entry.id.isEmpty ? "资料库根目录" : entry.id)
                    .appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if entry.overview?.importFallbackTitle != nil { note("临时名称，资料可稍后补充") }
                if entry.overview?.codeFromFilename == true { note(entry.isZIP ? "车牌来自 ZIP 文件名或包内目录" : "车牌来自文件夹名称") }
                if let warning = entry.codeWarning { note(warning) }
                if conflicts.contains(entry.id), !imported.contains(entry.id) {
                    note("编号重复。继续建档会另建独立作品，音轨、进度与收听统计分别保存。")
                }
                if let identity = entry.identity, let existing = matches[identity], !existing.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                            ForEach(Array(existing.enumerated()), id: \.offset) { _, title in note(title) }
                        }.padding(.top, adaptive.visual(8))
                    } label: { Text("已有档案 · \(existing.count) 份").appFormFont(.note) }
                }
            }
            if groupingPending.contains(entry.id), !imported.contains(entry.id) {
                if !entry.hasSplitSiblings {
                    secondaryButton("作为一部作品建档") { operation = Task { await createSeparate(entry) } }
                        .disabled(scanning || preparingFolder)
                }
                secondaryButton("按音频分别建档") { operation = Task { await createSingles(entry) } }
                    .disabled(scanning || preparingFolder)
            }
            if archivePending.contains(entry.id), !confirmationPending.contains(entry.id), !imported.contains(entry.id) {
                secondaryButton("只建立此作品档案") { operation = Task { await createSeparate(entry, asArchiveOnly: true) } }
                    .disabled(scanning || preparingFolder)
            }
            if confirmationPending.contains(entry.id), !imported.contains(entry.id) {
                if !entry.isZIP, entry.audioFileCount > 0,
                   let identity = entry.identity, matches[identity]?.isEmpty == false {
                    secondaryButton("关联到已有档案") { associationEntry = entry }
                        .disabled(scanning || preparingFolder)
                }
                secondaryButton("继续建档") {
                    operation = Task { await createSeparate(entry, asArchiveOnly: archivePending.contains(entry.id)) }
                }.disabled(scanning || preparingFolder)
            }
            if let candidates = recoveryCandidates[entry.id], !imported.contains(entry.id),
               !candidates.subtracting(recovered).isEmpty {
                secondaryButton("关联到已有档案") { associationEntry = entry }
                    .disabled(scanning || preparingFolder)
            }

        }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20))
            .background { HomeSettingsCardSurface(radius: 12) }
    }

    private func heading(_ title: String) -> some View {
        Text(title).appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
            .frame(minHeight: 16, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).appFormFont(.note).frame(maxWidth: .infinity, minHeight: 40)
                .background(theme.palette.accent.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain)
    }

    @MainActor private func prepareFolder() async {
        defer { preparingFolder = false }
        let task = Task.detached(priority: .utility) {
            try ScanFolderStore.shared.prepare()
            return try ScanFolderStore.shared.current()
        }
        do {
            let selection = try await task.value
            guard !Task.isCancelled else { return }
            selectedFolder = selection; folderReady = true
        }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func selectFolder(_ url: URL?) async {
        guard !scanning, !preparingFolder else { return }
        preparingFolder = true; error = nil
        defer { preparingFolder = false }
        do {
            let selected = try await ScanFolderSelectionStore.select(url, context: context, selecting: !singleWork)
            guard !Task.isCancelled else { return }
            selectedFolder = selected; folderReady = true
            result = nil; matches = [:]; imported = []; associated = []; savedArchives = []; recoveryCandidates = [:]; recoveryBatch = [:]
            archivePending = []; groupingPending = []; conflicts = []; confirmationPending = []; linkedFolderCount = 0
        } catch is CancellationError { }
        catch {
            if !singleWork, let saved = try? ScanFolderStore.shared.current() { selectedFolder = saved; folderReady = true }
            self.error = error.localizedDescription
        }
    }

    @MainActor private func createSeparate(_ entry: PendingWorkScan.Entry, asArchiveOnly: Bool = false) async {
        guard !scanning, !preparingFolder, folderReady else { return }
        scanning = true; error = nil; status = "正在建档：" + entry.title
        let summary = ImportMetadataSummary()
        defer {
            scanning = false
            if !Task.isCancelled { metadataReport = summary.message }
        }
        do {
            if entry.isZIP {
                try await importZIP(entry, asArchiveOnly: archiveOnly || asArchiveOnly, summary: summary, allowDuplicate: true)
                if archiveOnly || asArchiveOnly { savedArchives.insert(entry.id) }
            } else if archiveOnly || asArchiveOnly || entry.metadataURL != nil {
                try await PendingWorkImport.archive(entry, context: context, allowDuplicate: true, inPlace: true, summary: summary)
                savedArchives.insert(entry.id)
            } else { try await PendingWorkImport.run(entry, context: context, allowDuplicate: true, inPlace: true, summary: summary) }
            groupingPending.remove(entry.id)
            imported.insert(entry.id); conflicts.remove(entry.id); confirmationPending.remove(entry.id); archivePending.remove(entry.id)
            result?.issues.removeAll { $0.id == entry.id }
        } catch is CancellationError { }
        catch {
            if case PendingImportError.noAudio = error { archivePending.insert(entry.id) }
            self.error = error.localizedDescription
        }
    }

    @MainActor private func createSingles(_ entry: PendingWorkScan.Entry) async {
        guard !scanning else { return }
        scanning = true; error = nil; status = "正在分别建档：" + entry.title
        defer { scanning = false }
        var failures: [String] = []
        for name in entry.looseAudioNames {
            if Task.isCancelled { return }
            let title = (name as NSString).deletingPathExtension
            var overview = WorkOverview()
            overview.importFallbackTitle = title
            let item = PendingWorkScan.Entry(id: entry.id, title: title, code: "", identity: nil,
                overview: overview, directMediaOnly: true, singleMediaFile: name, audioFileCount: 1,
                sourceBinding: entry.sourceBinding)
            do {
                if archiveOnly {
                    try await PendingWorkImport.archive(item, context: context, inPlace: true)
                } else {
                    try await PendingWorkImport.run(item, context: context, inPlace: true)
                }
            } catch is CancellationError { return }
            catch { failures.append(name + " · " + error.localizedDescription) }
        }
        groupingPending.remove(entry.id)
        if failures.count < entry.looseAudioNames.count { imported.insert(entry.id) }
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
    }

    @MainActor private func importZIP(_ entry: PendingWorkScan.Entry, asArchiveOnly: Bool, summary: ImportMetadataSummary, allowDuplicate: Bool = false) async throws {
        let url = try LibraryFolderScan.sourceURL(entry)
        let importer = ImportCoordinator()
        importer.metadataSummary = summary
        _ = try await importer.importScannedZIP(url, context: context, archiveOnly: asArchiveOnly,
                                                allowDuplicate: allowDuplicate, scanPath: entry.boundPath)
    }

    @MainActor private func scan() async {
        guard !scanning, !preparingFolder, folderReady else { return }
        scanning = true; error = nil; result = nil; matches = [:]; imported = []; associated = []; savedArchives = []; archivePending = []; groupingPending = []; conflicts = []; confirmationPending = []; status = "正在扫描资料库…"
        recoveryCandidates = [:]
        recoveryBatch = [:]
        let summary = ImportMetadataSummary()
        defer {
            scanning = false
            worker = nil
            if !Task.isCancelled { metadataReport = summary.message }
        }
        do {
            let selected = selectedFolder
            let inbox = try ScanFolderStore.shared.requireLocation(selected)
            // 以已保存的位置识别旧档案，不按文件夹名称或车牌猜测继承。
            let worksBeforeScan = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted }
            let savedPaths = Set(worksBeforeScan.flatMap { [$0.mediaDirectory, $0.libraryScanPath ?? ""] }.filter { !$0.isEmpty })
            let recoveryIDs = (recoveryWorkIDs ?? []).subtracting(recovered)
            let protectedWorks = worksBeforeScan.filter { !recoveryIDs.contains($0.id) }
            // 保留对历史 App 自建媒体副本的排除；回收站不占用用户原文件夹。
            let directWorks = protectedWorks.filter { $0.trashedAt == nil && WorkMetadataArchive.read($0.overviewArchive)?.directMediaOnly == true }
            let scopedSources = directWorks.compactMap { work -> (String, String?)? in
                guard let path = work.libraryScanPath else { return nil }
                return (path, WorkMetadataArchive.read(work.overviewArchive)?.singleMediaFile)
            }
            let directPaths = Set(scopedSources.filter { $0.1 == nil }.map { $0.0 })
            let splitPaths = Dictionary(grouping: scopedSources.compactMap { path, filename in
                filename.map { (path, $0) }
            }, by: { $0.0 }).mapValues { Set($0.map { $0.1 }) }
            let directIDs = Set(directWorks.map(\.id))
            let linkedPaths = Set(protectedWorks.filter { !directIDs.contains($0.id) }.flatMap { work in
                [work.mediaDirectory, work.libraryScanPath ?? ""].filter { path in
                    !path.isEmpty && (work.trashedAt == nil || BackupManifest.mediaPath(path))
                }
            })
            linkedFolderCount = linkedPaths.count
            let recoversExisting = recoveryWorkIDs != nil
            let scansSingleWork = singleWork
            let task = Task.detached(priority: .utility) {
                // 仅兼容旧版中断日志；新建档不再产生搬移日志。
                if selected.isDefault && !recoversExisting {
                    let oldInbox = URL.documentsDirectory.appendingPathComponent("待导入", isDirectory: true)
                    try PendingWorkMove.recover(inbox: oldInbox.resolvingSymlinksInPath(), library: inbox.resolvingSymlinksInPath(), savedPaths: savedPaths)
                }
                try Task.checkCancellation()
                return try LibraryFolderScan.scan(linkedPaths: linkedPaths, directPaths: directPaths, splitPaths: splitPaths, selection: selected, singleWork: scansSingleWork)
            }
            worker = task
            var scanned = try await task.value
            guard !task.isCancelled, !Task.isCancelled else { return }
            if recoversExisting {
                prepareRecoveryResults(scanned, workIDs: recoveryIDs)
                return
            }
            let works = try context.fetch(FetchDescriptor<Work>())
            var indexed: [WorkSalesIdentity: [String]] = [:]
            for work in works where !work.isDeleted && work.trashedAt == nil {
                guard let identity = WorkSalesIdentityStore.identity(for: work) else { continue }
                let suffix = work.isHidden ? " · 已隐藏" : ""
                indexed[identity, default: []].append(work.displayTitle + suffix)
            }
            matches = indexed
            result = scanned
            for (offset, entry) in scanned.entries.enumerated() {
                try Task.checkCancellation()
                var reason: String?
                var duplicate = false
                if !entry.isZIP && scanned.entries.contains(where: {
                    !$0.isZIP && $0.id != entry.id && ((!entry.directMediaOnly && $0.id.hasPrefix(entry.id + "/"))
                        || (!$0.directMediaOnly && entry.id.hasPrefix($0.id + "/")))
                }) {
                    reason = "作品目录重叠，请将每部作品分开放置"
                } else if scanned.issues.contains(where: { $0.id == entry.id || $0.id.hasPrefix(entry.id + "/") }) {
                    continue
                } else if let identity = entry.identity {
                    duplicate = scanned.entries.filter({ $0.identity == identity }).count > 1
                    if !duplicate { duplicate = !(try WorkSalesIdentityStore.candidates(for: identity, in: context)).isEmpty }
                }
                if reason == nil, duplicate {
                    conflicts.insert(entry.id); confirmationPending.insert(entry.id)
                    if !archiveOnly, entry.audioFileCount == 0, entry.metadataURL == nil { archivePending.insert(entry.id) }
                    continue
                }
                if reason == nil, !archiveOnly, entry.audioFileCount == 0, entry.metadataURL == nil {
                    archivePending.insert(entry.id)
                    if entry.codeWarning != nil { confirmationPending.insert(entry.id) }
                    reason = "未发现音频，可选择只建立此作品档案；来源文件保留"
                }
                if let reason {
                    scanned.issues.append(.init(id: entry.id, message: reason)); result = scanned
                    continue
                }
                if entry.codeWarning != nil || scansSingleWork {
                    confirmationPending.insert(entry.id)
                    continue
                }
                if entry.looseAudioNames.count > 1 || entry.hasSplitSiblings {
                    groupingPending.insert(entry.id)
                    continue
                }
                status = "正在入库 \(offset + 1)/\(scanned.entries.count)：" + entry.title
                do {
                    if entry.isZIP {
                        try await importZIP(entry, asArchiveOnly: archiveOnly, summary: summary)
                        if archiveOnly { savedArchives.insert(entry.id) }
                    } else if archiveOnly || entry.metadataURL != nil {
                        try await PendingWorkImport.archive(entry, context: context, inPlace: true, summary: summary)
                        savedArchives.insert(entry.id)
                    }
                    else { try await PendingWorkImport.run(entry, context: context, inPlace: true, summary: summary) }
                    imported.insert(entry.id)
                } catch is CancellationError { throw CancellationError() }
                catch {
                    scanned.issues.append(.init(id: entry.id, message: error.localizedDescription))
                    if case PendingImportError.noAudio = error { archivePending.insert(entry.id) }
                    if case PendingImportError.recovery = error { result = scanned; throw error }
                }
                result = scanned
            }
            try Task.checkCancellation()
        } catch is CancellationError { }
        catch {
            if let id = selectedFolder.id { try? ScanFolderSelectionStore.refresh([id], context: context) }
            self.error = error.localizedDescription
        }
    }

    private func prepareRecoveryResults(_ scanned: PendingWorkScan.Result, workIDs: Set<UUID>) {
        do {
            let ids = Array(workIDs)
            let request = FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil })
            let active = try context.fetch(request).filter { !$0.isDeleted }.map { work in
                (id: work.id, identity: WorkSalesIdentityStore.identity(for: work),
                 directory: work.mediaDirectory, isOnline: work.usesOpenList)
            }
            let targets = Set(ids)
            let works = active.filter { targets.contains($0.id) && !$0.isOnline }
            let archiveCounts = active.compactMap(\.identity).reduce(into: [WorkSalesIdentity: Int]()) { $0[$1, default: 0] += 1 }
            let folderCounts = scanned.entries.filter { !$0.isZIP && $0.audioFileCount > 0 }
                .compactMap(\.identity).reduce(into: [WorkSalesIdentity: Int]()) { $0[$1, default: 0] += 1 }
            var available = scanned
            var proposals: [String: UUID] = [:]
            available.entries = scanned.entries.filter { entry in
                guard !entry.isZIP, !entry.id.isEmpty, entry.audioFileCount > 0,
                      !scanned.issues.contains(where: { $0.id == entry.id || $0.id.hasPrefix(entry.id + "/") }),
                      !scanned.entries.contains(where: {
                          !$0.isZIP && !$0.directMediaOnly && entry.id.hasPrefix($0.id + "/")
                              || !$0.isZIP && !entry.directMediaOnly && $0.id.hasPrefix(entry.id + "/")
                      }) else { return false }
                let compatible = works.filter { work in
                    guard let current = work.identity, let incoming = entry.identity else { return true }
                    return current == incoming
                }
                let candidates = Set(compatible.map(\.id))
                guard !candidates.isEmpty else { return false }
                recoveryCandidates[entry.id] = candidates
                if entry.codeWarning == nil {
                    let verified = compatible.filter { work in
                        if work.directory == entry.boundPath { return true }
                        guard let identity = work.identity, entry.identity == identity,
                              entry.overview?.codeFromFilename != true else { return false }
                        return archiveCounts[identity] == 1 && folderCounts[identity] == 1
                    }
                    if verified.count == 1, let work = verified.first { proposals[entry.id] = work.id }
                }
                return true
            }
            let counts = proposals.values.reduce(into: [UUID: Int]()) { $0[$1, default: 0] += 1 }
            recoveryBatch = proposals.filter { counts[$0.value] == 1 }
            result = available
        } catch { self.error = error.localizedDescription }
    }

    private func markAssociated(_ entry: PendingWorkScan.Entry, workID: UUID) {
        imported.insert(entry.id)
        associated.insert(entry.id)
        if recoveryWorkIDs != nil {
            recovered.insert(workID)
            onRecovered(workID)
        }
        conflicts.remove(entry.id)
        confirmationPending.remove(entry.id)
        archivePending.remove(entry.id)
        result?.issues.removeAll { $0.id == entry.id }
    }

    @MainActor private func associateBatch(_ entries: [PendingWorkScan.Entry]) async {
        guard !scanning, !entries.isEmpty else { return }
        scanning = true; error = nil
        defer { scanning = false; operation = nil }
        var issues: [PendingWorkScan.Issue] = []
        for (offset, entry) in entries.enumerated() {
            guard !Task.isCancelled else { break }
            guard let id = recoveryBatch[entry.id], !recovered.contains(id) else { continue }
            status = "正在关联 \(offset + 1)/\(entries.count) · " + entry.title
            do {
                let request = FetchDescriptor<Work>(predicate: #Predicate { $0.id == id && $0.trashedAt == nil })
                guard let work = try context.fetch(request).first, !work.usesOpenList else { throw WorkRelinkError.changed }
                let input = try WorkFolderAssociation.input(work, context: context)
                let task = Task.detached(priority: .utility) {
                    let source = try LibraryFolderScan.sourceURL(entry)
                    let preview = try WorkFolderAssociation.read(source: source, input: input)
                    if input.directory != entry.boundPath {
                        guard let identity = input.identity, entry.identity == identity,
                              WorkSalesIdentity.resolve(fields: preview.sourceOverview.fields, platform: nil) == identity else {
                            throw WorkFolderAssociation.Failure.conflict
                        }
                    }
                    return try await WorkFolderAssociation.checkFolder(preview)
                }
                let checked = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
                try Task.checkCancellation()
                let warning = try await WorkFolderAssociation.apply(checked, work: work, context: context,
                                                                   preservesArchivedArtwork: true) {
                    try player.releaseMedia(for: id, message: "文件关联已更新，请重新播放")
                }
                markAssociated(entry, workID: id)
                if let warning { issues.append(.init(id: entry.id, message: warning)) }
            } catch is CancellationError {
                break
            } catch {
                issues.append(.init(id: entry.id, message: error.localizedDescription))
            }
        }
        result?.issues.append(contentsOf: issues)
    }
}

extension View {
    func importMetadataAlert(_ report: Binding<String?>) -> some View {
        alert("DLsite 自动采集结果", isPresented: Binding(
            get: { report.wrappedValue != nil },
            set: { if !$0 { report.wrappedValue = nil } }
        )) {
            Button("确认") { report.wrappedValue = nil }
        } message: {
            Text(report.wrappedValue ?? "")
        }
    }
}
