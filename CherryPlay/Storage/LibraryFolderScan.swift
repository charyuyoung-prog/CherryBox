import Foundation

/// 当前根目录只用于发现新档案；每部故事继续使用自己的固定来源。
nonisolated enum LibraryFolderScan {
    static func scan(linkedPaths: Set<String>, directPaths: Set<String> = [], splitPaths: [String: Set<String>] = [:], selection: ScanFolderStore.Selection = .defaultFolder, singleWork: Bool = false) throws -> PendingWorkScan.Result {
        let root = try ScanFolderStore.shared.requireLocation(selection).resolvingSymlinksInPath()
        var excluded: Set<String> = []
        if selection.isDefault { excluded = ["InventorySnapshots", "PendingImports", "GreetingImages", "ProfileImages", "Trash", "ArchiveAssets", "Database"] }
        for path in linkedPaths {
            let url = try WorkFiles.url(for: path).resolvingSymlinksInPath()
            guard url.path != root.path, !root.path.hasPrefix(url.path + "/") else { throw ScanFolderStore.FolderError.alreadyLinked }
            if url.path.hasPrefix(root.path + "/") { excluded.insert(String(url.path.dropFirst(root.path.count + 1))) }
        }
        var result = try PendingWorkScan.scan(root, singleWork: singleWork, excludingFolders: excluded,
                                              allowsRootWork: !selection.isDefault)
        if singleWork && selection.isDefault {
            result.issues = [.init(id: "", message: "请选择默认资料库中的一部作品文件夹")]
        }
        let directURLs = try Set(directPaths.map { try WorkFiles.url(for: $0).resolvingSymlinksInPath().path })
        result.entries.removeAll { directURLs.contains(root.appendingPathComponent($0.id).resolvingSymlinksInPath().path) }
        var splitFilesByURL: [String: Set<String>] = [:]
        for (binding, names) in splitPaths {
            guard let url = try? WorkFiles.url(for: binding) else { continue }
            splitFilesByURL[url.resolvingSymlinksInPath().path, default: []].formUnion(names)
        }
        result.entries = result.entries.compactMap { entry in
            var entry = entry
            entry.sourceBinding = selection.binding(entry.id)
            let url = root.appendingPathComponent(entry.id).resolvingSymlinksInPath()
            if let split = splitFilesByURL[url.path] {
                entry.looseAudioNames.removeAll { split.contains($0) }
                guard !entry.looseAudioNames.isEmpty else { return nil }
                entry.audioFileCount = entry.looseAudioNames.count
                entry.hasSplitSiblings = true
            }
            return entry
        }
        return result
    }
    static func sourceURL(_ entry: PendingWorkScan.Entry) throws -> URL {
        if let (id, path) = try ScanFolderStore.split(entry.boundPath) {
            let root = try ScanFolderStore.shared.requireLocation(.init(id: id, name: ""))
            return path.isEmpty ? root : try PendingWorkMove.sourceURL(path, inbox: root)
        }
        return try PendingWorkMove.sourceURL(entry.boundPath, inbox: WorkFiles.libraryURL().resolvingSymlinksInPath())
    }
}
