import SwiftUI
import UIKit

struct DLsiteTimelineItem: Identifiable {
    let id: String
    let title: String
    let date: Date
    let time: String
    let cover: URL?
    let url: URL?
    let read: Bool
    var favorite = false
    var canCancel = false
    var tags: [DLsiteTimelineTag] = []
}
struct DLsiteTimelineDay: Identifiable {
    let date: Date
    let items: [DLsiteTimelineItem]
    var id: Date { date }
    static func prepare(_ items: [DLsiteTimelineItem]) -> [Self] {
        let groups = Dictionary(grouping: items, by: { ListeningHistory.calendar.startOfDay(for: $0.date) })
        return groups.keys.sorted(by: >).map { day in
            Self(date: day, items: groups[day, default: []].sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date })
        }
    }
}

struct DLsiteTimelineCancelChoice: Identifiable { let id: String; let title: String }

struct DLsiteUpdatesTimeline: View {
    let days: [DLsiteTimelineDay]
    var allowsCancellation = true
    var ascending = false
    var showsRowActions = true
    @State private var copiedURL: URL?
    let setRead: (String) -> Void
    var toggleFavorite: (String) -> Void = { _ in }
    var deleteArchived: (String) -> Void = { _ in }
    @State private var pendingDeletion: String?
    var cancel: (String) -> Void = { _ in }
    var cancelChoices: (String) -> [DLsiteTimelineCancelChoice] = { _ in [] }
    var cancelChoice: (String) -> Void = { _ in }
    @State private var cancelling: String?
    @Environment(\.appTheme) private var theme
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            ForEach(ascending ? Array(days.reversed()) : days) { day in
                Label(day.date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))), systemImage: "calendar")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.palette.secondaryText)
                LazyVStack(spacing: 0) {
                    ForEach(ascending ? Array(day.items.reversed()) : day.items) { item in
                        HStack(alignment: .top, spacing: 12) {
                            Text(item.time).font(.system(size: 11)).foregroundStyle(theme.palette.secondaryText).frame(width: 36)
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(alignment: .top, spacing: 12) {
                                    Color.clear.frame(width: 96)
                                        .overlay {
                                            GeometryReader { geometry in
                                                artwork(item.cover).frame(width: geometry.size.width, height: geometry.size.height)
                                            }
                                        }.clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(item.title).workNamePrivacy().font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                        Spacer(minLength: 6)
                                        VStack(alignment: .leading, spacing: 6) {
                                            PickTagLayout(spacing: 6) {
                                                ForEach(item.tags.filter { $0.kind != .code && $0.kind != .language }) { tag in
                                                    metadataChip(tag)
                                                }
                                            }
                                            PickTagLayout(spacing: 6) {
                                                ForEach(item.tags.filter { $0.kind == .code || $0.kind == .language }) { tag in
                                                    metadataChip(tag)
                                                }
                                            }
                                        }
                                    }.frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                                }.fixedSize(horizontal: false, vertical: true)
                                    .padding(12).homeGlass(radius: 18, showsFlowers: false)
                                if showsRowActions {
                                    HStack(spacing: 8) {
                                        HStack(spacing: 8) {
                                            Button { toggleFavorite(item.id) } label: {
                                                RosterToolIcon(symbol: item.favorite ? "star.fill" : "star", active: item.favorite, subdued: true, hitWidth: AppLayout.compactToolDiameter)
                                            }.disabled(!allowsCancellation).accessibilityLabel(item.favorite ? "取消收藏" : "收藏动态")
                                            Button { setRead(item.id) } label: {
                                                Text(item.read ? "恢复未读" : "已读").font(.caption).modifier(RosterSummaryFrame(enlarged: false)).frame(minHeight: AppLayout.interactionHeight)
                                            }
                                            if item.read {
                                                Button { pendingDeletion = item.id } label: {
                                                    RosterToolIcon(symbol: "trash", subdued: true, hitWidth: AppLayout.compactToolDiameter)
                                                }.disabled(!allowsCancellation).accessibilityLabel("删除这条归档")
                                            }
                                            if item.canCancel {
                                                let choices = cancelChoices(item.id)
                                                Button {
                                                    if choices.count > 1 { cancelling = item.id } else { cancel(item.id) }
                                                } label: {
                                                    Text("取关").font(.caption).modifier(RosterSummaryFrame(enlarged: false)).frame(minHeight: AppLayout.interactionHeight)
                                                }.disabled(!allowsCancellation)
                                                    .popover(isPresented: Binding(get: { cancelling == item.id }, set: { if !$0 { cancelling = nil } }), attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                                                        CompactOptionPopover(rowCount: choices.count) {
                                                            ForEach(choices) { choice in
                                                                CompactOptionRow(title: "取关 " + choice.title, selected: false) {
                                                                    cancelChoice(choice.id); cancelling = nil
                                                                }
                                                            }
                                                        }
                                                    }
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        HStack(spacing: 8) {
                                            if let url = item.url {
                                                Link(destination: url) { RosterToolIcon(symbol: "safari", subdued: true, hitWidth: AppLayout.compactToolDiameter) }.accessibilityLabel("浏览器打开作品")
                                                Button {
                                                    UIPasteboard.general.url = url
                                                    copiedURL = url
                                                } label: {
                                                    RosterToolIcon(symbol: copiedURL == url ? "checkmark" : "link", subdued: true, hitWidth: AppLayout.compactToolDiameter)
                                                }.accessibilityLabel(copiedURL == url ? "链接已复制，再次复制链接" : "复制作品链接")
                                            }
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.bottom, 12)
                        .background(alignment: .topLeading) {
                            GeometryReader { geometry in
                                let dotCenterY: CGFloat = 17
                                Rectangle().fill(theme.palette.accent.opacity(0.18))
                                    .frame(width: 1, height: max(0, geometry.size.height - dotCenterY))
                                    .offset(x: 17.5, y: dotCenterY)
                                Circle().fill(theme.palette.accent).frame(width: 6, height: 6)
                                    .offset(x: 15, y: dotCenterY - 3)
                            }.allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .confirmationDialog("删除这条归档？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let id = pendingDeletion { deleteArchived(id) }
                pendingDeletion = nil
            }
        }
    }
    private func metadataChip(_ tag: DLsiteTimelineTag) -> some View {
        WorkDetailMetadataChip(title: tag.kind.title, value: tag.value, color: tag.ink(for: theme))
    }
    private func artwork(_ url: URL?) -> some View {
        DLsiteUpdateArtwork(url: url)
    }
}

/// 与关注清单共用控件外观；状态只改变强调色，不改变控件尺寸。
struct DLsiteUpdatesControls: View {
    @Binding var archived: Bool
    @Binding var favoritesOnly: Bool
    @Binding var ascending: Bool
    @Binding var showsRowActions: Bool
    let count: Int
    var filter: (() -> Void)? = nil
    var filterActive = false
    var dates: (() -> Void)? = nil
    var datesActive = false
    let manageSymbol: String
    let manage: () -> Void
    let clear: () -> Void
    @Environment(\.appTheme) private var theme
    var body: some View {
        RosterControlsRow(enlarged: false, keepsSingleLine: true) {
            Button {
                if favoritesOnly { favoritesOnly = false; archived = false }
                else if archived { archived = false; favoritesOnly = true }
                else { archived = true }
            } label: {
                Text("\(count) 条 · " + (favoritesOnly ? "收藏" : archived ? "归档" : "未读"))
                    .font(.caption).foregroundStyle(archived || favoritesOnly ? theme.palette.accent : theme.palette.secondaryText)
                    .modifier(RosterSummaryFrame(enlarged: false)).frame(minHeight: AppLayout.interactionHeight)
            }.accessibilityLabel("切换未读、归档与收藏")
        } tools: {
            Button(action: manage) {
                RosterToolIcon(symbol: manageSymbol, subdued: true, hitWidth: AppLayout.compactToolDiameter)
            }.accessibilityLabel("管理关注列表")
            if let dates {
                Button(action: dates) {
                    RosterToolIcon(symbol: "calendar", active: datesActive, subdued: true)
                }.accessibilityLabel("选择动态起始日期")
            }
            if let filter {
                Button(action: filter) {
                    RosterToolIcon(symbol: "line.3.horizontal.decrease", active: filterActive, subdued: true)
                }.accessibilityLabel("按创作者筛选")
            }
            Button { showsRowActions.toggle() } label: {
                RosterToolIcon(symbol: showsRowActions ? "chevron.up" : "chevron.down", subdued: true)
            }.accessibilityLabel(showsRowActions ? "收起动态操作" : "展开动态操作")
            Button { ascending.toggle() } label: {
                RosterToolIcon(symbol: ascending ? "arrow.up" : "arrow.down", subdued: true)
            }.accessibilityLabel(ascending ? "正序，点击切换倒序" : "倒序，点击切换正序")
            if archived {
                Button(action: clear) { RosterToolIcon(symbol: "trash", subdued: true) }
                    .disabled(count == 0).accessibilityLabel("清空归档")
            }
        }.buttonStyle(.plain).padding(.top, 6).padding(.bottom, 12)
    }
}

struct DLsiteUpdateArtwork: View {
    let url: URL?
    var body: some View {
        if let url, !url.isFileURL {
            AsyncImage(url: url.scheme == nil ? URL(string: "https:" + url.absoluteString) : url) { image in image.resizable().scaledToFill().artworkPrivacy() }
                placeholder: { LocalArtwork(url: nil) }
        } else { LocalArtwork(url: url) }
    }
}

/// 不使用Swift随机Hasher；同一类同名身份在重启、排序和不同提醒页保持颜色。
struct DLsiteTimelineTag: Identifiable {
    enum Kind: String {
        case cv, circle, code, language

        var title: String {
            switch self { case .cv: "CV"; case .circle: "社团"; case .code: "编号"; case .language: "语言" }
        }
    }
    let kind: Kind
    let value: String
    var id: String { kind.rawValue + "|" + value }
    var identityHue: Double {
        var hash: UInt64 = 14695981039346656037
        for byte in (kind.rawValue + "|" + value.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping).utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return Double(hash % 3600) / 3600
    }
    func ink(for theme: AppTheme) -> Color {
        if kind == .code { return PickTagColor.gray.ink(for: theme) }
        if kind == .language { return PickTagColor.lavender.ink(for: theme) }
        return Color(hue: identityHue, saturation: theme == .day ? 0.65 : 0.28, brightness: theme == .day ? 0.56 : 0.96)
    }
}


struct DLsiteUpdatesUndoBanner: View {
    let title: String
    let canUndo: Bool
    let undo: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13))
            Spacer(minLength: 0)
            Button("撤回", action: undo)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                .frame(minHeight: AppLayout.interactionHeight)
                .disabled(!canUndo)
            Button(action: dismiss) {
                RosterToolIcon(symbol: "xmark", subdued: true)
            }.accessibilityLabel("关闭撤回提示")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .homeGlass(radius: 12, showsFlowers: false)
    }
}


enum DLsiteReminderDates {
    static var available: ClosedRange<Date> {
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: .now)
        let earliest = calendar.date(from: DateComponents(year: 2020, month: 1, day: 1)) ?? today
        return earliest...today
    }

    static var defaultStart: Date {
        let calendar = ListeningHistory.calendar
        let today = available.upperBound
        return max(available.lowerBound, calendar.date(byAdding: .day, value: -364, to: today) ?? today)
    }

    static func latestEnd(startingAt start: Date) -> Date {
        let calendar = ListeningHistory.calendar
        let anniversary = calendar.date(byAdding: .year, value: 1, to: start) ?? start
        let lastDay = calendar.date(byAdding: .day, value: -1, to: anniversary) ?? start
        return max(start, min(available.upperBound, lastDay))
    }

    static func bounds(for month: RosterDateRange, within allowed: ClosedRange<Date>) -> ClosedRange<Date>? {
        guard let year = month.year else { return nil }
        let calendar = ListeningHistory.calendar
        guard let first = calendar.date(from: DateComponents(year: year, month: month.month ?? 1, day: 1)),
              let next = calendar.date(byAdding: month.month == nil ? .year : .month, value: 1, to: first),
              let last = calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
        let lower = min(allowed.upperBound, max(allowed.lowerBound, first))
        let upper = max(lower, min(allowed.upperBound, last))
        return lower...upper
    }

    static func month(containing date: Date) -> RosterDateRange {
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: date)
        return RosterDateRange(year: parts.year, month: parts.month)
    }

    static func sourceRange(_ range: ClosedRange<Date>) -> ClosedRange<Date> {
        let calendar = ListeningHistory.calendar
        var sourceCalendar = Calendar(identifier: .gregorian)
        sourceCalendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? calendar.timeZone
        func sourceDay(_ date: Date) -> Date {
            sourceCalendar.date(from: calendar.dateComponents([.year, .month, .day], from: date)) ?? date
        }
        return sourceDay(range.lowerBound)...sourceDay(range.upperBound)
    }
}

