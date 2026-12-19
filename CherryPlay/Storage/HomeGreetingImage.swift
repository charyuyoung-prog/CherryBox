import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 每份问候独立持有原图副本与裁剪参数，不修改名片照片。
nonisolated struct HomeGreetingImage: Codable, Equatable, Identifiable, Sendable {
    var filename: String
    var turns = 0
    var zoom = 1.0
    var horizontal = 0.5
    var vertical = 0.5
    var adjustment: ArtworkAdjustment? = nil
    var id: String { filename }
    var relativePath: String { "GreetingImages/" + filename }
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "gif", "bmp"]
    static func validFilename(_ name: String) -> Bool {
        let url = URL(fileURLWithPath: name)
        return name == url.lastPathComponent && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
            && extensions.contains(url.pathExtension.lowercased())
    }
    var valid: Bool {
        guard adjustment?.valid != false else { return false }
        return Self.validFilename(filename) && (0...3).contains(turns) && zoom.isFinite && (1...4).contains(zoom)
        && horizontal.isFinite && (0...1).contains(horizontal) && vertical.isFinite && (0...1).contains(vertical)
    }
    func url() throws -> URL {
        guard valid else { throw CocoaError(.fileReadInvalidFileName) }
        return try ArchiveAssets.greeting(filename)
    }
    static func store(_ data: Data, editing: HomeGreetingImageEditing) throws -> Self {
        guard data.count <= 64 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              let ext = UTType(type as String)?.preferredFilenameExtension, extensions.contains(ext) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let result = Self(filename: UUID().uuidString + "." + ext)
        guard editing.protect(result.filename) else { throw CancellationError() }
        let file = try result.url()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return result
    }
}

/// 草稿可能尚未写入偏好；编辑页和父级设置页分别持有保护，交接时允许重叠。
nonisolated final class HomeGreetingImageEditing: @unchecked Sendable {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var owners: [UUID: Set<String>] = [:]
        var closed = Set<UUID>()
    }
    private static let state = State()
    private let id = UUID()
    var isClosed: Bool {
        Self.state.lock.lock(); defer { Self.state.lock.unlock() }
        return Self.state.closed.contains(id)
    }
    @discardableResult func protect(_ filename: String) -> Bool {
        Self.state.lock.lock(); defer { Self.state.lock.unlock() }
        guard !Self.state.closed.contains(id) else { return false }
        Self.state.owners[id, default: []].insert(filename)
        return true
    }
    func close() {
        Self.state.lock.lock(); defer { Self.state.lock.unlock() }
        Self.state.owners.removeValue(forKey: id)
        Self.state.closed.insert(id)
    }
    static func isProtected(_ filename: String) -> Bool {
        state.lock.lock(); defer { state.lock.unlock() }
        return state.owners.values.contains { $0.contains(filename) }
    }
    deinit {
        Self.state.lock.lock(); defer { Self.state.lock.unlock() }
        Self.state.owners.removeValue(forKey: id)
        Self.state.closed.remove(id)
    }
}
