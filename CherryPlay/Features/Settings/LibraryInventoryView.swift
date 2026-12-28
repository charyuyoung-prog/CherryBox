import SwiftUI
import SwiftData
import UIKit

struct LibraryInventoryView: View {
    @Environment(\.appLayout) private var adaptive
    var targetWork: Work? = nil
    var presentedAsSheet = false
    var initialRecordResult: InventoryWorkResult? = nil
    var onRecordResultChanged: ((InventoryWorkResult) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(PlaybackStore.self) private var player
    @State private var selectedStatus: ResultStatus?
    @State private var results: [InventoryWorkResult] = []
    @State private var busy = false
    @State private var status = ""
    @State private var operation: Task<Void, Never>?
    @State private var error: String?
    @State private var feedback: String?
    @State private var review: FileReviewRequest?
    @State private var association: AssociationRequest?
    @State private var refreshAfterAssociation: AssociationRequest?
    @State private var deletions: [UUID: Work] = [:]
    @State private var matchWorks: [Work] = []
    @State private var recordCover: URL?
    @State private var recordContributors = ""
    @State private var recordModifiedDates: [UUID: [UUID: Date]] = [:]
    @State private var matchRecords: [UUID: [UUID: TrackRecordDisplay]] = [:]
    @State private var matchingID: UUID?
    @State private var recordRequest: RecordRequest?
    @State private var matchOptions: MatchOptions?
    @State private var matchChoice: String?
    @State private var syncRecordTitle = false
    @State private var matchInheritance: TrackRecordInheritance = .inherit
    @State private var recordSource: RecordSource = .local
    @State private var showingRecordSort = false

    private enum ResultStatus: String, CaseIterable {
        case added = "有新增"
        case missing = "部分缺失"
        case folderMissing = "文件夹找不到"
        case changed = "同路径有变化"
        case failed = "扫描失败"

        func matches(_ result: InventoryWorkResult) -> Bool {
            switch self {
            case .added: !result.added.isEmpty || !result.addedFiles.isEmpty || !result.pendingAudio.isEmpty
            case .missing: !result.scanFailed && !result.folderMissing && result.missingFileCount > 0
            case .folderMissing: result.folderMissing
            case .changed: !result.changed.isEmpty
            case .failed: result.scanFailed
            }
        }
    }

    private enum RecordSource: String, CaseIterable {
        case local = "本地"
        case online = "在线"
    }

    private enum RecordSort: String, CaseIterable {
        case name = "名称"
        case format = "文件格式"
        case modified = "最近修改"
        case added = "最近添加"

        var prefersAscending: Bool { self == .name || self == .format }
    }

    @State private var recordSort: RecordSort = .name
    @State private var recordAscending = true
    @State private var matchError: String?
    @State private var drafts: [MatchDraft] = []
    @State private var confirmsMatches = false
    @State private var showsNoRecordChanges = false
    @State private var matchConfirmation = ""
    @State private var renaming: RecordRequest?
    @State private var renameText = ""
    @State private var confirmsRename = false
    @State private var renamedRecords: [UUID: RecordRename] = [:]
    private enum RecordAction { case syncTitle, delete }
    @State private var selectedRecordAction: RecordAction?
    @State private var titleSyncAvailableFor: UUID?
    @State private var pendingTitleSyncs: [UUID: RecordRequest] = [:]

    private struct RecordRename {
        let request: RecordRequest
        let title: String
    }

    private var pendingRecordCount: Int { drafts.count + deletions.count + renamedRecords.count + pendingTitleSyncs.count }


    private struct MatchDraft {
        let work: Work
        let trackID: UUID
        let options: MatchOptions
        let path: String
        let absorbedID: UUID?
        let recordMode: TrackRecordInheritance
        let recordTitle: String?

        var filename: String { options.linkNames[path] ?? (path as NSString).lastPathComponent }
    }

    private enum MatchFolder: Equatable {
        case link
        case local(URL)
        case online(OpenListSource)
    }

    private struct RecordRequest: Identifiable {
        let work: Work
        let track: Track
        var id: UUID { track.id }
    }

    private struct RecordFolder: Hashable {
        let source: OpenListSource?
        let path: String

        var title: String {
            let sourceName = source == nil ? "本地" : "在线"
            let components = [source?.folder.last, path.isEmpty ? nil : path].compactMap { $0 }
            return ([sourceName] + components).joined(separator: " · ")
        }
    }

    private struct RecordDestination: Identifiable {
        let work: Work
        let result: InventoryWorkResult
        var id: UUID { result.id }
    }
    @State private var recordDestination: RecordDestination?

    private struct FileReviewRequest: Identifiable {
        let id = UUID()
        let work: Work
        let stamp: LibraryInventoryScan.Stamp
    }

    private struct AssociationRequest: Identifiable {
        let id = UUID()
        let work: Work
        let source: URL?
    }

    private enum MatchOptions {
        case link([String: String])

        var linkNames: [String: String] {
            if case .link(let names) = self { return names }
            return [:]
        }

        var isLink: Bool {
            if case .link = self { return true }
            return false
        }

        case local(WorkFolderAssociation.Preview)
        case online(OpenListSource, LibraryInventoryScan.MissingFile, [String], Set<String>, currentPath: String?)

        var folder: MatchFolder {
            switch self {
            case .link: .link
            case .local(let preview): .local(preview.canonical)
            case .online(let source, _, _, _, _): .online(source)
            }
        }

        var paths: [String] {
            switch self {
            case .link(let names): names.keys.sorted { (names[$0] ?? $0).localizedStandardCompare(names[$1] ?? $1) == .orderedAscending }
            case .local(let preview): preview.audio
            case .online(_, _, let paths, _, _): paths
            }
        }
        var currentPath: String? {
            switch self {
            case .link: nil
            case .local(let preview): preview.rows.first?.currentPath
            case .online(_, _, _, _, let path): path
            }
        }

        var reservedPaths: Set<String> {
            switch self {
            case .link: []
            case .local(let preview): preview.reservedPaths
            case .online(_, _, _, let reserved, _): reserved
            }
        }

    }

    var body: some View {
        Group {
            if targetWork == nil { filesView }
            else { recordsList }
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .styledNavigationTitle(targetWork == nil ? "媒体库存更新" : "曲目记录").navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { operation?.cancel(); dismiss() } label: {
                    PageActionSymbol(symbol: presentedAsSheet ? "xmark" : "chevron.left", nightColor: theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(presentedAsSheet ? "关闭" : "返回")
                    .accessibilityIdentifier(targetWork == nil ? "inventory.back" : "work.rescan.close")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if targetWork == nil {
                    Button { operation = Task { await scan() } } label: {
                        PageActionSymbol(symbol: "doc.text.magnifyingglass", nightColor: theme.palette.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(busy)
                    .accessibilityLabel("扫描更新")
                    .accessibilityIdentifier("inventory.scan")
                } else {
                    let count = pendingRecordCount
                    Button {
                        guard count > 0 else {
                            showsNoRecordChanges = true
                            return
                        }
                        matchConfirmation = ""
                        confirmsMatches = true
                    } label: {
                        PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText)
                            .frame(width: 44, height: 44)
                    }.disabled(busy)
                        .accessibilityLabel("最终确认")
                        .accessibilityValue("\(count) 条待保存")
                }
            }
        }
        .task {
            if let targetWork {
                if results.isEmpty, let initialRecordResult { results = [initialRecordResult] }
                prepareRecordMatching(targetWork)
            }
        }
        .onDisappear { operation?.cancel() }
        .sheet(item: $recordRequest, onDismiss: {
            titleSyncAvailableFor = nil
            selectedRecordAction = nil
            closeMatch()
        }) { request in
            recordEditor(request)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled(matchingID != nil)
        }
        .sheet(item: $recordDestination) { destination in
            LibraryNavigationStack {
                LibraryInventoryView(targetWork: destination.work, presentedAsSheet: true,
                                     initialRecordResult: destination.result, onRecordResultChanged: storeScanResult)
            }
        }
        .sheet(item: $review) { request in
            InventoryFileReviewSheet(work: request.work, stamp: request.stamp) {
                guard let index = results.firstIndex(where: { $0.id == request.work.id }) else { return }
                results[index].changedStamps.removeAll { $0.path == request.stamp.path }
                results[index].changed.removeAll { $0 == request.stamp.path }
            }
        }
        .sheet(item: $association, onDismiss: refreshAssociation) { request in
            LibraryNavigationStack {
                WorkFolderAssociationSheet(work: request.work, onSaved: {
                    refreshAfterAssociation = request
                }, providedSource: request.source)
            }
        }
        .alert("编辑条目名称", isPresented: $confirmsRename) {
            TextField("条目名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("确定") {
                let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let renaming, !title.isEmpty, title.rangeOfCharacter(from: .newlines) == nil else { return }
                renamedRecords[renaming.id] = RecordRename(request: renaming, title: title)
                self.renaming = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("当前没有修改信息", isPresented: $showsNoRecordChanges) {
            Button("好", role: .cancel) {}
        }
        .alert("保存 \(pendingRecordCount) 条记录操作", isPresented: $confirmsMatches) {
            TextField("确认", text: $matchConfirmation)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("保存") {
                guard matchConfirmation == "确认", !busy else { return }
                operation = Task { await commitMatches() }
            }
            .disabled(matchConfirmation != "确认")
        } message: {
            let keepsOldFiles = drafts.contains { draft in
                guard let currentPath = draft.options.currentPath else { return false }
                return currentPath != draft.path && draft.options.paths.contains(currentPath)
            }
            Text(keepsOldFiles ? "请输入“确认”后保存。旧文件仍在原处，重新扫描时可能成为独立音轨。" : "请输入“确认”后保存。")
        }
    }

    private var filesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                if !results.isEmpty { resultFilters }

                if busy {
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        ProgressView {
                            Text(status).appFormFont(.note).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        secondaryButton("取消扫描") { operation?.cancel() }
                    }.padding(adaptive.visual(20)).background { HomeSettingsCardSurface(radius: 12) }
                }
                if let error { note(error).textSelection(.enabled) }
                if let feedback { note(feedback) }
                resultSections
            }
            .playbackContentPadding()
            .padding([.horizontal, .bottom], 20)
            .padding(.top, adaptive.visual(4))
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    private var recordsList: some View {
        let works = matchWorks.filter { !$0.isDeleted && $0.trashedAt == nil }
        return List {
            if let targetWork {
                HStack(alignment: .center, spacing: adaptive.visual(12)) {
                    LocalArtwork(url: recordCover)
                        .frame(width: 76, height: 57)
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(10)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: adaptive.visual(5)) {
                        Text(targetWork.displayTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if !recordContributors.isEmpty {
                            Text(recordContributors)
                                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }.padding(adaptive.visual(12)).appGlass()
                    .padding(.top, adaptive.visual(4))
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            recordControls(count: works.reduce(0) { $0 + recordEntries(in: $1).count })
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            if busy { ProgressView(status).listRowBackground(Color.clear) }
            if let error { note(error).textSelection(.enabled).listRowBackground(Color.clear) }
            if let feedback { note(feedback).listRowBackground(Color.clear) }
            if works.isEmpty && !busy { note("暂无曲目记录").listRowBackground(Color.clear) }
            ForEach(works) { work in
                let missing = missingRecords(for: work)
                let tracks = displayedTracks(in: work)
                Section {
                    if tracks.isEmpty {
                        note("此范围内没有记录").listRowBackground(Color.clear)
                    }
                    ForEach(tracks) { track in
                        recordRow(track, work: work, missing: missing[track.id])
                    }
                }
            }
        }
        .listStyle(.plain)
        .listRowSpacing(6)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollContentBackground(.hidden)
    }

    private func recordControls(count: Int) -> some View {
        RosterControlsRow(keepsSingleLine: true) {
            Text("\(count) 条记录")
                .font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(1)
                .modifier(RosterSummaryFrame())
        } tools: {
            Button { showingRecordSort.toggle() } label: {
                RosterToolIcon(symbol: "arrow.up.arrow.down", subdued: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("排序")
            .accessibilityValue(recordSort.rawValue)
            .popover(isPresented: $showingRecordSort, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                CompactOptionPopover(rowCount: RecordSort.allCases.count, width: 180) {
                    ForEach(RecordSort.allCases, id: \.self) { option in
                        CompactOptionRow(title: option.rawValue, selected: recordSort == option) {
                            if recordSort != option { recordAscending = option.prefersAscending }
                            recordSort = option
                            showingRecordSort = false
                        }
                    }
                }
            }
            Button { recordAscending.toggle() } label: {
                RosterToolIcon(symbol: recordAscending ? "arrow.up" : "arrow.down", subdued: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换排序方向")
            .accessibilityValue(recordAscending ? "正序" : "倒序")
        }
    }

    private func missingRecords(for work: Work) -> [UUID: LibraryInventoryScan.MissingFile] {
        let result = results.first { $0.id == work.id && $0.canConfirmMissing }
        return Dictionary(uniqueKeysWithValues: (result?.missing ?? []).map { ($0.id, $0) })
    }

    private func recordEntries(in work: Work) -> [Track] {
        let groups = Dictionary(grouping: work.tracks.filter { !$0.isDeleted }) { $0.sharedListeningID ?? $0.id }
        return groups.values.compactMap { tracks in
            tracks.first { ($0.openListFile != nil) == work.usesOpenList } ?? tracks.first
        }
    }

    private func displayedTracks(in work: Work) -> [Track] {
        let modified = recordModifiedDates[work.id] ?? [:]
        return recordEntries(in: work).sorted { left, right in
            let leftName = filename(left, in: work)
            let rightName = filename(right, in: work)
            let order: ComparisonResult
            switch recordSort {
            case .name:
                order = leftName.localizedStandardCompare(rightName)
            case .format:
                order = (leftName as NSString).pathExtension.localizedStandardCompare((rightName as NSString).pathExtension)
            case .modified, .added:
                let a = recordSort == .modified ? modified[left.id] : left.recordAddedAt
                let b = recordSort == .modified ? modified[right.id] : right.recordAddedAt
                switch (a, b) {
                case let (a?, b?): order = a.compare(b)
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): order = .orderedSame
                }
            }
            if order != .orderedSame { return order == (recordAscending ? .orderedAscending : .orderedDescending) }
            let byName = leftName.localizedStandardCompare(rightName)
            if byName != .orderedSame { return byName == .orderedAscending }
            if left.defaultOrder != right.defaultOrder { return left.defaultOrder < right.defaultOrder }
            return left.id.uuidString < right.id.uuidString
        }
    }

    private func recordFolder(_ track: Track, in work: Work) -> RecordFolder {
        let file = OpenListFile.read(track.openListFile)
        let path = matchRecords[work.id]?[track.id]?.currentPath ?? file?.relativePath ?? track.relativePath
        return RecordFolder(source: file?.source, path: (path as NSString).deletingLastPathComponent)
    }

    private func filename(_ track: Track, in work: Work) -> String {
        matchRecords[work.id]?[track.id]?.filename ?? (track.relativePath as NSString).lastPathComponent
    }

    private func needsMatching(_ track: Track, missing: LibraryInventoryScan.MissingFile?) -> Bool {
        missing != nil || track.relativePath.isEmpty || (track.openListFile != nil && !track.openListAvailable)
    }

    private func recordRow(_ track: Track, work: Work, missing: LibraryInventoryScan.MissingFile?) -> some View {
        let stagedDeletion = deletions[track.id] != nil
        let occupied = drafts.contains { $0.absorbedID == track.id }
        return Button {
            recordSource = track.openListFile == nil ? .local : .online
            recordRequest = RecordRequest(work: work, track: track)
        } label: {
            HStack(spacing: adaptive.visual(10)) {
                let isOnline = track.openListFile != nil
                Image(systemName: isOnline ? "cloud" : "waveform")
                    .font(.footnote.weight(.medium)).foregroundStyle(theme.palette.accent)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                    let file = filename(track, in: work)
                    let record = matchRecords[work.id]?[track.id]
                    let title = renamedRecords[track.id]?.title ?? record?.recordTitle ?? record?.title
                    let showsTitle = title != nil && title != record?.defaultTitle && title != file
                    Text(showsTitle ? title ?? file : file).font(.subheadline).lineLimit(2)
                    if showsTitle { recordLabel(file) }
                    if let draft = drafts.first(where: { $0.trackID == track.id }) {
                        recordLabel("待保存 · " + draft.filename)
                    } else if stagedDeletion {
                        recordLabel("待删除")
                    } else if needsMatching(track, missing: missing) {
                        recordLabel("待匹配")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(theme.palette.secondaryText)
            }.padding(.horizontal, adaptive.visual(12)).frame(minHeight: 48)
                .background { HomeSettingsCardSurface(radius: 14) }
                .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(14)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !busy, !occupied {
                Button {
                    toggleDeletion(track, work: work)
                } label: {
                    Image(systemName: stagedDeletion ? "arrow.uturn.backward" : "trash")
                        .accessibilityLabel(stagedDeletion ? "撤销删除" : "删除记录")
                }.tint(stagedDeletion ? theme.palette.accent : .red.opacity(0.72))
                if !stagedDeletion {
                    Button {
                        renaming = RecordRequest(work: work, track: track)
                        renameText = renamedRecords[track.id]?.title ?? track.customRecordTitle ?? track.displayTitle
                        confirmsRename = true
                    } label: {
                        let ink: Color = theme == .day ? .white : theme.palette.backgroundBottom
                        let pencil = UIImage(systemName: "pencil")?.withTintColor(UIColor(ink), renderingMode: .alwaysOriginal)
                        (pencil.map { Image(uiImage: $0) } ?? Image(systemName: "pencil"))
                            .accessibilityLabel("编辑名称")
                    }.tint(theme.palette.accent)
                }
            }
        }
    }

    private func toggleDeletion(_ track: Track, work: Work) {
        if deletions.removeValue(forKey: track.id) == nil {
            drafts.removeAll { $0.trackID == track.id }
            renamedRecords.removeValue(forKey: track.id)
            pendingTitleSyncs.removeValue(forKey: track.id)
            deletions[track.id] = work
        }
    }

    private func recordEditor(_ request: RecordRequest) -> some View {
        let work = request.work
        let original = request.track
        let members = original.sharedListeningID.map { group in
            work.tracks.filter { !$0.isDeleted && $0.sharedListeningID == group }
        } ?? [original]
        let track = members.first { ($0.openListFile != nil) == (recordSource == .online) } ?? original
        let isMatching = matchingID == track.id
        let draft = drafts.first { $0.trackID == track.id }
        let stagedDeletion = deletions[track.id] != nil
        let occupied = drafts.contains { $0.absorbedID == track.id }
        let online = OpenListFile.read(track.openListFile)
        let recordedSource: RecordSource = online == nil ? .local : .online
        let canReplace = work.usesOpenList
            ? online?.source == OpenListSource.read(work.openListSource) && online != nil
            : track.openListFile == nil
        return LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                    DetailCategoryBar(options: RecordSource.allCases, selection: $recordSource) { $0.rawValue }
                        .disabled(isMatching)
                    let folder = recordFolder(track, in: work)
                    VStack(alignment: .leading, spacing: adaptive.visual(6)) {
                        let name = filename(track, in: work)
                        Text(name).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                        Label(folder.title, systemImage: online == nil ? "folder" : "cloud")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(adaptive.visual(14))
                    .background {
                        HomeSettingsCardSurface(radius: 12)
                            .overlay {
                                RoundedRectangle(cornerRadius: adaptive.visual(12))
                                    .fill(theme.palette.accent.opacity(0.12))
                            }
                    }
                    if isMatching {
                        if busy { ProgressView("正在读取文件") }
                        if let options = matchOptions {
                            if !options.isLink && !options.paths.isEmpty {
                                Picker("记录处理", selection: $matchInheritance) {
                                    ForEach(TrackRecordInheritance.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .controlSize(.small)
                                .frame(maxWidth: .infinity)
                                .accessibilityHint(matchInheritance.explanation)
                            }
                            if !options.isLink && !options.paths.isEmpty {
                                Toggle("用所选文件名更新条目名称", isOn: $syncRecordTitle)
                                    .font(.footnote)
                            }
                            matchFields(options, trackID: track.id)
                        }
                        if let matchError { note(matchError) }
                    } else {
                        if recordSource != recordedSource {
                            let path = recordSource == .local ? work.mediaDirectory : OpenListSource.read(work.openListSource)?.folder.joined(separator: "/") ?? ""
                            VStack(alignment: .leading, spacing: adaptive.visual(6)) {
                                Label(recordSource == .local ? "本地音源" : "OpenList 音源",
                                      systemImage: recordSource == .local ? "folder" : "cloud").font(.subheadline.weight(.semibold))
                                if !path.isEmpty {
                                    recordLabel(recordSource == .local ? (path as NSString).lastPathComponent : path)
                                }
                                if let draft, draft.options.isLink {
                                    recordLabel("待关联 · " + draft.filename)
                                    Button("撤销暂存") { drafts.removeAll { $0.trackID == track.id } }
                                        .buttonStyle(.plain).foregroundStyle(theme.palette.accent)
                                } else {
                                    note("这条曲目还没有关联此来源的文件。")
                                    Button {
                                        matchingID = track.id
                                        let candidates = work.tracks.filter {
                                            isLinkCandidate($0, in: work, online: recordSource == .online)
                                        }
                                        matchOptions = .link(Dictionary(uniqueKeysWithValues: candidates.map {
                                            ($0.id.uuidString, filename($0, in: work))
                                        }))
                                    } label: {
                                        recordActionRow("关联文件", symbol: "link")
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(stagedDeletion || occupied || draft != nil)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(14))
                                .background { HomeSettingsCardSurface(radius: 12) }
                        } else {
                        HStack(spacing: adaptive.visual(24)) {
                            recordMetric("累计收听", value: ListeningStatistics.time(members.reduce(0) { $0 + $1.playbackSeconds }))
                            if track.listeningPosition > 0 {
                                recordMetric("续播位置", value: ListeningStatistics.time(track.listeningPosition))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(adaptive.visual(14)).background { HomeSettingsCardSurface(radius: 12) }
                        if missingRecords(for: work)[track.id] != nil { recordLabel("文件缺失") }
                        if let draft { recordLabel("待保存 · " + draft.filename + (draft.options.isLink ? "" : " · " + draft.recordMode.rawValue)) }
                        if canReplace {
                            Button {
                                matchInheritance = draft?.recordMode ?? .inherit
                                matchingID = track.id
                                operation = Task { await loadMatch(track, work: work) }
                            } label: {
                                Text(draft == nil ? "替换文件" : "更改替换")
                                    .appFormFont(.body)
                                    .foregroundStyle(theme == .day ? Color.white : theme.palette.backgroundBottom)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(theme.palette.accent, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(stagedDeletion || occupied || draft?.options.isLink == true
                                      || pendingTitleSyncs[track.id] != nil || selectedRecordAction != nil)
                        }
                        VStack(spacing: 0) {
                            if titleSyncAvailableFor == track.id || pendingTitleSyncs[track.id] != nil {
                                let pending = pendingTitleSyncs[track.id] != nil
                                Button {
                                    selectedRecordAction = selectedRecordAction == .syncTitle ? nil : .syncTitle
                                } label: {
                                    recordActionRow(pending ? "撤销名称同步" : "将条目名称用于当前曲目",
                                                    symbol: pending ? "arrow.uturn.backward" : "arrow.triangle.2.circlepath",
                                                    selected: selectedRecordAction == .syncTitle)
                                }.disabled(stagedDeletion || occupied || draft != nil)
                                Divider()
                            }
                            if !canReplace {
                                note(online == nil ? "切换到本地来源后可替换文件。" : "切换到这条记录的 OpenList 来源后可替换文件。")
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, adaptive.visual(10))
                                Divider()
                            }
                            if draft != nil {
                                Button { drafts.removeAll { $0.trackID == track.id } } label: {
                                    recordActionRow("撤销暂存", symbol: "arrow.uturn.backward")
                                }
                                Divider()
                            }
                            Button {
                                selectedRecordAction = selectedRecordAction == .delete ? nil : .delete
                            } label: {
                                recordActionRow(stagedDeletion ? "撤销删除" : "删除记录",
                                                symbol: stagedDeletion ? "arrow.uturn.backward" : "trash",
                                                destructive: !stagedDeletion, selected: selectedRecordAction == .delete)
                            }.disabled(occupied)
                        }.buttonStyle(.plain).padding(.horizontal, adaptive.visual(14))
                            .background { HomeSettingsCardSurface(radius: 12) }
                        }
                    }
                }.padding(adaptive.visual(20)).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }
            .onChange(of: recordSource) { _, _ in selectedRecordAction = nil }
            .task(id: track.id) {
                titleSyncAvailableFor = canApplyRecordTitle(to: track, in: work) ? track.id : nil
            }
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .styledNavigationTitle("音轨选项")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if isMatching { closeMatch() }
                        else { recordRequest = nil }
                    } label: {
                        PageActionSymbol(symbol: isMatching ? "chevron.left" : "xmark", nightColor: theme.palette.primaryText)
                            .frame(width: 44, height: 44)
                    }.disabled(busy).accessibilityLabel(isMatching ? "返回" : "关闭")
                }
                if isMatching || selectedRecordAction != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            if isMatching {
                                guard let matchChoice, let options = matchOptions else { return }
                                stageMatch(options, path: matchChoice, track: track, work: work)
                            } else {
                                switch selectedRecordAction {
                                case .delete:
                                    toggleDeletion(track, work: work)
                                case .syncTitle:
                                    if pendingTitleSyncs.removeValue(forKey: track.id) == nil {
                                        pendingTitleSyncs[track.id] = RecordRequest(work: work, track: track)
                                    }
                                case nil: return
                                }
                                selectedRecordAction = nil
                                recordRequest = nil
                            }
                        } label: {
                            PageActionSymbol(symbol: "checkmark", nightColor: theme.palette.primaryText)
                                .frame(width: 44, height: 44)
                        }
                        .disabled(busy || (isMatching && matchChoice == nil))
                        .accessibilityLabel(isMatching ? "确认替换" : "确认音轨操作")
                    }
                }
            }
        }
    }

    private func canApplyRecordTitle(to track: Track, in work: Work) -> Bool {
        guard !track.isDeleted, !work.isDeleted, work.trashedAt == nil,
              !track.relativePath.isEmpty, WorkVisibility.allowsAudio(path: track.relativePath, in: work),
              !WorkAudioManagementStore.excludedPaths(for: work).contains(track.relativePath) else { return false }
        if work.usesOpenList {
            guard let file = OpenListFile.read(track.openListFile), track.openListAvailable else { return false }
            return file.source == OpenListSource.read(work.openListSource)
        }
        guard track.openListFile == nil, !work.mediaDirectory.isEmpty,
              let root = try? WorkFiles.url(for: work.mediaDirectory) else { return false }
        let mappings = WorkMetadataArchive.read(work.overviewArchive)?.audioFilePaths ?? [:]
        guard mappings[track.relativePath] != "",
              let url = try? WorkFiles.audioFileURL(path: track.relativePath, id: track.id, mappings: mappings, in: root)
        else { return false }
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private func recordMetric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(4)) {
            recordLabel(label)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
    }

    private func recordActionRow(_ title: String, symbol: String, destructive: Bool = false, selected: Bool? = nil) -> some View {
        HStack(spacing: adaptive.visual(10)) {
            SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: 18, iconSize: 18, iconWeight: .medium)
            Spacer()
            if let selected {
                WorkMediaFileSelectionMark(selected: selected).accessibilityHidden(true)
            } else if !destructive {
                Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .foregroundStyle(destructive ? Color.red : theme.palette.primaryText)
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    @ViewBuilder private func matchFields(_ options: MatchOptions, trackID: UUID) -> some View {
        let candidates = options.paths
        if candidates.isEmpty {
            note(options.isLink ? "此来源没有可关联的已扫描音轨" : "没有可替换的文件")
        } else {
            LazyVStack(spacing: adaptive.visual(AppLayout.browserRowSpacing)) {
                ForEach(candidates, id: \.self) { path in
                    let reserved = isReserved(path, in: options, except: trackID)
                    let folder = (path as NSString).deletingLastPathComponent
                    let detail = options.isLink ? "" : (folder.isEmpty ? "根目录" : folder)
                    Button { matchChoice = path } label: {
                        WorkMediaFileRowContent(
                            name: options.linkNames[path] ?? (path as NSString).lastPathComponent,
                            symbol: "waveform",
                            detail: reserved ? detail + " · 已匹配" : detail,
                            selected: reserved ? nil : matchChoice == path,
                            nameFont: .system(size: 15)
                        )
                        .padding(.horizontal, adaptive.visual(12)).padding(.vertical, adaptive.visual(6))
                        .background { HomeSettingsCardSurface(radius: 14) }
                    }.buttonStyle(.plain).disabled(reserved)
                        .accessibilityAddTraits(matchChoice == path ? .isSelected : [])
                }
            }
        }
    }

    private func isLinkCandidate(_ track: Track, in work: Work, online: Bool) -> Bool {
        guard !track.isDeleted, track.sharedListeningID == nil, !track.relativePath.isEmpty else { return false }
        if online {
            guard let file = OpenListFile.read(track.openListFile), track.openListAvailable else { return false }
            return file.source == OpenListSource.read(work.openListSource)
        }
        return track.openListFile == nil && !work.mediaDirectory.isEmpty
            && matchRecords[work.id]?[track.id]?.currentPath != nil
            && missingRecords(for: work)[track.id] == nil
    }

    private func isReserved(_ path: String, in options: MatchOptions, except trackID: UUID) -> Bool {
        options.reservedPaths.contains(path) || drafts.contains {
            $0.trackID != trackID && $0.options.folder == options.folder && $0.path == path
        }
    }

    private func absorbedTrack(_ path: String, options: MatchOptions, work: Work, originalID: UUID) -> UUID? {
        switch options {
        case .link: return UUID(uuidString: path)
        case .local(let preview): return preview.scannedCandidates[path]
        case .online(let source, _, _, _, _):
            return work.tracks.first {
                !$0.isDeleted && $0.id != originalID && OpenListFile.read($0.openListFile).map {
                    $0.source == source && $0.relativePath == path
                } == true
            }?.id
        }
    }

    private func stageMatch(_ options: MatchOptions, path: String, track: Track, work: Work) {
        guard !isReserved(path, in: options, except: track.id) else { return }
        let absorbed = absorbedTrack(path, options: options, work: work, originalID: track.id)
        guard deletions[track.id] == nil, absorbed.map({ deletions[$0] == nil }) ?? true else {
            matchError = "请先撤销这条记录的删除标记。"; return
        }
        guard !drafts.contains(where: { $0.trackID == absorbed || $0.absorbedID == track.id }),
              options.isLink || absorbed.map({ renamedRecords[$0] == nil && pendingTitleSyncs[$0] == nil }) ?? true else {
            matchError = "所选文件与其他待确认的曲目冲突，请先撤销对应的暂存。"
            return
        }
        drafts.removeAll { $0.trackID == track.id }
        let title = syncRecordTitle ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : nil
        if title != nil { renamedRecords.removeValue(forKey: track.id) }
        drafts.append(MatchDraft(work: work, trackID: track.id, options: options, path: path, absorbedID: absorbed,
                                 recordMode: matchInheritance, recordTitle: title))
        closeMatch()
        recordRequest = nil
    }

    private func recordLabel(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func closeMatch() {
        matchingID = nil
        matchOptions = nil
        matchChoice = nil
        matchInheritance = .inherit
        syncRecordTitle = false
        matchError = nil
    }

    @MainActor private func loadMatch(_ track: Track, work: Work) async {
        guard !busy else { return }
        busy = true; status = "正在读取文件"
        defer { busy = false; operation = nil }
        do {
            if work.usesOpenList {
                guard let old = OpenListFile.read(track.openListFile) else { throw WorkRelinkError.changed }
                let file = LibraryInventoryScan.MissingFile(id: track.id, path: old.relativePath)
                let result = try await OpenListAssociation.scanInventory(work, mode: .all, context: context, recordsOnly: true)
                try Task.checkCancellation()
                guard let source = result.onlineSource else { throw WorkRelinkError.changed }
                let reserved = Set(result.onlineMatchedOwners.filter { $0.value != file.id }.keys)
                matchOptions = .online(source, file, result.onlineAvailablePaths, reserved,
                                       currentPath: old.source == source ? file.path : nil)
            } else {
                matchOptions = .local(try await readLocalMatch(track, work: work))
            }
        } catch is CancellationError { closeMatch() }
        catch { matchError = error.localizedDescription }
    }

    @MainActor private func readLocalMatch(_ track: Track, work: Work) async throws -> WorkFolderAssociation.Preview {
        let input = try WorkFolderAssociation.input(work, context: context)
        let source = try WorkFiles.scanURL(for: input.directory)
        let archive = WorkMetadataArchive.read(input.archive)
        let path = archive?.audioFilePaths?[track.relativePath] ?? track.relativePath
        let file = LibraryInventoryScan.MissingFile(id: track.id, path: path)
        let read = Task.detached(priority: .utility) {
            try WorkFolderAssociation.read(source: source, input: input, rematching: file, allowsExistingTracks: true)
        }
        let preview = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
        try Task.checkCancellation()
        try WorkFolderAssociation.checkOwnership(preview, context: context)
        return preview
    }

    @MainActor private func commitMatches() async {
        guard !busy else { return }
        closeMatch()
        error = nil; feedback = nil
        let pending = drafts
        let removing = deletions
        let total = pendingRecordCount
        defer { busy = false; operation = nil }
        do {
            for draft in pending {
                try Task.checkCancellation()
                try await saveMatch(draft)
                drafts.removeAll { $0.trackID == draft.trackID }
            }
            for rename in Array(renamedRecords.values) {
                try Task.checkCancellation()
                let track = rename.request.track
                let work = rename.request.work
                guard !track.isDeleted, !work.isDeleted, work.trashedAt == nil else { throw WorkRelinkError.changed }
                let previous = work.overviewArchive
                var archive = WorkMetadataArchive.read(previous) ?? WorkMetadataArchive(WorkOverview())
                archive.setTrackTitle(rename.title, for: track, in: work, entryOnly: true)
                work.overviewArchive = try archive.encoded()
                do { try context.save() }
                catch { work.overviewArchive = previous; throw error }
                renamedRecords.removeValue(forKey: track.id)
                MediaContentChanges.shared.publish(work, kinds: .audio)
                prepareRecordMatching(work)
            }
            for request in Array(pendingTitleSyncs.values) {
                try Task.checkCancellation()
                let track = request.track
                let work = request.work
                guard canApplyRecordTitle(to: track, in: work) else { throw WorkRelinkError.changed }
                let previous = work.overviewArchive
                var archive = WorkMetadataArchive.read(previous) ?? WorkMetadataArchive(WorkOverview())
                archive.setTrackTitle(track.customRecordTitle ?? track.displayTitle, for: track, in: work, includingLinked: false)
                work.overviewArchive = try archive.encoded()
                do { try context.save() }
                catch { work.overviewArchive = previous; throw error }
                pendingTitleSyncs.removeValue(forKey: track.id)
                player.refreshTrackTitle(for: track)
                MediaContentChanges.shared.publish(work, kinds: .audio)
                prepareRecordMatching(work)
            }
            for (id, work) in removing {
                try Task.checkCancellation()
                try LibraryInventoryScan.removeRecord(id, from: work, context: context) {
                    if player.currentTrack?.id == id { try player.releaseMedia(for: work.id, message: "曲目记录已删除") }
                }
                player.removeDeletedTrackFromQueue(id)
                deletions.removeValue(forKey: id)
                prepareRecordMatching(work)
                resolveMissing([id], for: work)
            }
            feedback = "已保存 \(total) 条记录操作"
        } catch {
            feedback = nil
            let remaining = pendingRecordCount
            let saved = total - remaining
            let reason = error is CancellationError ? "已取消" : error.localizedDescription
            self.error = saved > 0 ? "已保存 \(saved) 条，剩余 \(remaining) 条仍待确认。\(reason)" : reason
        }
    }

    @MainActor private func saveMatch(_ draft: MatchDraft) async throws {
        let work = draft.work
        let trackID = draft.trackID
        let path = draft.path
        guard !work.isDeleted, work.trashedAt == nil,
              let track = work.tracks.first(where: { !$0.isDeleted && $0.id == trackID }) else { throw WorkRelinkError.changed }
        switch draft.options {
        case .link:
            guard track.sharedListeningID == nil,
                  let peer = work.tracks.first(where: { $0.id == draft.absorbedID }),
                  isLinkCandidate(peer, in: work, online: track.openListFile == nil) else {
                throw WorkRelinkError.changed
            }
            let group = UUID()
            track.sharedListeningID = group
            peer.sharedListeningID = group
            do {
                try context.save()
            } catch {
                track.sharedListeningID = nil
                peer.sharedListeningID = nil
                throw error
            }
            MediaContentChanges.shared.publish(work, kinds: .audio)
        case .online(let source, let file, _, _, _):
            guard absorbedTrack(path, options: draft.options, work: work, originalID: trackID) == draft.absorbedID else {
                throw WorkRelinkError.changed
            }
            try await repairOnline(work, source: source, repair: .match(file, path: path, manual: true, recordMode: draft.recordMode, recordTitle: draft.recordTitle))
        case .local(let originalPreview):
            guard !work.usesOpenList else { throw WorkRelinkError.changed }
            busy = true; status = "正在保存匹配"
            defer { busy = false }
            let preview = try await readLocalMatch(track, work: work)
            guard preview.canonical == originalPreview.canonical, preview.files == originalPreview.files,
                  preview.rows.first?.currentPath == originalPreview.rows.first?.currentPath,
                  preview.scannedCandidates[path] == draft.absorbedID else { throw WorkRelinkError.changed }
            let check = Task.detached(priority: .utility) {
                try await WorkFolderAssociation.check(preview, choices: [trackID: path], confirmed: true)
            }
            let checked = try await withTaskCancellationHandler { try await check.value } onCancel: { check.cancel() }
            let candidate = preview.scannedCandidates[path]
            _ = try await WorkFolderAssociation.apply(checked, work: work, context: context, recordMode: draft.recordMode, recordTitle: draft.recordTitle) {
                if player.currentTrack?.id == trackID || (candidate != nil && player.currentTrack?.id == candidate) {
                    try player.releaseMedia(for: work.id, message: "文件关联已更新，请重新播放")
                }
            }
            if let candidate { player.removeDeletedTrackFromQueue(candidate) }
            resolveMissing(Set([trackID, candidate].compactMap { $0 }), for: work)
        }
        prepareRecordMatching(work)
    }

    private func resolveMissing(_ trackIDs: Set<UUID>, for work: Work) {
        guard let index = results.firstIndex(where: { $0.id == work.id }) else { return }
        results[index].missing.removeAll { trackIDs.contains($0.id) }
        results[index].missingFileCount = results[index].missing.filter { !$0.isUnbound }.count
        if results[index].missingFileCount == 0 && results[index].pendingAudio.isEmpty {
            results[index].needsAssociation = false
        }
        onRecordResultChanged?(results[index])
    }

    private var resultSections: some View {
        let visible = results.filter { result in
            let statuses = ResultStatus.allCases.filter { $0.matches(result) }
            if let selectedStatus { return statuses == [selectedStatus] }
            return result.hasChanges || !statuses.isEmpty
        }
        return Group {
            if !visible.isEmpty {
                VStack(alignment: .leading, spacing: adaptive.visual(10)) {
                    note("已扫描 \(results.count) 部 · 显示 \(visible.count) 部")
                    LazyVStack(spacing: adaptive.visual(16)) {
                        ForEach(visible) { resultCard($0) }
                    }
                }
            } else if !busy && error == nil {
                note(results.isEmpty ? "点右上角扫描更新" : selectedStatus == nil ? "已扫描 \(results.count) 部，未发现变化" : "当前筛选没有结果")
                    .frame(maxWidth: .infinity).padding(.vertical, adaptive.visual(20))
            }
        }
    }

    private var resultFilters: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(6)), count: 3), spacing: adaptive.visual(4)) {
                resultFilter("全部", status: nil)
                ForEach(ResultStatus.allCases, id: \.self) { status in
                    resultFilter(status.rawValue, status: status)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("扫描结果分类")
            Divider()
        }
    }

    private func resultFilter(_ title: String, status: ResultStatus?) -> some View {
        let active = selectedStatus == status
        return Button { selectedStatus = status } label: {
            Text(title).font(.caption.weight(active ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(active ? theme.palette.accent : theme.palette.primaryText)
                .padding(.horizontal, adaptive.visual(8))
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(theme.palette.accent.opacity(active ? 0.22 : 0.10), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func resultCard(_ result: InventoryWorkResult) -> some View {
        let statuses = ResultStatus.allCases.filter { $0.matches(result) }
        return VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            Text(result.title).appFormFont(.body, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
            PickTagLayout(spacing: adaptive.visual(6)) {
                ForEach(statuses, id: \.self) { status in
                    Text(status.rawValue).font(.caption)
                        .foregroundStyle(theme.palette.secondaryText)
                        .padding(.trailing, adaptive.visual(4))
                }
                if result.onlineSource != nil { note("OpenList") }
            }
            if let message = result.message, !result.folderMissing { note(message) }
            if result.folderMissing {
                Divider()
                folderAction(result)
            } else {
                if statuses.contains(.added) {
                    Divider()
                    newMedia(result)
                }
                if statuses.contains(.missing) {
                    Divider()
                    inventoryGroup("查看缺失", count: result.missingFileCount) {
                        inventoryFileBox {
                            ForEach(result.missing.filter { !$0.isUnbound }) { file in fileName(file.path) }
                        }
                    }
                }
                if statuses.contains(.changed) {
                    Divider()
                    changedFiles(result)
                }
                if result.needsAssociation && result.onlineSource == nil && !result.scanFailed
                    && !statuses.contains(.missing) {
                    Divider()
                    folderAction(result)
                }
            }
            if !result.unreadableAudio.isEmpty { note("有 \(result.unreadableAudio.count) 条音频无法读取") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(adaptive.visual(12))
        .appGlass(radius: adaptive.visual(12))
    }

    private func newMedia(_ result: InventoryWorkResult) -> some View {
        let files = Array(Set(result.pendingAudio + result.added + result.addedFiles)).sorted()
        return inventoryGroup("新增文件", count: files.count) {
            inventoryFileBox {
                ForEach(files, id: \.self) { path in fileName(path) }
            }
            if !result.added.isEmpty {
                Button {
                    recordDestination = findWork(result.id).map { RecordDestination(work: $0, result: result) }
                } label: {
                    inventoryActionLabel("匹配记录")
                }.buttonStyle(.plain).disabled(busy)
            }
        }
    }

    @ViewBuilder private func changedFiles(_ result: InventoryWorkResult) -> some View {
        if result.onlineSource != nil {
            inventoryGroup("已更新的音频", count: result.changed.count) {
                inventoryFileBox {
                    ForEach(result.changed, id: \.self) { fileName($0) }
                }
            }
        } else {
            inventoryGroup("文件有变化", count: result.changedStamps.count) {
                ForEach(result.changedStamps, id: \.path) { stamp in
                    HStack(alignment: .center, spacing: adaptive.visual(8)) {
                        inventoryFileBox { fileName(stamp.path) }
                        Button { openReview(result.id, stamp: stamp) } label: {
                            inventoryActionLabel("核对")
                        }.buttonStyle(.plain).disabled(busy)
                    }
                }
            }
        }
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity, minHeight: 40)
                .background(theme.palette.accent.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text).appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fileName(_ path: String) -> some View {
        Text(path).appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderAction(_ result: InventoryWorkResult) -> some View {
        Button { openAssociation(result) } label: {
            inventoryActionLabel("重新关联文件夹")
        }.buttonStyle(.plain).disabled(busy)
    }

    private func inventoryActionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.palette.accent)
            .padding(.horizontal, adaptive.visual(10)).frame(minHeight: 24)
            .background(theme.palette.accent.opacity(0.14), in: Capsule())
            .contentShape(Rectangle())
    }

    private func inventoryFileBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6), content: content)
            .padding(adaptive.visual(10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: adaptive.visual(12)))
    }

    @ViewBuilder private func inventoryGroup<Rows: View>(_ title: String, count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        if count > 0 {
            InventoryResultGroup(title: "\(title) · \(count)", rows: rows)
        }
    }

    private func findWork(_ id: UUID) -> Work? {
        do {
            guard let work = try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.id == id })).first,
                  !work.isDeleted, work.trashedAt == nil else { throw WorkRelinkError.changed }
            return work
        } catch { self.error = error.localizedDescription; return nil }
    }

    private func openReview(_ id: UUID, stamp: LibraryInventoryScan.Stamp) {
        guard let work = findWork(id) else { return }
        review = FileReviewRequest(work: work, stamp: stamp)
    }

    private func openAssociation(_ result: InventoryWorkResult) {
        guard let work = findWork(result.id), !work.usesOpenList else { return }
        openAssociation(work, useCurrentFolder: result.canConfirmMissing)
    }

    private func openAssociation(_ work: Work, useCurrentFolder: Bool) {
        do {
            let source = useCurrentFolder ? try WorkFiles.scanURL(for: work.mediaDirectory) : nil
            association = AssociationRequest(work: work, source: source)
        } catch { self.error = error.localizedDescription }
    }

    private func refreshAssociation() {
        guard let request = refreshAfterAssociation else { return }
        refreshAfterAssociation = nil
        operation = Task { await refreshFiles(request.work) }
    }

    @MainActor private func performOnlineRepair(_ work: Work, source: OpenListSource, repair: OpenListInventoryRepair) async {
        do { try await repairOnline(work, source: source, repair: repair) }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func repairOnline(_ work: Work, source: OpenListSource, repair: OpenListInventoryRepair) async throws {
        guard !busy, work.usesOpenList, OpenListSource.read(work.openListSource) == source else { throw WorkRelinkError.changed }
        busy = true; error = nil; feedback = nil; status = "正在核对 " + work.displayTitle
        defer { busy = false }
        let candidateID: UUID?
        if case .match(_, let path, _, _, _) = repair {
            candidateID = work.tracks.first(where: {
                !$0.isDeleted && $0.id != repair.file.id && OpenListFile.read($0.openListFile).map {
                    $0.source == source && $0.relativePath == path
                } == true
            })?.id
        } else { candidateID = nil }
        if player.currentTrack?.id == repair.file.id || (candidateID != nil && player.currentTrack?.id == candidateID) {
            try player.releaseMedia(for: work.id, message: "音轨关联正在更新")
        }
        let updated = try await OpenListAssociation.scanInventory(work, mode: .all, context: context,
                                                                  repair: repair, expectedSource: source)
        if case .remove = repair { player.removeDeletedTrackFromQueue(repair.file.id) }
        if let candidateID { player.removeDeletedTrackFromQueue(candidateID) }
        if let index = results.firstIndex(where: { $0.id == work.id }) {
            results[index].onlineMatchCandidates = updated.onlineMatchCandidates
        }
        resolveMissing(Set([repair.file.id, candidateID].compactMap { $0 }), for: work)
        prepareRecordMatching(work)
        switch repair {
        case .match: feedback = "已保存新关联"
        case .skip: feedback = "已跳过缺失"
        case .remove: feedback = "已移除音轨及相关记录"
        }
    }

    @MainActor private func refreshFiles(_ work: Work) async {
        guard !busy else { return }
        guard !work.usesOpenList else { error = WorkRelinkError.changed.localizedDescription; return }
        busy = true; error = nil; feedback = nil; status = "正在核对 " + work.displayTitle
        defer { busy = false; operation = nil }
        do {
            feedback = "已保存新关联"
            var updated = try await LibraryInventoryScan.update(work, mode: .all, context: context,
                                                               requiringLocalSelection: true, separatesRecords: true)
            if let index = results.firstIndex(where: { $0.id == work.id }) {
                let previous = results[index]
                updated.added = previous.added + updated.added.filter { !previous.added.contains($0) }
                results[index] = updated
            }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func prepareRecordMatching(_ work: Work) {
        guard targetWork?.id == work.id, !work.isDeleted, work.trashedAt == nil else { return }
        if !matchWorks.contains(where: { $0.id == work.id }) { matchWorks.append(work) }
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        let overview = archive?.applying(to: WorkOverview()) ?? WorkOverview()
        let cast = WorkSupportingCast.leadingNames(for: WorkRoleCVStore.source(for: work, overview: overview))
        let circles = LibraryWorkInfo.circleNames(in: overview)
        recordContributors = [cast, circles].filter { !$0.isEmpty }.map { $0.joined(separator: "、") }.joined(separator: " · ")
        recordCover = (try? archive?.coverImage?.url())
            ?? (try? WorkPresentation.overview(relativePath: work.mediaDirectory, archivedData: work.overviewArchive).cover)
        let tracks = work.tracks.filter { !$0.isDeleted }
        matchRecords[work.id] = Dictionary(tracks.map { track in
            (track.id, TrackRecordDisplay(id: track.id, recordedPath: track.relativePath,
                sourcePath: OpenListFile.read(track.openListFile)?.relativePath, archive: archive))
        }, uniquingKeysWith: { first, _ in first })
        let root: URL? = work.mediaDirectory.isEmpty ? nil :
            (try? WorkFiles.scanURL(for: work.mediaDirectory)) ?? (try? WorkFiles.url(for: work.mediaDirectory))
        let formatter = ISO8601DateFormatter()
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions.insert(.withFractionalSeconds)
        var modified: [UUID: Date] = [:]
        for track in tracks {
            if let file = OpenListFile.read(track.openListFile) {
                modified[track.id] = fractionalFormatter.date(from: file.entry.modified) ?? formatter.date(from: file.entry.modified)
            } else if let root, let path = matchRecords[work.id]?[track.id]?.currentPath, BackupManifest.safePath(path) {
                modified[track.id] = try? root.appendingPathComponent(path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
        }
        recordModifiedDates[work.id] = modified
    }

    @MainActor private func scan() async {
        guard !busy, targetWork == nil else { return }
        busy = true; error = nil; feedback = nil
        results = []
        defer { busy = false; operation = nil }
        do {
            let works = try context.fetch(FetchDescriptor<Work>()).filter { !$0.isDeleted && $0.trashedAt == nil }
                .sorted { $0.importedAt < $1.importedAt }
            guard !works.isEmpty else { error = "暂无已建档作品"; return }
            for (offset, work) in works.enumerated() {
                try Task.checkCancellation()
                status = "正在扫描 \(offset + 1)/\(works.count) · " + work.displayTitle
                do {
                    let result = if work.usesOpenList {
                        try await OpenListAssociation.scanInventory(work, mode: .all, context: context)
                    } else {
                        try await LibraryInventoryScan.update(work, mode: .all, context: context,
                                                              requiringLocalSelection: true, separatesRecords: true)
                    }
                    storeScanResult(result)
                }
                catch is CancellationError { throw CancellationError() }
                catch {
                    storeScanResult(InventoryWorkResult(id: work.id, title: work.displayTitle, message: error.localizedDescription,
                        needsAssociation: !work.usesOpenList && !work.mediaDirectory.isEmpty,
                        onlineSource: work.usesOpenList ? OpenListSource.read(work.openListSource) : nil, scanFailed: true))
                }
            }
        } catch is CancellationError { error = "扫描已取消" }
        catch { self.error = error.localizedDescription }
    }

    private func storeScanResult(_ result: InventoryWorkResult) {
        if let index = results.firstIndex(where: { $0.id == result.id }) { results[index] = result }
        else { results.append(result) }
    }
}

private struct InventoryResultGroup<Rows: View>: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let rows: Rows
    @State private var expanded = false
    @Environment(\.appTheme) private var theme

    init(title: String, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                LazyVStack(alignment: .leading, spacing: adaptive.visual(6)) { rows }
                    .padding(.leading, adaptive.visual(8)).padding(.vertical, adaptive.visual(4))
            }
        } label: {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(theme.palette.primaryText)
                .frame(minHeight: 26, alignment: .leading)
        }
        .tint(theme.palette.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
