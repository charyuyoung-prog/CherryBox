import Foundation

nonisolated enum HomeModulePreferences {
    static let key = "home.modules.order"
    static let hiddenKey = "home.modules.hidden"
    enum Module: String, CaseIterable, Identifiable, Sendable {
        case header, greeting, continuing, duty, invitation, newcomer, ranking, reunion, later, frequent
        var id: String { rawValue }
        var title: String {
            switch self {
            case .header: "首页题头"
            case .greeting: "人物问候"
            case .continuing: "继续指名"
            case .duty: "本日出勤"
            case .invitation: "今天想见"
            case .newcomer: "最近加入"
            case .ranking: "我的指名榜"
            case .reunion: "好久不见"
            case .later: "稍后再听"
            case .frequent: "常听作品"
            }
        }
    }
    // header保留为旧存档标识；不再属于可选模块或排序内容。
    static var selectableModules: [Module] { Module.allCases.filter { $0 != .header } }

    static func read(_ value: String) -> [Module] {
        guard value.utf8.count <= 4096, let data = value.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return selectableModules }
        var seen = Set<Module>()
        let requested = names.compactMap(Module.init(rawValue:))
            .filter { $0 != .header && seen.insert($0).inserted }
        return requested + selectableModules.filter { !seen.contains($0) }
    }
    static func encoded(_ order: [Module]) throws -> String {
        guard order.count == selectableModules.count, Set(order) == Set(selectableModules) else { throw CocoaError(.coderInvalidValue) }
        return String(decoding: try JSONEncoder().encode(order.map(\.rawValue)), as: UTF8.self)
    }
    static func headerEnabled(_ enabled: Bool, legacyHidden: String) -> Bool {
        enabled && !(validEncoded(legacyHidden) && decodedNames(legacyHidden).contains(Module.header.rawValue))
    }

    static func hidden(_ value: String, order: String? = nil) -> Set<Module> {
        let names = validEncoded(value) ? decodedNames(value) : []
        var modules = Set(names.compactMap(Module.init(rawValue:)).filter { $0 != .header })
        if let order, !decodedNames(order).contains(Module.frequent.rawValue) {
            modules.insert(.frequent)
        }
        return modules
    }

    private static func decodedNames(_ value: String) -> [String] {
        guard value.utf8.count <= 4096 else { return [] }
        return (try? JSONDecoder().decode([String].self, from: Data(value.utf8))) ?? []
    }
    static func encodedHidden(_ modules: Set<Module>) throws -> String {
        String(decoding: try JSONEncoder().encode(selectableModules.filter { modules.contains($0) }.map(\.rawValue)), as: UTF8.self)
    }
    static func validEncoded(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard value.utf8.count <= 4096, let data = value.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data), names.count <= 32,
              Set(names).count == names.count else { return false }
        return names.allSatisfy { Module(rawValue: $0) != nil }
    }
}

nonisolated struct HomeFrequentWorksPreferences: Codable, Equatable, Sendable {
    static let key = "home.frequentWorks"
    static let limits = [3, 4, 5, 6, 8]

    enum Mode: String, Codable, CaseIterable, Sendable {
        case stories, people

        var title: String {
            switch self {
            case .stories: "故事"
            case .people: "人物"
            }
        }
    }

    var listID: UUID?
    var mode: Mode = .stories
    var limit = 4
    var workOrder: [UUID]?

    func orderedWorkIDs(_ memberIDs: [UUID]) -> [UUID] {
        guard let workOrder else { return memberIDs }
        var remaining = Set(memberIDs)
        let pinned = workOrder.filter { remaining.remove($0) != nil }
        return pinned + memberIDs.filter { remaining.remove($0) != nil }
    }

    static func read(_ value: String) -> Self {
        decoded(value) ?? Self()
    }

    static func validEncoded(_ value: String) -> Bool {
        value.isEmpty || decoded(value) != nil
    }

    func encoded() throws -> String {
        guard Self.limits.contains(limit) else { throw CocoaError(.coderInvalidValue) }
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumEncodedSize else { throw CocoaError(.coderInvalidValue) }
        return String(decoding: data, as: UTF8.self)
    }

    private static let maximumEncodedSize = 1024 * 1024

    private static func decoded(_ value: String) -> Self? {
        guard value.utf8.count <= maximumEncodedSize,
              let preferences = try? JSONDecoder().decode(Self.self, from: Data(value.utf8)),
              limits.contains(preferences.limit) else { return nil }
        return preferences
    }
}
