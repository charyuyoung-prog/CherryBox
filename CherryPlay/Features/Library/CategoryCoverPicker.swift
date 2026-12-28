import SwiftUI
import SwiftData

struct CategoryCoverPicker: View {
    let filter: LibraryCategoryFilter
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    @State private var selected: UUID?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    init(filter: LibraryCategoryFilter, works: [Work], information: [UUID: LibraryWorkInfo]) {
        self.filter = filter; self.works = works; self.information = information
        _selected = State(initialValue: CategoryCoverPreferences.selected(filter.category, name: filter.coverName))
    }
    var body: some View {
        LibraryNavigationStack {
            List {
                Button { selected = nil } label: {
                    HStack { Text("自动选择作品封面"); Spacer(); if selected == nil { Image(systemName: "checkmark") } }.frame(minHeight: 44)
                }.buttonStyle(.plain)
                WorkCoverChoiceGrid(choices: works.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }.map {
                    .init(id: $0.id, title: $0.displayTitle, url: information[$0.id]?.cover)
                }, selected: $selected, disablesMissing: true)
                Text("仅从当前\(filter.category.title)的关联作品中选择。保存后生效；来源暂不可用时自动使用其他作品封面。")
                    .font(.caption).foregroundStyle(theme.palette.secondaryText)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.scrollContentBackground(.hidden).background { AppAtmosphere() }
                .font(.subheadline).foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("选择\(filter.category.title)封面")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") {
                        do {
                            var related = Set<UUID>()
                            if let selected, let work = works.first(where: { $0.id == selected && !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }) {
                                let overview = try WorkPresentation.overview(relativePath: work.mediaDirectory, archivedData: work.overviewArchive)
                                let source = WorkRoleCVStore.source(for: work, overview: overview)
                                if filter.matches(LibraryWorkInfo(overview: overview, source: source)) { related.insert(work.id) }
                            }
                            try CategoryCoverPreferences.save(selected, category: filter.category, name: filter.coverName, relatedIDs: related)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    } }
                }
        }
    }
}

struct WorkCoverChoice: Identifiable {
    let id: UUID
    let title: String
    let url: URL?
}

/// CV、社团、收藏夹、播放列表共用三列视觉选图；标题只用于无障碍标记。
struct WorkCoverChoiceGrid: View {
    @Environment(\.appLayout) private var adaptive
    let choices: [WorkCoverChoice]
    @Binding var selected: UUID?
    var disablesMissing = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(8)), count: 3), spacing: adaptive.visual(8)) {
            ForEach(choices) { choice in
                Button { selected = choice.id } label: {
                    LocalArtwork(url: choice.url, maximumPixels: 384)
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                        .overlay { RoundedRectangle(cornerRadius: adaptive.visual(8)).strokeBorder(selected == choice.id ? theme.palette.accent : .clear, lineWidth: adaptive.stroke(2)) }
                        .overlay(alignment: .topTrailing) {
                            if selected == choice.id {
                                Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(theme.palette.accent, theme.palette.backgroundBottom).padding(adaptive.visual(4))
                            }
                        }
                }.buttonStyle(.plain).disabled(disablesMissing && choice.url == nil)
                    .accessibilityLabel(choice.title).accessibilityValue(selected == choice.id ? "已选中" : "未选中")
            }
        }
    }
}
