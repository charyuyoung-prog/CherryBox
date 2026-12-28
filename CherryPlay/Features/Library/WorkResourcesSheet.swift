import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 管理来源关联与单作品导出。
struct WorkResourcesSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    var onChanged: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var showingArchiveExport = false
    @State private var selectingFolder = false
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                    WorkManagementSection(title: "关联资源") {
                        VStack(spacing: 0) {
                            NavigationLink { LibraryInventoryView(targetWork: work) } label: { WorkManagementRow(title: "重新扫描", symbol: "arrow.triangle.2.circlepath") }
                            if !work.usesOpenList {
                                Divider()
                                Button { selectingFolder = true } label: { WorkManagementRow(title: "重新关联文件夹", symbol: "folder.badge.plus") }
                            }
                        }
                    }.buttonStyle(.plain)
                    WorkManagementSection(title: "档案图片") {
                        NavigationLink {
                            WorkResourceImagesPage(work: work, onChanged: onChanged)
                        } label: {
                            WorkManagementRow(title: "管理与导出图片", symbol: "photo.on.rectangle")
                        }
                    }.buttonStyle(.plain)
                    WorkManagementSection(title: "导出") {
                        Button { showingArchiveExport = true } label: { WorkManagementRow(title: "导出当前作品档案", symbol: "square.and.arrow.up") }
                    }.buttonStyle(.plain)
                }.padding(adaptive.visual(20)).frame(maxWidth: 750).frame(maxWidth: .infinity)
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .sheet(isPresented: $selectingFolder) { WorkFolderSelectionSheet(work: work, onSaved: onChanged) }
                .sheet(isPresented: $showingArchiveExport) { WorkArchiveExportSheet(work: work) }
                .styledNavigationTitle("资源管理")
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44) }.accessibilityLabel("关闭")
                    }
                }
        }
    }
}

private struct WorkResourceImagesPage: View {
    @Environment(\.appLayout) private var adaptive
    struct ImageItem: Identifiable {
        let id: String
        let title: String
        let url: URL?
        var documentPath: String? = nil
    }

    struct ImageRequest: Equatable {
        let archive: Data?
        let photos: [Data]
    }

