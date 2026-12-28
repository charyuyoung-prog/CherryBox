import SwiftUI
import SwiftData

struct WorkArchiveExportSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var progress = Progress()
    @State private var directory: URL?
    @State private var output: URL?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    var body: some View {
        Group {
            if let output {
                BackupDocumentExporter(url: output, finish: { failure in
                    if let failure { error = failure.localizedDescription; self.output = nil }
                    else { clean(); dismiss() }
                }, cancel: { clean(); dismiss() })
            } else {
                LibraryNavigationStack {
                    VStack(spacing: adaptive.visual(20)) {
                        if let error { Text(error).appFormFont(.body) }
                        else {
                            ProgressView("正在打包作品档案…")
                            Text("包含当前作品资料、音轨整理、收听记录及关联人物档案和已采用图片。").appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                        }
                        Button(error == nil ? "取消" : "关闭") { progress.cancel(); task?.cancel(); if error != nil { clean(); dismiss() } }
                            .appFormFont(.body).frame(maxWidth: .infinity, minHeight: 48)
                            .background(theme.palette.accent.opacity(0.10), in: Capsule())
                    }.padding(adaptive.visual(20)).foregroundStyle(theme.palette.primaryText).background { HomeAtmosphere() }
                        .styledNavigationTitle("导出作品档案")
                }
            }
        }.interactiveDismissDisabled().task { start() }
    }
    private func clean() { if let directory { StorageStagingActivity.discard(directory) }; directory = nil }
    private func start() {
        guard task == nil else { return }
        task = Task {
            do {
                let snapshot = try WorkCompleteExport.snapshot(work: work, context: context)
                guard let record = snapshot.works.first else { throw BackupError.invalid }
                let data = try JSONEncoder().encode(record)
                let presentation = try await TrackStore.loadPresentation(for: work, context: context, includingRemoved: true,
                    readsCurrentFiles: false, archiveOnly: true)
                let text = WorkMetadataText.export(work: work, presentation: presentation, includesAvailability: false)
                let library = try WorkFiles.libraryURL()
                let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let stage = cache.appendingPathComponent("WorkExport-" + UUID().uuidString)
                StorageStagingActivity.begin(stage)
                directory = stage
                let cancellation = progress
                let worker = Task.detached(priority: .userInitiated) {
                    let archive = try BackupArchive.export(snapshot, library: library,
                        directory: try BackupArchive.makeTaskDirectory(in: stage), progress: cancellation, update: { _, _ in })
                    let zip = try WorkCompleteExport.write(root: nil, directory: stage, record: data, metadata: text,
                                                        archiveBackup: archive, progress: cancellation, archiveOnly: true)
                    // 外层已包含内层备份，释放重复包；失败留待统一暂存清理。
                    try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
                    return zip
                }
                let zip = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { cancellation.cancel() })
                try Task.checkCancellation()
                let name = String(work.displayTitle.map { "/\\:\r\n".contains($0) ? "_" : $0 }.prefix(60))
                let named = stage.appendingPathComponent((name.isEmpty ? "作品" : name) + "-作品档案.zip")
                try FileManager.default.moveItem(at: zip, to: named)
                output = named
            } catch is CancellationError { clean(); dismiss() }
            catch { clean(); self.error = "导出未完成，原文件仍保留。\n" + error.localizedDescription }
        }
    }
}