struct DLsiteSourceFilterSheet: View {
    struct Source: Identifiable { let id: String; let name: String }
    let kind: String
    let sources: [Source]
    @Binding var selection: Set<String>
    @State private var draft: Set<String> = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        let matches = sources.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        VStack(spacing: 16) {
            HStack {
                Text(kind + "筛选").font(.system(.title3, design: .serif).weight(.bold))
                Spacer()
                Button { dismiss() } label: { RosterToolIcon(symbol: "xmark", subdued: true, pageAction: true) }
                    .accessibilityLabel("关闭筛选")
            }.padding(.top, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                TextField("搜索" + kind, text: $query).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清除搜索")
                }
            }.padding(.vertical, 6)
            ScrollView {
                if matches.isEmpty {
                    Text("没有匹配的创作者").font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                    ForEach(matches) { source in
                        let selected = draft.contains(source.id)
                        Button {
                            if draft.remove(source.id) == nil { draft.insert(source.id) }
                        } label: {
                            Text(source.name)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity, minHeight: AppLayout.interactionHeight)
                                .padding(.horizontal, 6)
                                .background(theme.palette.accent.opacity(selected ? 0.24 : 0.08), in: Capsule())
                        }.accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(12)
            }
            .scrollDismissesKeyboard(.interactively)
            .homeGlass(radius: 20, showsFlowers: false)
            HStack {
                Button("重置") { draft.removeAll() }
                Spacer()
                Text("已选 \(draft.count) 项").foregroundStyle(theme.palette.secondaryText)
                Spacer()
                Button("应用") { selection = draft; dismiss() }
            }.font(.footnote.weight(.medium)).padding(.bottom, 12)
        }
        .padding(.horizontal, 20)
        .foregroundStyle(theme.palette.primaryText)
        .buttonStyle(.plain)
        .background { HomeAtmosphere() }
        .onAppear { draft = selection }
    }
}
