import Foundation

/// 待导入区只读取目录和小型作品信息；不解压、移动媒体或写数据库。
nonisolated enum PendingWorkScan {
    struct Entry: Identifiable, Sendable {
        let id: String
        let title: String
        let code: String
        let identity: WorkSalesIdentity?
        var overview: WorkOverview? = nil
        var metadataURL: URL? = nil
        var isZIP = false
        var directMediaOnly = false
        var singleMediaFile: String? = nil
        var looseAudioNames: [String] = []
        var hasSplitSiblings = false
        var audioFileCount = 0
        var sourceBinding: String? = nil
        var codeWarning: String? = nil
        var automaticMetadataCode: String? = nil
        var boundPath: String { sourceBinding ?? id }
        var hasCompleteMetadata: Bool {
            overview?.importFallbackTitle == nil && overview?.codeFromFilename != true && !code.isEmpty
        }
    }
    struct Issue: Identifiable, Sendable {
        let id: String
        let message: String
    }
    struct Result: Sendable {
        var entries: [Entry] = []
        var issues: [Issue] = []
    }

    static func inboxURL() throws -> URL {
        let manager = FileManager.default
        let documents = try manager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var inbox = documents.appendingPathComponent("待导入", isDirectory: true)
        if manager.fileExists(atPath: inbox.path) {
            let values = try inbox.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        } else { try manager.createDirectory(at: inbox, withIntermediateDirectories: true) }
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try inbox.setResourceValues(values)
        return inbox
    }

    static func scan(_ inbox: URL, singleWork: Bool = false, excludingFolders: Set<String> = [], allowsRootWork: Bool = true) throws -> Result {
        let trace = PerformanceTrace.begin(.pendingScan)
        defer { trace.end() }
        let manager = FileManager.default
        let values = try inbox.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        let root = inbox.resolvingSymlinksInPath()
        let numberedScanRoot = ZIPImportPreview.filenameCodes(root.lastPathComponent).count == 1
        var result = Result()
        var documents: [String: [URL]] = [:]
        var folders: [String] = []
        var audioPaths: [String] = []
        var visited = 0
        func relative(_ url: URL) -> String {
            // 系统可能将 /tmp 与 /private/tmp 表示成不同路径；统一父目录，保留链接本身的名字。
            let local = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
            let path = String(local.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return path
        }
        func walk(_ directory: URL, depth: Int) throws {
            try Task.checkCancellation()
            guard depth <= 16 else { result.issues.append(Issue(id: relative(directory), message: "文件夹层级过深，请减少外层目录")); return }
            let children: [URL]
            do { children = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) }
            catch { result.issues.append(Issue(id: relative(directory), message: "目录无法读取：" + error.localizedDescription)); return }
            for url in children.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                visited += 1
                guard visited <= 100_000 else { throw CocoaError(.fileReadTooLarge) }
                if url.lastPathComponent == "__MACOSX" { continue }
                do {
                    let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard info.isSymbolicLink != true else {
                        result.issues.append(Issue(id: relative(url), message: "符号链接未扫描")); continue
                    }
                    guard url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else { throw CocoaError(.fileReadInvalidFileName) }
                    if excludingFolders.contains(relative(url)) { continue }
                    if info.isDirectory == true {
                        folders.append(relative(url))
                        try walk(url, depth: depth + 1)
                    } else {
                        let extensionName = url.pathExtension.lowercased()
                        if extensionName == "zip", !singleWork {
                            let preview = try ZIPImportPreview.read(url)
                            result.entries.append(Entry(id: relative(url), title: preview.title, code: preview.code,
                                identity: preview.identity, overview: preview.overview, isZIP: true,
                                audioFileCount: preview.audioFileCount, automaticMetadataCode: preview.automaticMetadataCode))
                            continue
                        }
                        if ["zip", "rar", "7z", "tar", "tgz", "gz", "bz2", "xz", "tbz", "txz"].contains(extensionName) { continue }
                        let path = relative(url)
                        if WorkFiles.playableExtensions.contains(extensionName) { audioPaths.append(path) }
                        if WorkPresentation.isMetadataDocument(url) || (depth == 0 && !singleWork && !numberedScanRoot && ["txt", "md"].contains(extensionName)) {
                            documents[relative(directory), default: []].append(url)
                        }
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { result.issues.append(Issue(id: relative(url), message: "未能读取：" + error.localizedDescription)) }
            }
        }
        try walk(root, depth: 0)
        if audioPaths.contains(where: { ($0 as NSString).deletingLastPathComponent.isEmpty }) {
            documents[""] = documents[""]?.filter { WorkPresentation.isMetadataDocument($0) }
            if documents[""]?.isEmpty == true { documents[""] = nil }
        }
        func contains(_ path: String, in folder: String) -> Bool {
            folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
        }
        func name(_ folder: String) -> String {
            folder.isEmpty ? root.lastPathComponent : (folder as NSString).lastPathComponent
        }
        let directAudioFolders = Set(audioPaths.map { ($0 as NSString).deletingLastPathComponent })
        let directoryCodes = Dictionary(uniqueKeysWithValues: ([""] + folders).map {
            ($0, ZIPImportPreview.filenameCodes(name($0)))
        })
        let rootOwnsMedia = allowsRootWork && (singleWork || directoryCodes[""]?.count == 1 || directAudioFolders.contains(""))
        if !allowsRootWork && directAudioFolders.contains("") {
            result.issues.append(Issue(id: "", message: "请在默认资料库内为根目录音频建立独立作品文件夹"))
        }
        let candidateFolders = singleWork ? [""] : [""] + folders
        let workRoots = candidateFolders.filter { folder in
            if folder.isEmpty { return rootOwnsMedia }
            return directoryCodes[folder]?.isEmpty == false || directAudioFolders.contains(folder) || documents[folder] != nil
        }.reduce(into: [String]()) { roots, folder in
            if !roots.contains(where: { contains(folder, in: $0) }) { roots.append(folder) }
        }
        let blockedRoots = Set(workRoots.filter { boundary in
            excludingFolders.contains { contains($0, in: boundary) }
        })
        for folder in workRoots where blockedRoots.contains(folder) {
            result.issues.append(Issue(id: folder, message: "目录内已有单独关联的作品，请核对作品范围"))
        }
        let numberedFolders = directoryCodes.filter { !$0.value.isEmpty }
        var primaryDocumentFolders: [String: String] = [:]
        for boundary in workRoots {
            let candidates = documents.keys.filter { contains($0, in: boundary) }
            primaryDocumentFolders[boundary] = candidates.sorted { left, right in
                let a = left.split(separator: "/").count, b = right.split(separator: "/").count
                return a == b ? left.localizedStandardCompare(right) == .orderedAscending : a < b
            }.first
        }
        func append(_ original: WorkOverview, folder: String, direct: Bool = false) throws {
            let folderName = name(folder)
            let names = [folderName]
            let codes = ZIPImportPreview.filenameCodes(folderName)
            let preferred = codes.count == 1 ? codes.first : nil
            var overview = try ZIPImportPreview.resolved(original, sourceName: preferred == nil ? "" : folderName)
            if overview.importFallbackTitle != nil {
                overview.importFallbackTitle = folderTitle(folderName)
            }
            let title = overview.importFallbackTitle ?? (overview.fields["标题"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let code = (overview.fields["车牌"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isPlainLeaf = preferred == nil && !original.hasSourceMetadataDocument && !direct
                && !folders.contains { $0 != folder && contains($0, in: folder) }
            let loose = isPlainLeaf ? audioPaths.filter { ($0 as NSString).deletingLastPathComponent == folder }
                .map { ($0 as NSString).lastPathComponent } : []
            let detectedCodes = Set(numberedFolders.lazy.filter { contains($0.key, in: folder) }.flatMap(\.value))
            let outsideCodes = detectedCodes.subtracting(code.isEmpty ? [] : [code]).sorted()
            let codeWarning = outsideCodes.isEmpty ? nil : "目录中还发现门牌 \(outsideCodes.joined(separator: "、"))，请核对后继续建档"
            result.entries.append(Entry(id: folder, title: title, code: code,
                identity: WorkSalesIdentity.resolve(fields: ["车牌": code], platform: overview.fields["销售平台"] ?? overview.fields["平台"]),
                overview: overview, directMediaOnly: direct || (isPlainLeaf && !loose.isEmpty), looseAudioNames: loose,
                audioFileCount: audioPaths.filter { direct ? ($0 as NSString).deletingLastPathComponent == folder : contains($0, in: folder) }.count,
                codeWarning: codeWarning, automaticMetadataCode: ZIPImportPreview.automaticCode(overview, names: names)))
        }
        for folder in documents.keys.sorted() {
            try Task.checkCancellation()
            let boundary = workRoots.first { contains(folder, in: $0) }
            if let boundary, blockedRoots.contains(boundary) || primaryDocumentFolders[boundary] != folder { continue }
            let files = documents[folder]!
            if folder.isEmpty && !singleWork && boundary == nil {
                for document in files {
                    do {
                        let preview = try WorkMetadataFileImport.read(document)
                        result.entries.append(Entry(id: document.lastPathComponent, title: preview.title,
                            code: preview.code, identity: preview.identity, overview: preview.overview, metadataURL: document))
                    } catch { result.issues.append(Issue(id: document.lastPathComponent, message: error.localizedDescription)) }
                }
                continue
            }
            guard files.count == 1, let document = files.first else {
                result.issues.append(Issue(id: folder, message: "同目录有多份作品信息，请保留一份明确的资料")); continue
            }
            do {
                let info = try document.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      document.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
                      let size = info.fileSize, size <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
                let handle = try FileHandle(forReadingFrom: document); defer { try? handle.close() }
                let data = try handle.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data()
                guard data.count <= 2 * 1024 * 1024 else { throw ZIPImportPreviewError.large }
                guard let text = String(data: data, encoding: .utf8) else { throw ZIPImportPreviewError.encoding }
                let workRoot = folder.isEmpty ? root : root.appendingPathComponent(folder)
                let overview = WorkPresentation.parseMetadata(text, root: workRoot, document: document)
                try append(overview, folder: boundary ?? folder)
            } catch { result.issues.append(Issue(id: folder, message: error.localizedDescription)) }
        }
        for folder in workRoots where !blockedRoots.contains(folder) {
            try Task.checkCancellation()
            guard primaryDocumentFolders[folder] == nil,
                  !result.issues.contains(where: { contains($0.id, in: folder) }),
                  directoryCodes[folder]?.count == 1 || audioPaths.contains(where: { contains($0, in: folder) })
            else { continue }
            try append(WorkOverview(), folder: folder)
        }
        return result
    }

    static func isMediaFolder(_ name: String) -> Bool {
        let media = WorkFiles.audioExtensions.union(["音声", "音轨", "本篇", "正篇", "特典", "图片", "images", "image", "字幕"])
        return media.contains(name.lowercased())
            || name.range(of: "^(?i:cd|disc)[ _-]?[0-9]+$", options: .regularExpression) != nil
    }

    private static func folderTitle(_ name: String) -> String {
        let parts = name.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let code = parts.first,
              code == code.trimmingCharacters(in: .whitespacesAndNewlines),
              WorkSalesIdentity.resolve(fields: ["车牌": String(code)], platform: nil) != nil else { return name }
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? name : title
    }
}
