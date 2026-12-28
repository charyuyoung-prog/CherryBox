import SwiftUI
import SwiftData
import Darwin

struct AppStorageUsageView: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @State private var usage: AppStorageUsage?
    @State private var refreshID = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                if let usage {
                    section("合计") {
                        Text(formatted(usage.total))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(theme.palette.accent)
                            .padding(.vertical, adaptive.visual(16))
                    }
                    section("储存构成") {
                        ForEach(AppStorageUsage.Category.allCases, id: \.self) { category in
                            if category != .local { Divider() }
                            let value = formatted(usage.sizes[category, default: 0])
                            if let locations = usage.locations[category], !locations.isEmpty {
                                NavigationLink {
                                    locationDetail(category, locations: locations, trashFolders: usage.trashFolders[category, default: [:]])
                                } label: {
                                    storageRow(category.rawValue, symbol: category.symbol, value: value, opensDetail: true)
                                }
                            } else {
                                storageRow(category.rawValue, symbol: category.symbol, value: value)
                            }
                        }
                    }
                } else {
                    ProgressView()
                        .accessibilityLabel("正在统计储存空间")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, adaptive.visual(24))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.palette.primaryText)
            .playbackContentPadding()
            .frame(maxWidth: 640)
            .padding(adaptive.pageInset)
            .frame(maxWidth: .infinity)
        }
        .background { HomeAtmosphere() }
        .tint(theme.palette.accent)
        .styledNavigationTitle("储存空间")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    usage = nil
                    refreshID += 1
                } label: {
                    PageActionSymbol(symbol: "arrow.clockwise")
                }
                .accessibilityLabel("重新统计")
                .disabled(usage == nil)
            }
        }
        .task(id: refreshID) {
            guard !Task.isCancelled else { return }
            let result = await AppStorageUsage.measure()
            if !Task.isCancelled { usage = result }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13), titleSpacing: 8, contentInset: 20,
                        showsTitleSymbol: false, contentVerticalInset: 0, titleHorizontalInset: 0,
                        titleMinHeight: 16, radius: 12, content: content)
    }

    private func storageRow(_ title: String, symbol: String, value: String? = nil, opensDetail: Bool = false) -> some View {
        HStack(spacing: adaptive.visual(8)) {
            SettingsIconLabel(title, symbol: symbol, columnWidth: 18, iconSize: 18)
            Spacer(minLength: 0)
            if let value { Text(value).monospacedDigit().foregroundStyle(theme.palette.secondaryText) }
            if opensDetail {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func locationDetail(_ category: AppStorageUsage.Category, locations: [String: Int64], trashFolders: [String: Set<URL>]) -> some View {
        let ordered = locations.keys.sorted {
            let left = locations[$0, default: 0], right = locations[$1, default: 0]
            return left == right ? $0 < $1 : left > right
        }
        return List {
            if category == .archive {
                NavigationLink("压缩档案图片") { SourceArtworkCleanupPreview() }
            }
            ForEach(ordered, id: \.self) { location in
                if let folders = trashFolders[location], !folders.isEmpty {
                    NavigationLink {
                        StorageTrashContentsView(folders: folders, refresh: $refreshID)
                    } label: {
                        LabeledContent(location, value: formatted(locations[location, default: 0]))
                    }
                } else {
                    LabeledContent(location, value: formatted(locations[location, default: 0]))
                }
            }
        }
        .collectionManagementStyle(theme)
        .background { HomeAtmosphere() }
        .tint(theme.palette.accent)
        .styledNavigationTitle(category.rawValue)
    }

    private func formatted(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private nonisolated struct AppStorageUsage: Sendable {
    enum Category: String, CaseIterable, Sendable {
        case local = "本地文件"
        case archive = "作品档案"
        case cache = "缓存与临时文件"
        case other = "设置与其他数据"

        var symbol: String {
            switch self {
            case .local: "folder"
            case .archive: "archivebox"
            case .cache: "clock"
            case .other: "internaldrive"
            }
        }
    }

    var sizes: [Category: Int64] = [:]
    var locations: [Category: [String: Int64]] = [:]
    var trashFolders: [Category: [String: Set<URL>]] = [:]
    var total: Int64 { sizes.values.reduce(0, +) }

    @concurrent static func measure() async -> Self { scan() }

    private static func scan() -> Self {
        let manager = FileManager.default
        let documents = URL.documentsDirectory
        let support = URL.applicationSupportDirectory
        let roots: [(URL, Category?, String)] = [
            (documents, .local, "文件"), (support, nil, "应用支持"),
            (URL.libraryDirectory.appendingPathComponent("Preferences"), .other, "偏好设置"),
            (URL.cachesDirectory, .cache, "缓存"), (manager.temporaryDirectory, .cache, "临时文件")
        ]
        let metadata: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var result = Self()

        for (root, fixedCategory, location) in roots {
            let root = root.resolvingSymlinksInPath().standardizedFileURL
            guard manager.fileExists(atPath: root.path),
                  let files = manager.enumerator(at: root, includingPropertiesForKeys: Array(metadata)) else { continue }
            let prefix = root.path + "/"
            for case let file as URL in files {
                if Task.isCancelled { return result }
                guard let values = try? file.resourceValues(forKeys: metadata) else { continue }
                guard values.isSymbolicLink != true, values.isRegularFile == true,
                      let size = values.fileSize else { continue }
                let path = file.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { continue }
                let parts = path.dropFirst(prefix.count).split(separator: "/")
                guard let top = parts.first else { continue }
                let category: Category
                let name: String
                if let fixedCategory {
                    category = fixedCategory
                    if category == .local {
                        name = top == "资料库" && parts.dropFirst().first == "BackupTasks" ? "备份与恢复暂存" : String(top)
                    } else if category == .cache {
                        name = Self.cacheLocation(String(top), rootLabel: location)
                    } else {
                        name = location
                    }
                } else if top == "CherryPlay", parts.count > 1 {
                    switch parts[1] {
                    case "Database":
                        category = .archive
                        name = "档案数据库"
                    case "ArchiveAssets":
                        category = .archive
                        name = Self.archiveLocation(parts.dropFirst(2).first)
                    case "Media":
                        category = .local
                        name = "旧版媒体目录"
                    default:
                        category = .other
                        name = String(parts[1])
                    }
                } else {
                    category = .other
                    name = String(top)
                }
                if name.lowercased() == ".trash" {
                    let parent = fixedCategory == nil && top == "CherryPlay"
                        ? root.appendingPathComponent("CherryPlay", isDirectory: true) : root
                    result.trashFolders[category, default: [:]][name, default: []]
                        .insert(parent.appendingPathComponent(name, isDirectory: true))
                }
                result.sizes[category, default: 0] += Int64(size)
                result.locations[category, default: [:]][name, default: 0] += Int64(size)
            }
        }
        return result
    }
    private static func archiveLocation(_ folder: Substring?) -> String {
        switch folder {
        case "Works": "作品封面、角色图与图文"
        case "Media": "旧版归档图片"
        case "ProfileImages": "人物名片图片"
        case "GreetingImages": "首页问候图片"
        case "Indexes": "旧图片索引"
        default: "档案区其他文件"
        }
    }

    private static func cacheLocation(_ folder: String, rootLabel: String) -> String {
        if rootLabel == "缓存" {
            if folder == "CherryPlayDerived" { return "图片缩略图" }
            if folder.hasPrefix("OpenList-") || folder.hasPrefix("OpenListSelection-") || folder.hasPrefix("OpenListMetadata-") {
                return "OpenList 下载与导入暂存"
            }
            if folder.hasPrefix("WorkExport-") { return "作品档案导出暂存" }
            return "其他缓存"
        }
        if folder.hasPrefix("ArtworkPreviews-") || folder.hasPrefix("CherryPlayCover-") ||
            folder.hasPrefix("CherryPlayArtwork-") || folder.hasPrefix("CherryDLsite-") {
            return "图片处理暂存"
        }
        if folder.hasPrefix("CherryPlayRelinking-") || folder.hasPrefix("CherryPlayRelinkZIP-") { return "文件重新关联暂存" }
        if folder.hasPrefix("OpenListZIPPreview-") { return "OpenList ZIP 试听暂存" }
        return "其他临时文件"
    }

}

nonisolated enum StorageStagingCleanup {
    @concurrent static func removeAbandoned() async -> (removed: Int, failed: Int) {
        let manager = FileManager.default
        let locations: [(URL, [String])] = [
            (.cachesDirectory, ["OpenList-", "OpenListSelection-", "OpenListMetadata-", "WorkExport-"]),
            (manager.temporaryDirectory, ["ArtworkPreviews-", "CherryPlayCover-", "CherryPlayArtwork-",
                                          "CherryDLsite-", "CherryPlayRelinking-", "CherryPlayRelinkZIP-"])
        ]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        var removed = 0
        var failed = 0
        for (root, prefixes) in locations {
            let root = root.resolvingSymlinksInPath()
            guard let directories = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { continue }
            for directory in directories {
                if Task.isCancelled { return (removed, failed) }
                let name = directory.lastPathComponent
                guard prefixes.contains(where: { name.hasPrefix($0) && UUID(uuidString: String(name.dropFirst($0.count))) != nil }),
                      let path = try? BackupArchive.safeURL(name, in: root),
                      let values = try? path.resourceValues(forKeys: keys), values.isDirectory == true,
                      values.isSymbolicLink != true else { continue }
                do { if try StorageStagingActivity.removeIfInactive(path) { removed += 1 } }
                catch { failed += 1 }
            }
        }
        return (removed, failed)
    }
}

private struct StorageTrashContentsView: View {
    let folders: Set<URL>
    @Binding var refresh: Int
    @Environment(\.modelContext) private var context
    @State private var confirming = false
    @State private var cleaning = false
    @State private var report: String?
    @Environment(\.appTheme) private var theme
    @State private var entries: [StorageTrashContents.Entry]?
    @State private var incomplete = false
    @State private var canClean = false

    var body: some View {
        List {
            if let entries {
                if incomplete { Text("部分内容无法读取。") }
                if entries.isEmpty && !incomplete { Text("目录为空。") }
                if canClean && !entries.isEmpty && !incomplete {
                    Button("清空此处已列出的文件", role: .destructive) { confirming = true }
                }
                ForEach(entries) { entry in
                    LabeledContent {
                        Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                    } label: {
                        Text(entry.path)
                    }
                }
            } else {
                ProgressView("正在读取目录…")
            }
        }
        .collectionManagementStyle(theme)
        .background { HomeAtmosphere() }
        .tint(theme.palette.accent)
        .styledNavigationTitle(".trash")
        .task(id: folders) { await load() }
        .disabled(cleaning)
        .confirmationDialog("永久删除已列出的文件？", isPresented: $confirming, titleVisibility: .visible) {
            Button("永久删除", role: .destructive) { Task { await clean() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除此处列出的 .trash 文件。删除后无法恢复。")
        }
        .alert("清理结果", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            Button("完成", role: .cancel) {}
        } message: { Text(report ?? "") }
    }

    private func load() async {
        let result = await StorageTrashContents.inspect(folders)
        if !Task.isCancelled {
            entries = result.entries
            incomplete = result.incomplete
            canClean = folders.allSatisfy(StorageTrashContents.isLocalTrash)
        }
    }

    private func clean() async {
        guard !cleaning, let entries else { return }
        cleaning = true
        defer { cleaning = false }
        guard let works = try? context.fetch(FetchDescriptor<Work>()) else {
            report = "无法核对作品目录，本次未清理。"
            return
        }
        let bindings = Set(works.map(\.mediaDirectory).filter { !$0.isEmpty })
        let result = await StorageTrashContents.remove(entries, from: folders, protecting: bindings)
        report = "已删除 \(result.removed) 个文件。"
            + (result.skipped == 0 ? "" : "另有 \(result.skipped) 个文件因位置、引用或内容变化而保留。")
        await load()
        if result.removed > 0 { refresh += 1 }
    }
}

private nonisolated enum StorageTrashContents {
    struct Entry: Identifiable, Sendable {
        let id: URL
        let path: String
        let size: Int64
        let modified: Date?
    }

    @concurrent static func inspect(_ folders: Set<URL>) async -> (entries: [Entry], incomplete: Bool) {
        read(folders)
    }

    static func isLocalTrash(_ folder: URL) -> Bool {
        folder.lastPathComponent.lowercased() == ".trash" &&
            canonicalPath(folder.deletingLastPathComponent()) == canonicalPath(URL.documentsDirectory)
    }

    private static func canonicalPath(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
            ?? url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    @concurrent static func remove(_ entries: [Entry], from folders: Set<URL>, protecting bindings: Set<String>) async -> (removed: Int, skipped: Int) {
        let documents = URL.documentsDirectory.resolvingSymlinksInPath().standardizedFileURL
        let roots = folders.compactMap { folder -> URL? in
            guard isLocalTrash(folder) else { return nil }
            return try? BackupArchive.safeURL(folder.lastPathComponent, in: documents)
        }
        let bound = bindings.compactMap { try? WorkFiles.url(for: $0).resolvingSymlinksInPath().standardizedFileURL }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var removed = 0
        for entry in entries {
            if Task.isCancelled { break }
            let entryPath = canonicalPath(entry.id)
            guard let root = roots.first(where: { entryPath.hasPrefix(Self.canonicalPath($0) + "/") }),
                  !bound.contains(where: {
                      let path = Self.canonicalPath($0), rootPath = Self.canonicalPath(root)
                      return path == rootPath || path.hasPrefix(rootPath + "/") || rootPath.hasPrefix(path + "/")
                  }),
                  let file = try? BackupArchive.safeURL(entry.path, in: root),
                  let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, Int64(size) == entry.size,
                  let modified = values.contentModificationDate, modified == entry.modified else { continue }
            do { try FileManager.default.removeItem(at: file); removed += 1 }
            catch { continue }
        }
        return (removed, entries.count - removed)
    }

    private static func read(_ folders: Set<URL>) -> (entries: [Entry], incomplete: Bool) {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var entries: [Entry] = []
        var incomplete = false
        for folder in folders {
            if Task.isCancelled { return ([], false) }
            let parent = folder.deletingLastPathComponent()
            guard folder.lastPathComponent.lowercased() == ".trash",
                  let root = try? BackupArchive.safeURL(folder.lastPathComponent, in: parent),
                  (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                    errorHandler: { _, _ in incomplete = true; return true }) else {
                incomplete = true
                continue
            }
            let prefix = root.standardizedFileURL.path + "/"
            for case let file as URL in files {
                if Task.isCancelled { return ([], false) }
                guard let values = try? file.resourceValues(forKeys: keys) else {
                    incomplete = true
                    continue
                }
                let path = file.standardizedFileURL.path
                guard path.hasPrefix(prefix), values.isSymbolicLink != true, values.isRegularFile == true,
                      let size = values.fileSize else { continue }
                entries.append(Entry(id: file, path: String(path.dropFirst(prefix.count)), size: Int64(size), modified: values.contentModificationDate))
            }
        }
        return (entries.sorted { $0.size == $1.size ? $0.path < $1.path : $0.size > $1.size }, incomplete)
    }
}

private struct UnlinkedWorkFoldersView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @State private var entries: [UnlinkedWorkFolder]?
    @State private var refresh = 0
    @State private var failed = false

    var body: some View {
        List {
            if failed {
                Text("暂时无法读取作品档案。")
            } else if let entries {
                if entries.isEmpty { Text("没有待关联的作品。") }
                ForEach(entries) { entry in
                    NavigationLink {
                        UnlinkedWorkFolderDestination(id: entry.id, refresh: $refresh)
                    } label: {
                        LabeledContent(entry.title, value: entry.directory.isEmpty ? "未关联" : "目录不可用")
                    }
                }
            } else {
                ProgressView("正在核对媒体目录…")
            }
        }
        .collectionManagementStyle(theme)
        .styledNavigationTitle("整理未关联作品")
        .task(id: refresh) { await load() }
    }

    private func load() async {
        do {
            let request = FetchDescriptor<Work>(predicate: #Predicate { $0.trashedAt == nil },
                                               sortBy: [SortDescriptor(\Work.importedAt, order: .reverse)])
            let candidates = try context.fetch(request).compactMap { work -> UnlinkedWorkFolder? in
                if work.mediaDirectory.isEmpty && work.openListSource != nil { return nil }
                return UnlinkedWorkFolder(id: work.id, title: work.displayTitle, directory: work.mediaDirectory)
            }
            let checked = await UnlinkedWorkFolder.needingAssociation(candidates)
            if !Task.isCancelled { entries = checked; failed = false }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

private struct UnlinkedWorkFolderDestination: View {
    @Query private var works: [Work]
    @Binding var refresh: Int

    init(id: UUID, refresh: Binding<Int>) {
        _works = Query(filter: #Predicate { $0.id == id && $0.trashedAt == nil })
        _refresh = refresh
    }

    var body: some View {
        if let work = works.first {
            WorkFolderAssociationSheet(work: work, onSaved: { [refresh = $refresh] in refresh.wrappedValue += 1 },
                                       preservesArchivedArtwork: true)
        } else {
            Text("作品档案已不可用。")
        }
    }
}

private nonisolated struct UnlinkedWorkFolder: Identifiable, Sendable {
    let id: UUID
    let title: String
    let directory: String

    @concurrent static func needingAssociation(_ candidates: [Self]) async -> [Self] {
        candidates.filter { entry in
            guard !Task.isCancelled else { return false }
            guard !entry.directory.isEmpty, let root = try? WorkFiles.scanURL(for: entry.directory),
                  (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return true }
            return false
        }
    }
}

private struct SourceArtworkCleanupPreview: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @State private var results: [SourceArtworkCopyCheck.Result]?
    @State private var failed = false
    @State private var confirming = false
    @State private var shrinking = false
    @State private var report: String?

    var body: some View {
        List {
            if failed {
                Text("暂时无法读取作品档案。")
            } else if let results {
                Section {
                    LabeledContent("匹配的副本", value: "\(results.reduce(0) { $0 + $1.count }) 张")
                    LabeledContent("副本原始大小", value: size(results.reduce(0) { $0 + $1.bytes }))
                }
                if !results.isEmpty {
                    Button("清理高清副本") { confirming = true }
                }
                Section("作品") {
                    if results.isEmpty { Text("没有找到与来源文件完全一致的副本。") }
                    ForEach(results) { result in
                        LabeledContent(result.title, value: "\(result.count) 张 · \(size(result.bytes))")
                    }
                }
            } else {
                ProgressView("正在核对图片副本…")
            }
        }
        .collectionManagementStyle(theme)
        .styledNavigationTitle("核对图片副本")
        .task { await load() }
        .disabled(shrinking)
        .overlay {
            if shrinking { ProgressView("正在缩小副本…").padding(adaptive.visual(16)).homeGlass() }
        }
        .confirmationDialog("清理已匹配的高清副本？", isPresented: $confirming, titleVisibility: .visible) {
            Button("替换为小预览", role: .destructive) { Task { await shrink() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("App 内匹配的高清副本将换成小预览。原文件夹里的图片会保留，删掉媒体后仍能查看预览。")
        }
        .alert("图片副本", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            Button("完成", role: .cancel) {}
        } message: {
            Text(report ?? "")
        }
    }

    private func load() async {
        do {
            let works = try context.fetch(FetchDescriptor<Work>())
            let inputs = works.map {
                SourceArtworkCopyCheck.Input(id: $0.id, title: $0.displayTitle,
                                             directory: $0.mediaDirectory, archive: $0.overviewArchive)
            }
            let preview = await SourceArtworkCopyCheck.inspect(inputs)
            if !Task.isCancelled { results = preview }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func shrink() async {
        guard !shrinking, let results else { return }
        shrinking = true
        defer { shrinking = false }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ArtworkPreviews-" + UUID().uuidString)
        StorageStagingActivity.begin(directory)
        defer { StorageStagingActivity.end(directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        } catch {
            report = "无法创建预览，图片未更改。"
            return
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        var count = 0
        var bytes: Int64 = 0
        var failures = 0
        for result in results {
            let id = result.id
            let request = FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })
            guard let work = try? context.fetch(request).first,
                  work.overviewArchive == result.archive, work.mediaDirectory == result.directory else {
                failures += result.count
                continue
            }
            let input = SourceArtworkCopyCheck.Input(id: id, title: work.displayTitle,
                                                     directory: work.mediaDirectory, archive: work.overviewArchive)
            var changed = false
            for candidate in result.candidates {
                let preparation = await SourceArtworkCopyCheck.prepare(candidate, input: input, in: directory)
                switch preparation {
                case .skipped: continue
                case .failure: failures += 1
                case .ready(let preview):
                    defer { try? FileManager.default.removeItem(at: preview.staged) }
                    guard !work.isDeleted, work.overviewArchive == input.archive, work.mediaDirectory == input.directory,
                          let target = try? SourceArtworkCopyCheck.archiveURL(for: candidate.image),
                          preview.original == (try? SourceArtworkCopyCheck.FileVersion(target)) else {
                        failures += 1
                        continue
                    }
                    // 同卷原子替换：失败时原档案图仍留在原路径。
                    if rename(preview.staged.path, target.path) == 0 {
                        changed = true
                        count += 1
                        bytes += Int64(preview.original.size - preview.size)
                    } else {
                        failures += 1
                    }
                }
            }
            if changed { MediaContentChanges.shared.publish(work, kinds: .artwork) }
        }
        let suffix = failures == 0 ? "" : "另有 \(failures) 张未能替换。"
        report = (count == 0 ? "没有可进一步缩小的匹配副本。" : "已保留 \(count) 张小预览，释放 \(size(bytes))。") + suffix
        await load()
    }

    private func size(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private nonisolated enum SourceArtworkCopyCheck {
    struct Input: Sendable {
        let id: UUID
        let title: String
        let directory: String
        let archive: Data?
    }

    struct Candidate: Sendable {
        let image: ArchivedWorkImage
        let paths: [String]
        let original: FileVersion
    }

    struct FileVersion: Equatable, Sendable {
        let size: Int
        let modified: Date
        let changed: Date

        init(_ url: URL) throws {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                            .contentModificationDateKey, .attributeModificationDateKey]
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, let modified = values.contentModificationDate,
                  let changed = values.attributeModificationDate else { throw CocoaError(.fileReadCorruptFile) }
            self.size = size
            self.modified = modified
            self.changed = changed
        }
    }

    struct Result: Identifiable, Sendable {
        let id: UUID
        let title: String
        let archive: Data?
        let directory: String
        let candidates: [Candidate]
        var count: Int { candidates.count }
        var bytes: Int64 { candidates.reduce(0) { $0 + Int64($1.original.size) } }
    }

    struct Preview: Sendable {
        let staged: URL
        let size: Int
        let original: FileVersion
    }

    enum Preparation: Sendable {
        case skipped, failure, ready(Preview)
    }

    static func archiveURL(for image: ArchivedWorkImage) throws -> URL {
        guard image.valid else { throw BackupError.unsafePath }
        return try BackupArchive.safeURL("Works/\(image.owner.uuidString)/Images/\(image.filename)", in: ArchiveAssets.root())
    }

    @concurrent static func prepare(_ candidate: Candidate, input: Input, in directory: URL) async -> Preparation {
        do {
            try Task.checkCancellation()
            let target = try archiveURL(for: candidate.image)
            let root = try WorkFiles.scanURL(for: input.directory)
            guard candidate.original == (try? FileVersion(target)),
                  matches(target, size: candidate.original.size, paths: candidate.paths, root: root) else { return .failure }
            guard let staged = try BackupArchive.previewImage(target, in: directory, keepFormat: true,
                                                               stillOnly: true) else { return .skipped }
            let version = try FileVersion(staged)
            return .ready(Preview(staged: staged, size: version.size, original: candidate.original))
        } catch { return .failure }
    }

    @concurrent static func inspect(_ inputs: [Input]) async -> [Result] {
        inputs.compactMap { input in
            guard !Task.isCancelled else { return nil }
            return inspectWork(input)
        }.sorted { $0.bytes > $1.bytes }
    }

    private static func inspectWork(_ input: Input) -> Result? {
        guard !input.directory.isEmpty, let archive = WorkMetadataArchive.read(input.archive),
              let root = try? WorkFiles.scanURL(for: input.directory) else { return nil }
        var references: [String: (image: ArchivedWorkImage, paths: [String?])] = [:]
        func record(_ image: ArchivedWorkImage, path: String?) {
            guard image.owner == input.id else { return }
            references[image.filename, default: (image, [])].paths.append(path)
        }
        if let cover = archive.coverImage {
            record(cover, path: archive.imagePaths?["cover"] ?? archive.defaultCoverPath)
        }
        for (role, image) in archive.roleImages ?? [:] {
            record(image, path: archive.imagePaths?[role])
        }
        let documents = Set((archive.documentImages ?? [:]).values.map(\.filename))
        let indexedImages = (archive.mediaFiles ?? []).filter { path in
            BackupManifest.safePath(path) &&
                ArchiveAssets.imageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
        }
        var candidates: [Candidate] = []
        for (image, paths) in references.values where !documents.contains(image.filename) {
            if Task.isCancelled { return nil }
            guard let archived = try? archiveURL(for: image),
                  let original = try? FileVersion(archived) else { continue }
            let knownPaths = paths.compactMap { $0 }
            if knownPaths.count == paths.count,
               matches(archived, size: original.size, paths: knownPaths, root: root) {
                candidates.append(Candidate(image: image, paths: knownPaths, original: original))
            } else if let exact = indexedImages.first(where: {
                !Task.isCancelled && matches(archived, size: original.size, paths: [$0], root: root)
            }) {
                // 旧档案有高清副本但未保存源图路径时，只用实际文件内容确认。
                candidates.append(Candidate(image: image, paths: [exact], original: original))
            }
        }
        return candidates.isEmpty ? nil : Result(id: input.id, title: input.title, archive: input.archive,
                                                directory: input.directory, candidates: candidates)
    }

    private static func matches(_ archived: URL, size: Int, paths: [String], root: URL) -> Bool {
        paths.allSatisfy { path in
            guard let source = try? BackupArchive.safeURL(path, in: root), source != archived,
                  (try? FileVersion(source).size) == size else { return false }
            return FileManager.default.contentsEqual(atPath: archived.path, andPath: source.path)
        }
    }
}

/// 注册发生在建目录之前；移除与清理共用锁，避免清理正在下载、预览或导出的目录。
nonisolated enum StorageStagingActivity {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var paths = Set<String>()
    }
    private static let state = State()
    // 暂存名带随机 UUID；按名称保护可兼容 /tmp、/private/tmp 及 App 容器路径别名。
    private static func key(_ url: URL) -> String { url.lastPathComponent }
    static func begin(_ url: URL) {
        state.lock.lock(); defer { state.lock.unlock() }
        state.paths.insert(key(url))
    }
    static func end(_ url: URL) {
        state.lock.lock(); defer { state.lock.unlock() }
        state.paths.remove(key(url))
    }
    static func discard(_ url: URL) {
        state.lock.lock(); defer { state.lock.unlock() }
        try? FileManager.default.removeItem(at: url)
        state.paths.remove(key(url))
    }
    static func removeIfInactive(_ url: URL) throws -> Bool {
        state.lock.lock(); defer { state.lock.unlock() }
        guard !state.paths.contains(key(url)) else { return false }
        try FileManager.default.removeItem(at: url)
        return true
    }
}
