import SwiftUI
import SwiftData

/// 从故事清单选择要添加到音轨收藏夹的音轨。
struct WorkAudioPicker: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    let onSaved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var groups: [PresentedTrackGroup] = []
    @State private var selected = Set<UUID>()
    @State private var loading = true
    @State private var error: String?
    @State private var destination = false

    private var items: [PresentedTrack] { groups.flatMap(\.tracks) }

    var body: some View {
        LibraryNavigationStack {
            List {
                if loading { ProgressView("正在读取音频…") }
                else if items.isEmpty { Text("没有可加入的音轨。") }
                ForEach(groups) { group in
                    Section {
                        WorkTrackFolderHeading(title: group.title, isEmpty: group.tracks.isEmpty)
                        ForEach(group.tracks) { item in
                            Button {
                                if !selected.insert(item.id).inserted { selected.remove(item.id) }
                            } label: {
                                HStack(spacing: adaptive.visual(8)) {
                                    Text(item.title)
                                        .font(.subheadline)
                                        .lineLimit(2)
                                        .foregroundStyle(theme.palette.primaryText)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.vertical, adaptive.visual(8))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityValue(selected.contains(item.id) ? "已选" : "未选")
                                .modifier(WorkChecklistRow(compactInsets: true, last: item.id == group.tracks.last?.id))
                        }
                    }.listSectionSeparator(.hidden)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .modifier(WorkPlaylistListStyle())
            .styledNavigationTitle("添加到音轨收藏夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { destination = true } label: { PageActionSymbol(symbol: "chevron.right") }
                        .accessibilityLabel("下一步")
                        .disabled(selected.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !items.isEmpty {
                    PlaylistSelectionBar(count: selected.count, total: items.count, unit: "轨") { all in
                        selected = all ? Set(items.map(\.id)) : []
                    }
                }
            }
            .task {
                guard loading else { return }
                do {
                    let content = try await TrackStore.loadPresentation(for: work, context: context)
                    guard !Task.isCancelled else { return }
                    groups = content.groups.compactMap { group in
                        var copy = group
                        copy.tracks = group.tracks.filter { WorkVisibility.allowsAudio(path: $0.relativePath, in: work) }
                        return copy.tracks.isEmpty ? nil : copy
                    }
                    selected = Set(items.map(\.id))
                } catch { self.error = error.localizedDescription }
                loading = false
            }
            .sheet(isPresented: $destination) {
                WorkTracksDestinationPicker(tracks: work.sourceTracks.filter { selected.contains($0.id) }.sorted { $0.defaultOrder < $1.defaultOrder }) {
                    onSaved(); dismiss()
                }
            }
        }.tint(theme.palette.accent)
    }
}

struct WorkTracksDestinationPicker: View {
    let tracks: [Track]
    var usesPlayerSheetStyle = false
    var onClose: (() -> Void)? = nil
    let onSaved: () -> Void
    @Query(sort: \TrackCollection.position) private var lists: [TrackCollection]
    @Environment(\.modelContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var selectedListIDs = Set<UUID>()
    @State private var creating = false
    @State private var name = ""

    private var addedIDs: Set<UUID> {
        guard let first = tracks.first else { return [] }
        let initial = Set(first.collectionItems.compactMap { $0.collection?.id })
        return tracks.dropFirst().reduce(into: initial) { result, track in
            result.formIntersection(track.collectionItems.compactMap { $0.collection?.id })
        }
    }

    var body: some View {
        let completedIDs = addedIDs
        let destinations = lists.movingToFront { completedIDs.contains($0.id) }
        let available = destinations.filter { !completedIDs.contains($0.id) }
        let selectedLists = available.filter { selectedListIDs.contains($0.id) }
        return LibraryNavigationStack {
            CollectionDestinationList(destinations: destinations, addedIDs: completedIDs,
                                      selection: $selectedListIDs, unit: "个音轨收藏夹",
                                      createTitle: "新建音轨收藏夹", symbol: "music.note.list",
                                      create: { creating = true }, name: { $0.name })
            .styledNavigationTitle("选择音轨收藏夹")
            .toolbar(usesPlayerSheetStyle ? .visible : .automatic, for: .navigationBar)
            .toolbarBackground(usesPlayerSheetStyle ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: closePicker) { PageActionSymbol(symbol: "chevron.left") }
                        .accessibilityLabel("返回")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard !selectedLists.isEmpty else { return }
                        do {
                            try CollectionStore.addTracks(tracks, to: selectedLists, context: context)
                            closePicker()
                            onSaved()
                        } catch { self.error = error.localizedDescription }
                    } label: { PageActionSymbol(symbol: "checkmark") }
                    .accessibilityLabel("确认添加到音轨收藏夹")
                    .disabled(selectedLists.isEmpty || tracks.isEmpty)
                }
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .alert("新建音轨收藏夹", isPresented: $creating) {
                TextField("名称", text: $name)
                Button("取消", role: .cancel) { name = "" }
                Button("创建") {
                    do { try CollectionStore.create(name: name, kind: .tracks, context: context); name = "" }
                    catch { self.error = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func closePicker() {
        if let onClose { onClose() }
        else { dismiss() }
    }

}

/// 收藏夹与音轨收藏夹共用勾选草稿，写入由各自的确认按钮处理。
struct CollectionDestinationList<Destination: Identifiable>: View where Destination.ID == UUID {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    let destinations: [Destination]
    let addedIDs: Set<UUID>
    @Binding var selection: Set<UUID>
    let unit: String
    let createTitle: String
    let symbol: String
    let create: () -> Void
    let name: (Destination) -> String

    var body: some View {
        let available = destinations.filter { !addedIDs.contains($0.id) }
        List {
            Section {
                Button(action: create) {
                    Label(createTitle, systemImage: "plus")
                        .frame(minHeight: AppLayout.interactionHeight)
                }
                .modifier(WorkChecklistRow(compactInsets: true, first: true, last: true))
            }
            .listSectionSeparator(.hidden)
            if !destinations.isEmpty {
                Section {
                    ForEach(destinations) { list in
                        destinationRow(list, added: addedIDs.contains(list.id))
                            .modifier(WorkChecklistRow(compactInsets: true, first: list.id == destinations.first?.id,
                                                       last: list.id == destinations.last?.id))
                    }
                }
                .listSectionSeparator(.hidden)
            }
        }
        .modifier(WorkPlaylistListStyle())
        .safeAreaInset(edge: .bottom) {
            if !available.isEmpty {
                let count = available.filter { selection.contains($0.id) }.count
                PlaylistSelectionBar(count: count, total: available.count, unit: unit) { all in
                    selection = all ? Set(available.map(\.id)) : []
                }
            }
        }
    }

    private func destinationRow(_ list: Destination, added: Bool) -> some View {
        let isSelected = selection.contains(list.id) && !added
        return Button {
            if !selection.insert(list.id).inserted { selection.remove(list.id) }
        } label: {
            HStack(spacing: adaptive.visual(8)) {
                Label(name(list), systemImage: symbol)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, adaptive.visual(8))
                Spacer(minLength: 0)
                if added {
                    Text("已添加").font(.caption).foregroundStyle(theme.palette.secondaryText).fixedSize()
                } else {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: AppLayout.interactionHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .disabled(added)
    }
}

struct PlaylistSelectionBar: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    let count: Int
    let total: Int
    let unit: String
    let selectAll: (Bool) -> Void

    var body: some View {
        HStack {
            Text("已选 \(count) / \(total) \(unit)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(theme.palette.primaryText)
            Spacer()
            Button(count == total ? "取消选择" : "全选") { selectAll(count != total) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, adaptive.pageInset)
        .padding(.vertical, adaptive.visual(10))
        .background(.bar)
    }
}

private struct WorkPlaylistListStyle: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.usesPlayerPanelGlass) private var usesPlayerPanelGlass

    func body(content: Content) -> some View {
        content
            .listStyle(.grouped)
            .listSectionSpacing(16)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .font(.subheadline)
            .textCase(nil)
            .scrollContentBackground(.hidden)
            .modifier(PlayerSheetBackground(enabled: !usesPlayerPanelGlass))
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
    }
}
