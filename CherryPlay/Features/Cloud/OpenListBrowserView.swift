import SwiftUI
import SwiftData

struct OpenListBrowserView: View {
    @Environment(\.appLayout) private var adaptive
    enum Mode { case associate, download }
    let connection: OpenListConnection
    @State private var path: [String]
    var targetWork: Work?
    var mode: Mode = .associate
    var onAssociated: ((Work) -> Void)?
    var onImportFinished: (() -> Void)?
    private let opensAtSavedParent: Bool
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var selection: OpenListSelection
    @State private var selectedFolder: [String]?
    @State private var linkedWork: Work?
    @State private var showingLink = false
    private struct BatchRequest: Identifiable {
        let id = UUID()
        let scope: OpenListImportScope?
    }
    @State private var batchRequest: BatchRequest?
    @State private var entries: [OpenListEntry]?
    @State private var loading = false
    @State private var downloading = false
    @State private var task: Task<Void, Never>?
    @State private var downloadTask: Task<Void, Never>?
    @State private var error: String?
    @State private var status: String?
    init(connection: OpenListConnection, path: [String] = [], targetWork: Work? = nil, mode: Mode = .associate,
         onAssociated: ((Work) -> Void)? = nil, onImportFinished: (() -> Void)? = nil, selection: OpenListSelection? = nil, selectedFolder: [String]? = nil,
         opensAtSavedParent: Bool = false) {
        self.connection = connection; self.targetWork = targetWork; self.mode = mode; self.onAssociated = onAssociated; self.onImportFinished = onImportFinished
        self.opensAtSavedParent = opensAtSavedParent
        _path = State(initialValue: path)
        _selection = State(initialValue: selection ?? OpenListSelection())
        _selectedFolder = State(initialValue: selectedFolder)
    }
    private var globalAssociation: Bool { mode == .associate && targetWork == nil }
    private var selectedScope: OpenListImportScope {
        OpenListImportScope(rules: selection.rules.values.filter { $0.entry.isDirectory }.map {
            .init(folder: $0.entry.path, selected: $0.selected)
        })
    }
    private var work: Work? { targetWork ?? (mode == .download ? linkedWork : nil) }
    private var chosenFolder: [String] { selectedFolder ?? path }
    private var source: OpenListSource? {
        guard let work, let value = OpenListSource.read(work.openListSource),
              let current = try? OpenListSource(connection: connection, folder: value.folder), current == value,
              path.starts(with: value.folder) else { return nil }
        return value
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                if globalAssociation {
                    Button { batchRequest = BatchRequest(scope: nil) } label: {
                        Text("批量建档与关联").appFormFont(.body)
                            .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(loading || entries == nil)
                        .accessibilityIdentifier("openlist.browser.batch")
                }
                if globalAssociation, let entries,
                   entries.contains(where: { !$0.isDirectory && (WorkFiles.playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) || WorkPresentation.isMetadataDocument(URL(fileURLWithPath: $0.name))) }) {
                    Button { selectedFolder = nil; showingLink = true } label: {
                        Label("建档与关联当前作品", systemImage: "plus").appFormFont(.body)
                            .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("openlist.browser.currentWork")
                }
                if mode == .download, let source {
                    HStack {
                        Button {
                            selection.toggle(OpenListEntry(name: source.folder.last ?? "全部", path: source.folder, isDirectory: true, size: 0, modified: ""))
                        } label: { Label("整个作品", systemImage: selection.contains(OpenListEntry(name: "", path: source.folder, isDirectory: true, size: 0, modified: "")) ? "checkmark.circle.fill" : "circle") }
                        Spacer(); Button("清空选择") { selection.clear() }
                    }.appFormFont(.note).buttonStyle(.plain)
                }
                if let linkedWork, targetWork == nil {
                    NavigationLink(value: LibraryRoute.work(linkedWork.id)) {
                        Text("打开对应作品").appFormFont(.body).frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("openlist.browser.openWork")
                }
                if loading { ProgressView("正在读取文件夹…").appFormFont(.note) }
                if let error { caption(error).accessibilityIdentifier("openlist.browser.error") }
                if let status { caption(status).accessibilityIdentifier("openlist.browser.status") }
                if let entries {
                    if entries.isEmpty { Text("文件夹为空").appFormFont(.body).frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(20)).background { HomeSettingsCardSurface(radius: 12) } }
                    else {
                        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                            HStack {
                                caption("文件夹与文件 · \(entries.count) 项"); Spacer()
                                if mode == .download { Button("全选本层") { selection.select(entries) }.appFormFont(.note) }
                                else if targetWork == nil {
                                    Button(selection.count == 0 ? "全选目录" : "清空选择") {
                                        if selection.count == 0 { selection.select(entries.filter(\.isDirectory)) }
                                        else { selection.clear() }
                                    }.appFormFont(.note).accessibilityIdentifier("openlist.browser.selectAll")
                                }
                            }
                            LazyVStack(spacing: 0) {
                                ForEach(entries) { entry in
                                    entryRow(entry).disabled(downloading)
                                    if entry.id != entries.last?.id { Divider().padding(.leading, 48).padding(.trailing, adaptive.visual(10)) }
                                }
                            }.background(theme.editorSurface, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                        }
                    }
                }
            }.padding(adaptive.visual(20)).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity).playbackContentPadding()
        }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle(mode == .download ? "下载文件" : targetWork == nil ? "OpenList" : "在线目录").navigationBarBackButtonHidden()
            .toolbar {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { leadingActions }.sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .topBarTrailing) { trailingActions }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { leadingActions }
                    ToolbarItem(placement: .topBarTrailing) { trailingActions }
                }
            }
            .sheet(isPresented: $showingLink) {
                if let targetWork {
                    OpenListWorkSyncSheet(work: targetWork, connection: connection, folder: chosenFolder) { onAssociated?(targetWork) }
                } else {
                    OpenListWorkLinkSheet(connection: connection, folder: chosenFolder, onLinked: { work in
                        linkedWork = work; selection.clear(); onAssociated?(work); onImportFinished?()
                    }, rootEntries: chosenFolder == path ? entries : nil)
                }
            }
            .sheet(item: $batchRequest) { request in
                OpenListBatchImportSheet(connection: connection, folder: path, onFinished: {
                    batchRequest = nil; selection.clear(); onImportFinished?()
                }, scope: request.scope)
            }
            .task { if entries == nil && !loading { load() } }
            .onDisappear { task?.cancel(); downloadTask?.cancel() }
    }
    private var leadingActions: some View {
        let canGoToParent = opensAtSavedParent && !path.isEmpty
        return HStack(spacing: adaptive.visual(8)) {
            Button {
                task?.cancel()
                if canGoToParent {
                    path.removeLast()
                    selectedFolder = nil
                    entries = nil
                    loading = false
                    load()
                } else {
                    downloadTask?.cancel()
                    dismiss()
                }
            } label: { RosterToolIcon(symbol: "chevron.left", pageAction: true) }
                .accessibilityLabel(canGoToParent ? "返回上一级文件夹" : "返回")
                .accessibilityIdentifier(canGoToParent ? "openlist.browser.parent" : "openlist.browser.back")
            if let onImportFinished {
                Button(action: onImportFinished) { RosterToolIcon(symbol: "xmark", pageAction: true) }
                    .accessibilityLabel("结束导入并返回首页").accessibilityIdentifier("openlist.browser.finish")
            }
        }.buttonStyle(.plain)
    }
    private var trailingActions: some View {
        HStack(spacing: adaptive.visual(8)) {
            Button {
                if mode == .download {
                    if downloading { downloadTask?.cancel() }
                    else if let work, let source { download(work: work, source: source) }
                } else if globalAssociation {
                    batchRequest = BatchRequest(scope: selectedScope)
                } else { showingLink = true }
            } label: { RosterToolIcon(symbol: downloading ? "xmark" : "checkmark", pageAction: true) }
                .disabled(mode == .download ? ((selection.count == 0 && !downloading) || loading || source == nil) : (loading || entries == nil || (globalAssociation && selection.count == 0)))
                .accessibilityLabel(mode == .download ? (downloading ? "取消下载" : "下载所选 · \(selection.count)") : globalAssociation ? "扫描所选目录 · \(selectedScope.roots.count) 个" : (selectedFolder == nil ? "关联当前文件夹" : "关联所选文件夹"))
                .accessibilityIdentifier(mode == .download ? "openlist.browser.download" : "openlist.browser.associate")
            Button { if loading { task?.cancel() } else { load(refresh: true) } } label: { RosterToolIcon(symbol: loading ? "xmark" : "arrow.clockwise", pageAction: true) }
                .disabled(downloading).accessibilityLabel(loading ? "取消读取" : "刷新目录")
        }.buttonStyle(.plain)
    }
    private func caption(_ text: String) -> some View {
        Text(text).appFormFont(.note).foregroundStyle(theme.palette.secondaryText).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func entryRow(_ entry: OpenListEntry) -> some View {
        HStack(spacing: 0) {
            if entry.isDirectory {
                NavigationLink { [connection, path = entry.path, work, mode, onAssociated, onImportFinished, selection] in
                    OpenListBrowserView(connection: connection, path: path, targetWork: work, mode: mode,
                        onAssociated: onAssociated, onImportFinished: onImportFinished, selection: selection)
                } label: { row(entry) }.buttonStyle(.plain).accessibilityIdentifier("openlist.folder." + entry.id)
            } else if (entry.name as NSString).pathExtension.lowercased() == "zip" {
                NavigationLink {
                    OpenListZIPView(client: OpenListClient(connection: connection), archive: entry)
                } label: { row(entry) }.buttonStyle(.plain).accessibilityIdentifier("openlist.zip." + entry.id)
            } else if mode == .download, source != nil, WorkFiles.playableExtensions.contains((entry.name as NSString).pathExtension.lowercased()) {
                Button { listen(entry) } label: { row(entry) }.buttonStyle(.plain).accessibilityIdentifier("openlist.play." + entry.id)
            } else { row(entry) }
            if mode == .download || entry.isDirectory {
                let multi = mode == .download || globalAssociation
                let selected = multi ? selection.contains(entry) : selectedFolder == entry.path
                Button {
                    if multi { selection.toggle(entry) }
                    else { selectedFolder = selectedFolder == entry.path ? nil : entry.path }
                } label: {
                    WorkMediaFileSelectionMark(selected: selected, mixed: multi && selection.mixed(entry))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel((entry.isDirectory ? "选择目录：" : "选择：") + entry.name)
                    .accessibilityValue(selected ? "已选" : "未选")
                    .accessibilityIdentifier((mode == .download ? "openlist.select." : "openlist.choose.") + entry.id)
            }
        }.padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(8))
    }
    private func row(_ entry: OpenListEntry) -> some View {
        WorkMediaFileRowContent(name: entry.name,
            symbol: entry.isDirectory ? "folder" : WorkFiles.playableExtensions.contains((entry.name as NSString).pathExtension.lowercased()) ? "music.note" : "doc",
            detail: entry.isDirectory ? "文件夹" : WorkMediaUsage.sizeLabel(entry.size))
    }
    private func listen(_ entry: OpenListEntry) {
        guard let work, let source else { return }
        let remoteTracks = work.sourceTracks.filter { OpenListFile.read($0.openListFile)?.source == source && $0.openListAvailable }
        guard let track = remoteTracks.first(where: { OpenListFile.read($0.openListFile)?.entry == entry }) else {
            error = "请先更新在线目录。"; return
        }
        Task {
            do {
                let content = try await TrackStore.loadPresentation(for: work, context: context, selectedTracks: remoteTracks)
                _ = player.play(track: track, cover: content.overview.cover, queue: PlaybackQueueItem.items(for: work, presentation: content, selectedTracks: remoteTracks))
                status = "正在准备在线收听…"
            } catch { self.error = error.localizedDescription }
        }
    }
    private func download(work: Work, source: OpenListSource) {
        downloading = true; error = nil
        downloadTask = Task {
            defer { downloading = false }
            do {
                try await OpenListSelectedDownload.run(selection: selection, connection: connection, source: source, work: work, context: context) { status = $0 }
                selection.clear(); status = "已保存到这部作品的本地媒体，当前来源保持不变。"
            } catch is CancellationError { status = "已取消下载，未完成的临时文件已清理。" }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    private func load(refresh: Bool = false) {
        guard !loading && !downloading else { return }
        let requestedPath = path
        loading = true; error = nil
        task = Task {
            defer { if path == requestedPath { loading = false } }
            do {
                let result = try await OpenListClient(connection: connection).list(path: requestedPath, refresh: refresh)
                try Task.checkCancellation()
                let firstLoad = entries == nil
                entries = result
                if firstLoad, mode == .associate, selectedFolder == nil, let targetWork,
                   let code = WorkSalesIdentityStore.identity(for: targetWork)?.code,
                   !ZIPImportPreview.filenameCodes(path.last ?? "").contains(code) {
                    let matcher = Task.detached(priority: .userInitiated) {
                        var matches: [OpenListEntry] = []
                        for (offset, entry) in result.enumerated() {
                            if offset % 64 == 0 { try Task.checkCancellation() }
                            if entry.isDirectory && ZIPImportPreview.filenameCodes(entry.name).contains(code) { matches.append(entry) }
                            if matches.count > 1 { break }
                        }
                        return matches
                    }
                    let matches = try await withTaskCancellationHandler { try await matcher.value } onCancel: { matcher.cancel() }
                    try Task.checkCancellation()
                    if matches.count == 1 { selectedFolder = matches[0].path }
                }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
