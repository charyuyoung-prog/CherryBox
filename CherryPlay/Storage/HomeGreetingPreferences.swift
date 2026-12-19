import Foundation

/// 独立于经典题头的人物问候设置；保存人物身份、用户文案及可选的计时日期。
nonisolated struct HomeGreetingPreferences: Codable, Equatable, Sendable {
    static let styleLimit = 8
    static let messageLimit = 50
    static let fontSizeRange = 12.0...28.0
    static let defaultFontSize = 17.0
    static let key = "home.greeting.configuration"
    static let landscapeKey = "home.greeting.landscape.configuration"
    /// 旧的屏幕方向配置仅用于保留已有资料；首页只使用一份、两种版式的配置。
    static func readForHome(_ value: String, legacy: String) -> Self {
        var result = read(value.isEmpty ? legacy : value)
        if result.unified == true { return result }
        var groups = [Arrangement(layout: result.layout, source: result.source,
                                  fixedPersonID: result.fixedPersonID, entries: result.entries)]
        if let alternate = result.alternate { groups.append(alternate) }
        if !value.isEmpty && !legacy.isEmpty {
            let old = read(legacy)
            groups.append(Arrangement(layout: old.layout, source: old.source,
                                      fixedPersonID: old.fixedPersonID, entries: old.entries))
            if let alternate = old.alternate { groups.append(alternate) }
        }
        var merged: [Entry] = []
        for group in groups {
            for var entry in group.entries {
                entry.position = entry.position ?? (group.layout == .horizontal ? .right : .bottom)
                if merged.contains(where: { $0.personID == entry.personID && $0.message == entry.message
                    && $0.image == entry.image && $0.fontSize == entry.fontSize && $0.position == entry.position
                    && $0.resolvedAlignment == entry.resolvedAlignment
                    && $0.resizesDialogue == entry.resizesDialogue && $0.counter == entry.counter }) { continue }
                if merged.contains(where: { $0.id == entry.id }) {
                    entry.styleID = entry.personID + ".legacy.\(merged.count)"
                }
                merged.append(entry)
            }
        }
        result.entries = merged
        result.alternate = nil
        result.unified = true
        return result
    }
    static func allEntries(in strings: [String: String]) -> [Entry] {
        let portrait = strings[key] ?? ""
        let landscape = strings[landscapeKey] ?? portrait
        return read(portrait).allConfiguredEntries + read(landscape).allConfiguredEntries
    }
    enum Layout: String, Codable, CaseIterable, Identifiable, Sendable {
        case horizontal, vertical
        var id: String { rawValue }
        // horizontal 的台词位于右侧窄列；vertical 的台词横向铺在底部。
        var title: String { self == .horizontal ? "竖版" : "横版" }
    }
    enum Position: String, Codable, CaseIterable, Identifiable, Sendable {
        case top, bottom, left, right, center
        case topLeft, topRight, bottomLeft, bottomRight

        enum Horizontal: String, CaseIterable, Sendable { case left = "左", center = "中", right = "右" }
        enum Vertical: String, CaseIterable, Sendable { case top = "上", center = "中", bottom = "下" }

        var id: String { rawValue }
        var horizontal: Horizontal {
            switch self {
            case .left, .topLeft, .bottomLeft: .left
            case .right, .topRight, .bottomRight: .right
            case .top, .center, .bottom: .center
            }
        }
        var vertical: Vertical {
            switch self {
            case .top, .topLeft, .topRight: .top
            case .bottom, .bottomLeft, .bottomRight: .bottom
            case .left, .center, .right: .center
            }
        }

        init(horizontal: Horizontal, vertical: Vertical) {
            self = switch (horizontal, vertical) {
            case (.left, .top): .topLeft
            case (.center, .top): .top
            case (.right, .top): .topRight
            case (.left, .center): .left
            case (.center, .center): .center
            case (.right, .center): .right
            case (.left, .bottom): .bottomLeft
            case (.center, .bottom): .bottom
            case (.right, .bottom): .bottomRight
            }
        }
    }
    enum TextAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
        case left, center, right, justified
        var id: String { rawValue }
        var title: String {
            switch self { case .left: "左对齐"; case .center: "居中"; case .right: "右对齐"; case .justified: "两端对齐" }
        }
        var symbol: String {
            switch self { case .left: "text.alignleft"; case .center: "text.aligncenter"; case .right: "text.alignright"; case .justified: "text.justify" }
        }
    }
    enum Source: String, Codable, Sendable { case fixed, random }
    enum ContentMode: String, Codable, CaseIterable, Sendable {
        case dialogue, countUp, countDown

        var title: String {
            switch self {
            case .dialogue: "对白"
            case .countUp: "正计时"
            case .countDown: "倒计时"
            }
        }

        var defaultMessage: String {
            switch self {
            case .dialogue: ""
            case .countUp: "喜欢你已经{天数}天"
            case .countDown: "距离新作发售还有{天数}天"
            }
        }
    }
    struct DayCounter: Codable, Equatable, Sendable {
        static let placeholder = "{天数}"
        var mode: ContentMode
        var day: DateComponents

        static var calendar: Calendar { Calendar(identifier: .gregorian) }

        init(mode: ContentMode, date: Date) {
            self.mode = mode
            day = Self.calendar.dateComponents([.year, .month, .day], from: date)
        }

        var date: Date? { Self.calendar.date(from: day) }
        var valid: Bool {
            mode != .dialogue && day.year != nil && day.month != nil && day.day != nil
                && day.isValidDate(in: Self.calendar)
        }

        func dayCount(at now: Date) -> Int? {
            let calendar = Self.calendar
            guard let date = calendar.date(from: day) else { return nil }
            let elapsed = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                  to: calendar.startOfDay(for: now)).day ?? 0
            return max(0, mode == .countUp ? elapsed : -elapsed)
        }

        static func formattedDays(_ days: Int) -> String {
            let digits = String(min(max(0, days), 9999))
            return (digits.count == 1 ? "0" : "") + digits + (days > 9999 ? "+" : "")
        }

        func render(_ message: String, at now: Date) -> String {
            guard let days = dayCount(at: now) else { return message }
            return message.replacingOccurrences(of: Self.placeholder, with: Self.formattedDays(days))
        }
    }
    struct Entry: Codable, Equatable, Identifiable, Sendable {
        var personID: String
        var message: String
        var image: HomeGreetingImage? = nil
        var fontSize: Double? = nil
        var resolvedFontSize: Double { fontSize ?? HomeGreetingPreferences.defaultFontSize }
        var styleID: String? = nil
        var position: Position? = nil
        var id: String { styleID ?? personID }
        var resolvedPosition: Position { position ?? .right }
        /// 可选字段兼容已有样式；旧配置不改写就保持左对齐。
        var alignment: TextAlignment? = nil
        var resolvedAlignment: TextAlignment { alignment ?? .left }
        var adaptiveDialogueSize: Bool? = nil
        var resizesDialogue: Bool { adaptiveDialogueSize == true }
        var counter: DayCounter? = nil
        var contentMode: ContentMode { counter?.mode ?? .dialogue }
        func displayMessage(at date: Date = .now) -> String {
            counter?.render(message, at: date) ?? message
        }
    }
    struct Arrangement: Codable, Equatable, Sendable {
        var layout: Layout
        var source: Source
        var fixedPersonID: String
        var entries: [Entry]
        var valid: Bool { Self.preferences(layout: layout, source: source, fixedPersonID: fixedPersonID, entries: entries).valid }
        private static func preferences(layout: Layout, source: Source, fixedPersonID: String, entries: [Entry]) -> HomeGreetingPreferences {
            var value = HomeGreetingPreferences()
            value.layout = layout; value.source = source; value.fixedPersonID = fixedPersonID; value.entries = entries
            return value
        }
    }
    var unified: Bool? = nil
    var alternate: Arrangement? = nil
    var allConfiguredEntries: [Entry] { entries + (alternate?.entries ?? []) }
    var canAddStyle: Bool { entries.count < Self.styleLimit }
    mutating func selectLayout(_ next: Layout) {
        guard next != layout else { return }
        let previous = Arrangement(layout: layout, source: source, fixedPersonID: fixedPersonID, entries: entries)
        let target = alternate?.layout == next ? alternate : nil
        layout = next
        source = target?.source ?? .fixed
        fixedPersonID = target?.fixedPersonID ?? ""
        entries = target?.entries ?? []
        alternate = previous
    }
    var enabled = false
    var layout = Layout.horizontal
    var source = Source.fixed
    var fixedPersonID = ""
    var entries: [Entry] = []

    var valid: Bool {
        (alternate == nil || alternate?.layout != layout && alternate?.valid == true)
        && entries.count <= 100 && fixedPersonID.count <= 8192 && !fixedPersonID.contains(where: { $0.isNewline })
        && Set(entries.map(\.id)).count == entries.count
        && entries.allSatisfy { !$0.personID.isEmpty && $0.personID.count <= 8192
            && !$0.personID.contains(where: { $0.isNewline }) && $0.message.count <= 1000
            && ($0.image?.valid ?? true)
            && ($0.counter == nil || ($0.counter?.valid == true && $0.message.contains(DayCounter.placeholder)))
            && Self.fontSizeRange.contains($0.resolvedFontSize) }
    }
    static func read(_ value: String) -> Self {
        guard value.utf8.count <= 2 * 1024 * 1024, let data = value.data(using: .utf8),
              let result = try? JSONDecoder().decode(Self.self, from: data), result.valid else { return Self() }
        var normalized = result
        for index in normalized.entries.indices {
            normalized.entries[index].message = String(normalized.entries[index].message.prefix(messageLimit))
        }
        if let entries = normalized.alternate?.entries {
            normalized.alternate?.entries = entries.map { entry in
                var entry = entry; entry.message = String(entry.message.prefix(messageLimit)); return entry
            }
        }
        return normalized
    }
    static func validEncoded(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard value.utf8.count <= 2 * 1024 * 1024, let data = value.data(using: .utf8),
              let result = try? JSONDecoder().decode(Self.self, from: data) else { return false }
        return result.valid
    }
    func encoded() throws -> String {
        guard valid else { throw CocoaError(.coderInvalidValue) }
        guard allConfiguredEntries.allSatisfy({ $0.message.count <= Self.messageLimit }) else { throw CocoaError(.coderInvalidValue) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
    func available(in visibleIDs: Set<String>) -> [Entry] {
        entries.filter { visibleIDs.contains($0.personID)
            && !$0.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    /// 普通更新保留当前人物；真正返回首页时重抽，多位候选时排除上次人物。
    func randomID(in visibleIDs: Set<String>, retaining current: String, refresh: Bool = false) -> String {
        let ids = available(in: visibleIDs).map(\.id)
        if refresh && enabled && source == .random {
            let choices = ids.count > 1 ? ids.filter { $0 != current } : ids
            return choices.randomElement() ?? ""
        }
        return ids.contains(current) ? current : ids.randomElement() ?? ""
    }
}
