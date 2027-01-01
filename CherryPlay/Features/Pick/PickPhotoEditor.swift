import SwiftUI
import SwiftData

/// 名片默认照片与可选的各部主演作品图片分别读取。
struct PickPhotoEditor: View {
    @Environment(\.appLayout) private var adaptive
    let entry: PickEntry
    let works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var photo: PickPhoto?
    @State private var previewThumbnail: DecodedArtworkThumbnail?
    @State private var selectionTask: Task<Void, Never>?
    @State private var controlBase: ArtworkAdjustment?
    @State private var silhouette: String?
    @State private var builtinAdjustment: ArtworkAdjustment?
    @State private var sourceAdjustment: ArtworkAdjustment?
    @State private var candidates: [Candidate] = []
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var failures = 0
    private struct Candidate: Identifiable, Sendable {
        var id: String { workID.uuidString + ":" + path }
        let workID: UUID
        let title: String
        let path: String
        let url: URL
    }
    private struct PhotoSource: Sendable {
        let id: UUID
        let title: String
        let directory: String
        let archive: Data?
        let cover: URL?
    }

    init(entry: PickEntry, works: [Work], profile: PickProfile?) {
        self.entry = entry; self.works = works
        _photo = State(initialValue: PickPhoto.read(profile?.customPhoto))
        _silhouette = State(initialValue: profile?.silhouette ?? (PickPhoto.read(profile?.customPhoto) == nil && entry.cover == nil ? PickSilhouette.short.rawValue : nil))
        _builtinAdjustment = State(initialValue: PickBuiltinPhoto.read(profile?.customPhoto)?.adjustment)
    }
    private var selectedURL: URL? {
        guard let photo else { return nil }
        if photo.assetFilename != nil { return photo.url(in: context) }
        return candidates.first { $0.workID == photo.workID && $0.path == photo.path }?.url ?? photo.url(in: context)
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(20)) {
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        if let photo {
                            ArtworkGestureEditor(url: selectedURL, turns: photo.turns, zoom: photo.zoom,
                                                 horizontal: photo.horizontal, vertical: photo.vertical,
                                                 adjustment: Binding(get: { self.photo?.adjustment }, set: { self.photo?.adjustment = $0 }),
                                                 preparedThumbnail: previewThumbnail, onBaseChange: { controlBase = $0 })
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                            ArtworkAdjustmentControls(adjustment: Binding(get: { self.photo?.adjustment }, set: { self.photo?.adjustment = $0 }), base: controlBase)
                        } else if let silhouette {
                            PickBuiltinPortraitEditor(asset: silhouette, adjustment: $builtinAdjustment)
                        } else {
                            ArtworkGestureEditor(url: entry.cover, turns: 0, zoom: 1, horizontal: 0.5, vertical: 0.5,
                                                 adjustment: $sourceAdjustment, preparedThumbnail: previewThumbnail, onBaseChange: { controlBase = $0 })
                                .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                            ArtworkAdjustmentControls(adjustment: $sourceAdjustment, base: controlBase)
                        }
                    }.padding(adaptive.visual(16)).appGlass()
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        Text("默认照片").font(.headline)
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: adaptive.visual(12)) {
                                if entry.cover != nil { defaultPhoto("来源封面", choice: nil) }
                                ForEach(PickSilhouette.allCases) { item in
                                    defaultPhoto(item.title, choice: item.rawValue)
                                }
                            }.padding(adaptive.visual(3))
                        }.scrollIndicators(.hidden)
                    }
                    if loading { ProgressView("正在读取来源作品图片…") }
                    if !candidates.isEmpty {
                        VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                            Text("本地图片").font(.headline)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: adaptive.visual(100)), spacing: adaptive.visual(12))], spacing: adaptive.visual(12)) {
                                ForEach(candidates) { image in
                                    Button {
                                        loadSelection(image.url) {
                                            photo = PickPhoto(workID: image.workID, path: image.path)
                                            silhouette = nil; builtinAdjustment = nil
                                        }
                                    } label: {
                                        VStack(spacing: adaptive.visual(5)) {
                                            LocalArtwork(url: image.url, fit: true, maximumPixels: 320).aspectRatio(1, contentMode: .fit)
                                                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                                                .overlay { RoundedRectangle(cornerRadius: adaptive.visual(12)).strokeBorder(photo?.workID == image.workID && photo?.path == image.path ? theme.palette.accent : .clear, lineWidth: 3) }
                                            Text(URL(fileURLWithPath: image.path).lastPathComponent).font(.caption2).lineLimit(2)
                                            if works.count > 1 {
                                                Text(image.title).font(.caption2).lineLimit(1)
                                            }
                                        }
                                    }.buttonStyle(.plain).accessibilityLabel("选择图片：\(image.path)")
                                }
                            }
                        }
                    }
                    if !loading && candidates.isEmpty { Text("暂无可选的本地图片，可以使用默认剪影。").font(.subheadline) }
                    if failures > 0 { Text("\(failures) 部作品的图片暂时无法读取。").font(.caption) }
                    if let error { Text(error).foregroundStyle(.red) }
                }.padding(adaptive.visual(20)).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .onDisappear { selectionTask?.cancel() }
            .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("人物照片")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard !saving, selectionTask == nil else { return }
                        if photo == nil && silhouette == nil { selectSourceCover() }
                        let draft = photo, source = selectedURL
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                var savedPhoto = draft
                                if var snapshot = draft {
                                    guard let source else { throw PickProfileError.invalidPortrait }
                                    snapshot.assetFilename = try await Task.detached(priority: .utility) {
                                        try ArchiveAssets.storePortrait(source: source)
                                    }.value
                                    savedPhoto = snapshot
                                }
                                if sourceAdjustment != nil && savedPhoto == nil && silhouette == nil { throw PickProfileError.invalidPortrait }
                                try PickProfileStore.savePhoto(savedPhoto, silhouette: silhouette, builtinAdjustment: builtinAdjustment, for: entry, in: context)
                                dismiss()
                            } catch { self.error = "未能保存照片，请重新选图。\n\(error.localizedDescription)" }
                        }
                    }.disabled(loading || saving)
                }
            }
            .interactiveDismissDisabled(saving)
            .task { await loadCandidates() }
        }
    }

    private func loadCandidates() async {
        let covers = Dictionary(entry.sources.map { ($0.id, $0.cover) }, uniquingKeysWith: { first, _ in first })
        let sources = works.map { work in
            PhotoSource(id: work.id, title: work.displayTitle, directory: work.mediaDirectory,
                        archive: work.overviewArchive,
                        cover: (covers[work.id] ?? nil) ?? (entry.sourceWorkID == work.id ? entry.cover : nil))
        }
        let worker = Task.detached(priority: .userInitiated) {
            var images: [Candidate] = []
            var unreadable = 0
            for source in sources {
                try Task.checkCancellation()
                let (found, failed) = Self.images(in: source)
                images += found
                if failed { unreadable += 1 }
            }
            return (images, unreadable)
        }
        guard let (images, unreadable) = try? await withTaskCancellationHandler(
            operation: { try await worker.value }, onCancel: { worker.cancel() }
        ), !Task.isCancelled else { return }
        candidates = images
        failures = unreadable
        loading = false
        if photo == nil && silhouette == nil { selectSourceCover() }
    }

    nonisolated private static func images(in source: PhotoSource) -> ([Candidate], Bool) {
        let root = source.directory.isEmpty ? nil : (try? WorkFiles.url(for: source.directory))?.resolvingSymlinksInPath()
        let archive = WorkMetadataArchive.read(source.archive)
        let overview = (try? WorkPresentation.overview(relativePath: source.directory, archivedData: source.archive))
            ?? archive?.applying(to: WorkOverview()) ?? WorkOverview()
        let archiveRoot = ArchiveAssets.root().standardizedFileURL
        let legacyDirectory = archive?.legacyImageDirectory ?? source.directory
        let legacyRoot = legacyDirectory.isEmpty ? nil : archiveRoot.appendingPathComponent(legacyDirectory)
        var images: [String: URL] = [:]
        for url in overview.artwork + Array(overview.roleArtwork.values) + [overview.cover, source.cover].compactMap({ $0 }) {
            let file = url.standardizedFileURL
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let base = [root, legacyRoot, archiveRoot].compactMap({ $0 }).first(where: { file.path.hasPrefix($0.path + "/") })
            else { continue }
            images[String(file.path.dropFirst(base.path.count + 1))] = file
        }
        var failed = !source.directory.isEmpty && root == nil
        if let root {
            if let files = try? WorkMediaUsage.scan(root: root) {
                for image in files.files(of: .images) where images[image.path] == nil {
                    images[image.path] = root.appendingPathComponent(image.path)
                }
            } else {
                failed = true
            }
        }
        let candidates = images.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.compactMap { path, url -> Candidate? in
            guard PickPhoto(workID: source.id, path: path).valid else { return nil }
            return Candidate(workID: source.id, title: source.title, path: path, url: url)
        }
        return (candidates, failed)
    }

    private func defaultPhoto(_ title: String, choice: String?) -> some View {
        let isSelected = choice == nil
            ? silhouette == nil && (photo == nil || PickPhoto.sameFile(selectedURL, entry.cover))
            : photo == nil && silhouette == choice
        return Button {
            loadSelection(choice == nil ? entry.cover : nil) {
                photo = nil
                builtinAdjustment = nil
                sourceAdjustment = nil
                controlBase = nil
                silhouette = choice
                if choice == nil { selectSourceCover() }
            }
        } label: {
            PickPortrait(cover: entry.cover, silhouette: choice)
                .frame(width: adaptive.visual(76), height: adaptive.visual(76))
                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                .overlay {
                    RoundedRectangle(cornerRadius: adaptive.visual(12))
                        .strokeBorder(isSelected ? theme.palette.accent : .clear, lineWidth: 3)
                }
        }.buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func loadSelection(_ url: URL?, update: @escaping @MainActor () -> Void) {
        guard !saving else { return }
        selectionTask?.cancel()
        selectionTask = nil
        error = nil
        if let url {
            selectionTask = Task {
                defer { if !Task.isCancelled { selectionTask = nil } }
                let input = ArtworkLoadInput(url: url, pixels: 1600)
                guard let request = await input.request(),
                      let thumbnail = await ArtworkThumbnailCache.load(request) else {
                    if !Task.isCancelled { error = "暂时无法读取这张图片。" }
                    return
                }
                guard !Task.isCancelled else { return }
                applySelection(thumbnail, update: update)
            }
        } else {
            applySelection(nil, update: update)
        }
    }

    private func applySelection(_ thumbnail: DecodedArtworkThumbnail?, update: @MainActor () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            previewThumbnail = thumbnail
            update()
        }
    }

    private func selectSourceCover() {
        guard let cover = entry.cover,
              let candidate = candidates.first(where: { PickPhoto.sameFile($0.url, cover) }) else { return }
        photo = PickPhoto(workID: candidate.workID, path: candidate.path)
        photo?.adjustment = sourceAdjustment
    }


}

/// 共用已解码的裁剪图片缓存；原图与裁剪参数仍是唯一保存资料。
struct PickPhotoPreview: View {
    let photo: PickPhoto
    let url: URL
    var portraitAspectRatio: CGFloat? = nil
    var onArtworkResolved: (() -> Void)? = nil
    var body: some View {
        let crop = Self.crop(for: photo, portraitAspectRatio: portraitAspectRatio)
        CroppedArtwork(url: photo.valid ? url : nil, maximumPixels: 1200, crop: crop,
                       onArtworkResolved: onArtworkResolved)
    }

    static func crop(for photo: PickPhoto, portraitAspectRatio: CGFloat? = nil) -> ArtworkCrop {
        ArtworkCrop(turns: photo.turns, zoom: photo.zoom, horizontal: photo.horizontal,
                    vertical: photo.vertical,
                    layout: portraitAspectRatio.map { .portrait(Double($0)) } ?? .square,
                    adjustment: photo.adjustment)
    }
}