    let work: Work
    let onChanged: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Query(filter: #Predicate<PickProfile> { $0.customPhoto != nil }) private var profiles: [PickProfile]
    private enum ImageOperation: String, CaseIterable {
        case remove = "移除"
        case export = "导出"

        func canSelect(_ image: ImageItem) -> Bool {
            switch self {
            case .remove: image.documentPath != nil
            case .export: image.url != nil
            }
        }
    }

    @State private var images: [ImageItem] = []
    @State private var operation: ImageOperation = .remove
    @State private var selected: Set<String> = []
    @State private var pendingRemoval: Set<String> = []
    @State private var loadedArchive: Data?
    @State private var confirmingRemoval = false
    @State private var exporting = false
    @State private var export: WorkImageExport?
    @State private var message: String?

    var body: some View {
        let request = ImageRequest(archive: work.overviewArchive, photos: profiles.compactMap(\.customPhoto))
        let selectableImages = images.filter { operation.canSelect($0) }
        let selectedImages = selectableImages.filter { selected.contains($0.id) }
        let allSelected = !selectableImages.isEmpty && selectedImages.count == selectableImages.count
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(24)) {
                if images.isEmpty {
                    ContentUnavailableView("暂无档案图片", systemImage: "photo")
                } else {
                    Picker("图片操作", selection: $operation) {
                        ForEach(ImageOperation.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: operation) { selected.removeAll() }
                    WorkManagementSection(title: "图片操作") {
                        VStack(spacing: 0) {
                            Button {
                                selected = allSelected ? [] : Set(selectableImages.map(\.id))
                            } label: {
                                WorkManagementRow(title: allSelected ? "取消全选" : "全选可操作图片", symbol: "checkmark.circle")
                            }.disabled(selectableImages.isEmpty)
                            Divider()
                            if operation == .export {
                                Button {
                                    export = WorkImageExport(urls: selectedImages.compactMap(\.url))
                                    exporting = true
                                } label: {
                                    WorkManagementRow(title: "导出所选图片（\(selectedImages.count)）", symbol: "square.and.arrow.up")
                                }.disabled(selectedImages.isEmpty)
                            } else {
                                Button(role: .destructive) { confirmRemoval(selectedImages) } label: {
                                    WorkManagementRow(title: "移除所选图片（\(selectedImages.count)）", symbol: "trash")
                                }.disabled(selectedImages.isEmpty)
                            }
                        }
                    }
                    WorkManagementSection(title: "App 内的图片副本") {
                        VStack(spacing: 0) {
                            ForEach(images) { image in
                                if image.id != images.first?.id { Divider() }
                                imageRow(image)
                            }
                        }
                    }
                }
                Text("本地源文件受保护，无法在 App 内删除。")
                    .appFormFont(.note)
                    .foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(adaptive.visual(20)).frame(maxWidth: 750).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("档案图片")
        .task(id: request) { prepare(request) }
        .confirmationDialog("移除所选图片？", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("移除 \(pendingRemoval.count) 张图片", role: .destructive) { removeImages() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("移除当前故事中选中的 \(pendingRemoval.count) 张图片。作品文字、正在使用的封面和角色图、源文件会保留。")
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .folder, defaultFilename: "故事档案图片") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
            export = nil
        }
        .alert("档案图片", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func imageRow(_ image: ImageItem) -> some View {
        let canSelect = operation.canSelect(image)
        return Button {
            if !selected.insert(image.id).inserted { selected.remove(image.id) }
        } label: {
            HStack(spacing: adaptive.visual(12)) {
                LocalArtwork(url: image.url, maximumPixels: 144)
                    .frame(width: 56, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                    .accessibilityHidden(true)
                Text(image.title).font(.subheadline)
                Spacer(minLength: 8)
                Image(systemName: canSelect ? (selected.contains(image.id) ? "checkmark.circle.fill" : "circle") : "lock")
                    .foregroundStyle(canSelect ? theme.palette.accent : theme.palette.secondaryText)
            }
            .padding(.vertical, adaptive.visual(6))
            .contentShape(Rectangle())
        }
        .disabled(!canSelect)
        .accessibilityAddTraits(selected.contains(image.id) ? .isSelected : [])
    }

    private func prepare(_ request: ImageRequest) {
        let archive = WorkMetadataArchive.read(request.archive)
        let known = Set(archive?.dlsiteDocumentImagePaths ?? [])
            .union(archive?.dlsiteDescription?.imageReferences.compactMap(\.path) ?? [])
        var rows: [ImageItem] = []
        if let cover = archive?.coverImage {
            rows.append(.init(id: "cover", title: "作品封面", url: try? cover.url()))
        }
        let roleImages = (archive?.roleImages ?? [:]).sorted(by: { $0.key < $1.key })
        var roleIndex = 0
        for pair in roleImages {
            roleIndex += 1
            rows.append(.init(id: "role:" + pair.key, title: "角色图 \(roleIndex)", url: try? pair.value.url()))
        }
        for (index, data) in request.photos.enumerated() {
            guard let photo = PickPhoto.read(data), photo.workID == work.id, let filename = photo.assetFilename else { continue }
            roleIndex += 1
            rows.append(.init(id: "portrait:\(index)", title: "角色图 \(roleIndex)", url: try? ArchiveAssets.portrait(filename)))
        }
        for (index, pair) in (archive?.documentImages ?? [:]).sorted(by: { $0.key < $1.key }).enumerated() {
            let isDLsite = known.contains(pair.key)
            rows.append(.init(id: "document:" + pair.key,
                              title: isDLsite ? "DLsite 采集图 \(index + 1)" : "图片 \(index + 1)",
                              url: try? pair.value.url(), documentPath: pair.key))
        }
        loadedArchive = request.archive
        images = rows
        selected.formIntersection(rows.filter { operation.canSelect($0) }.map(\.id))
    }

    private func confirmRemoval(_ rows: [ImageItem]) {
        pendingRemoval = Set(rows.compactMap(\.documentPath))
        confirmingRemoval = !pendingRemoval.isEmpty
    }

    private func removeImages() {
        do {
            try WorkDocumentStore.removeArchivedImages(pendingRemoval, from: work, expectedArchive: loadedArchive, context: context)
            selected.removeAll()
            onChanged()
        } catch { message = error.localizedDescription }
    }
}

private struct WorkImageExport: FileDocument {
    static var readableContentTypes: [UTType] { [.folder] }
    let urls: [URL]

    init(urls: [URL]) { self.urls = urls }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        var files: [String: FileWrapper] = [:]
        for (index, url) in urls.enumerated() {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
            let file = try FileWrapper(url: url, options: .immediate)
            files["图片 \(index + 1)." + url.pathExtension] = file
        }
        return FileWrapper(directoryWithFileWrappers: files)
    }
}
