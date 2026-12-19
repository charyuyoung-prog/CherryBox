import SwiftUI
import SwiftData

struct DLsiteWatchFolderDraft: Identifiable {
    var id: UUID
    var name: String
    var codes: Set<String>
}

/// 只编辑纯值草稿，点勾后才由父页面一次保存。
struct DLsiteWatchFolderSheet: View {
    @State var folders: [DLsiteWatchFolderDraft]
    var initialFolderID: UUID? = nil
    let works: [DLsiteWatchView.WorkItem]
    let onSave: ([DLsiteWatchFolderDraft]) throws -> Void
    @State private var selectedID: UUID?
    @State private var ordering = false
    @State private var workSearch = ""
    @State private var onlyMembers = false
    @State private var selectedInitial = false
    @State private var name = ""
    @State private var editingID: UUID?
    @State private var showingName = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            Group {
                if ordering { orderList }
                else { folderBrowser }
            }
            .onAppear { if !selectedInitial { selectedID = initialFolderID; selectedInitial = true } }
            .onChange(of: selectedID) { workSearch = ""; onlyMembers = false }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("管理关注文件夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                if selectedID == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { ordering.toggle() } label: { PageActionSymbol(symbol: ordering ? "folder" : "arrow.up.arrow.down") }
                            .accessibilityLabel(ordering ? "返回文件夹管理" : "自定义文件夹排序").disabled(folders.count < 2)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { do { try onSave(folders); dismiss() } catch { self.error = error.localizedDescription } } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存")
                }
            }
            .alert(editingID == nil ? "新建文件夹" : "重新命名", isPresented: $showingName) {
                TextField("名称", text: $name)
                Button("取消", role: .cancel) {}
                Button("确定") { saveName() }
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
    private var folderBrowser: some View {
        ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let selectedID, let index = folders.firstIndex(where: { $0.id == selectedID }) {
                        Button { self.selectedID = nil } label: { Label("全部文件夹", systemImage: "chevron.left") }.frame(minHeight: 44)
                        let folder = folders[index]
                        let needle = workSearch.trimmingCharacters(in: .whitespacesAndNewlines)
                        let matches = works.filter { work in
                            (!onlyMembers || folder.codes.contains(work.id))
                                && (needle.isEmpty || work.title.localizedStandardContains(needle) || work.id.localizedStandardContains(needle))
                        }
                        Text(folder.name).font(.headline)
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                            TextField("搜索作品名或 RJ／BJ 编号", text: $workSearch).autocorrectionDisabled()
                            if !workSearch.isEmpty {
                                Button { workSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel("清除搜索")
                            }
                        }.padding(.horizontal, 12).frame(minHeight: AppLayout.interactionHeight)
                            .homeGlass(radius: 18, showsFlowers: false)
                        HStack {
                            Text("已选 \(folder.codes.count) 部").font(.caption).foregroundStyle(theme.palette.secondaryText)
                            Spacer()
                            Button { onlyMembers.toggle() } label: {
                                Text(onlyMembers ? "仅看已选" : "全部作品")
                                    .font(.caption).modifier(RosterSummaryFrame())
                                    .frame(minHeight: AppLayout.interactionHeight)
                            }.buttonStyle(.plain).accessibilityLabel("切换全部作品与已选作品")
                        }
                        if matches.isEmpty {
                            Text("没有符合条件的作品").font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }
                        ForEach(matches) { work in
                            Button { toggle(work.id, folder: selectedID) } label: {
                                HStack(spacing: 12) {
                                    Text(work.title).workNamePrivacy().font(.subheadline).multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    Image(systemName: folder.codes.contains(work.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(theme.palette.accent)
                                }.padding(16).frame(minHeight: 52).homeGlass(radius: 18, showsFlowers: false)
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(folder.codes.contains(work.id) ? .isSelected : [])
                        }
                    } else {
                        ForEach(folders) { folder in
                            HStack(spacing: 8) {
                                Button { selectedID = folder.id } label: {
                                    HStack { Image(systemName: "folder"); Text(folder.name); Spacer(); Text("\(folder.codes.count) 部").font(.caption) }
                                }.buttonStyle(.plain)
                                Menu {
                                    Button("重新命名") { editingID = folder.id; name = folder.name; showingName = true }
                                    Button("解散文件夹（保留关注）", role: .destructive) { folders.removeAll { $0.id == folder.id } }
                                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                            }.padding(12).homeGlass(radius: 18, showsFlowers: false)
                        }
                        Button { editingID = nil; name = ""; showingName = true } label: {
                            Label("新建文件夹", systemImage: "folder.badge.plus").frame(maxWidth: .infinity, minHeight: 52)
                                .homeGlass(radius: 18, showsFlowers: false)
                        }.buttonStyle(.plain)
                        Text("删除文件夹只解除分类，关注作品仍然保留。").font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                }.padding(20)
            }.scrollDismissesKeyboard(.interactively)
    }

    private var orderList: some View {
        List {
            ForEach(folders) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(theme.palette.accent)
                    Text(folder.name).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { move(folder.id, by: -1) } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).disabled(folders.first?.id == folder.id).accessibilityLabel("前移 " + folder.name)
                    Button { move(folder.id, by: 1) } label: { Image(systemName: "arrow.down").frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).disabled(folders.last?.id == folder.id).accessibilityLabel("后移 " + folder.name)
                }.listRowBackground(theme.editorSurface)
            }.onMove { folders.move(fromOffsets: $0, toOffset: $1) }
        }.environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
    }
    private func move(_ id: UUID, by delta: Int) {
        guard let index = folders.firstIndex(where: { $0.id == id }), folders.indices.contains(index + delta) else { return }
        folders.swapAt(index, index + delta)
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40 else { error = "请输入 1–40 个字的名称。"; return }
        guard !folders.contains(where: { $0.id != editingID && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) else { error = "已有同名文件夹。"; return }
        if let editingID, let index = folders.firstIndex(where: { $0.id == editingID }) { folders[index].name = trimmed }
        else { folders.append(.init(id: UUID(), name: trimmed, codes: [])) }
    }
    private func toggle(_ code: String, folder: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folder }) else { return }
        if folders[index].codes.remove(code) != nil { return }
        folders[index].codes.insert(code)
    }
}

@MainActor enum DLsiteWatchFolderEditing {
    struct InvalidFolders: LocalizedError { var errorDescription: String? { "文件夹名称或归属有重复，请检查后重试。" } }
    /// 旧库无position时保持原添加顺序；保存后按显式位置排序，不依赖关系数组。
    static func ordered(_ folders: [DLsiteWatchFolder]) -> [DLsiteWatchFolder] {
        folders.sorted { a, b in
            if a.position != b.position {
                switch (a.position, b.position) {
                case let (left?, right?): return left < right
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
            }
            return a.addedAt == b.addedAt ? a.id.uuidString < b.id.uuidString : a.addedAt < b.addedAt
        }
    }
    static func assigning(_ code: String, to selected: Set<UUID>, in folders: [DLsiteWatchFolderDraft]) throws -> [DLsiteWatchFolderDraft] {
        guard selected.isSubset(of: Set(folders.map(\.id))) else { throw InvalidFolders() }
        return folders.map { folder in
            var draft = folder
            if selected.contains(folder.id) { draft.codes.insert(code) }
            else { draft.codes.remove(code) }
            return draft
        }
    }
    static func save(_ drafts: [DLsiteWatchFolderDraft], records: [DLsiteWatchRecord], folders: [DLsiteWatchFolder], context: ModelContext) throws -> [DLsiteWatchFolder] {
        var names = Set<String>(), ids = Set<UUID>()
        let codes = Set(records.map(\.code))
        for draft in drafts {
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 40, name == draft.name,
                  names.insert(name.folding(options: [.caseInsensitive], locale: .current)).inserted,
                  ids.insert(draft.id).inserted, draft.codes.isSubset(of: codes) else { throw InvalidFolders() }
        }
        var updated: [DLsiteWatchFolder] = []
        do {
            for (position, draft) in drafts.enumerated() {
                let existing = folders.first { $0.id == draft.id }
                let folder = existing ?? DLsiteWatchFolder(name: draft.name)
                if existing == nil { folder.id = draft.id; context.insert(folder) }
                folder.name = draft.name; folder.position = position; updated.append(folder)
            }
            for old in folders where !ids.contains(old.id) { context.delete(old) }
            for record in records {
                record.folderNames = drafts.filter { $0.codes.contains(record.code) }.map(\.name)
                record.folder = record.folderNames?.first
            }
            try context.save()
            return updated
        } catch { context.rollback(); throw error }
    }
}

/// 归属选择使用可搜索、可滚动草稿；点勾后一次保存，取消不更改原归属。
struct DLsiteWatchFolderMembershipSheet: View {
    let title: String
    let folders: [DLsiteWatchFolderDraft]
    @State var selected: Set<UUID>
    let onSave: (Set<UUID>) throws -> Void
    @State private var query = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = folders.filter { needle.isEmpty || $0.name.localizedStandardContains(needle) }
        LibraryNavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(title).workNamePrivacy().font(.system(size: 14)).lineLimit(2)
                    Button { selected.removeAll() } label: {
                        HStack(spacing: 12) {
                            Text("未分类")
                            Spacer(minLength: 8)
                            Image(systemName: selected.isEmpty ? "checkmark.circle.fill" : "circle").foregroundStyle(theme.palette.accent)
                        }.font(.system(size: 14)).padding(16).frame(minHeight: 52).homeGlass(radius: 18, showsFlowers: false)
                    }.buttonStyle(.plain)
                    ForEach(visible) { folder in
                        Button { if !selected.insert(folder.id).inserted { selected.remove(folder.id) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder").foregroundStyle(theme.palette.accent)
                                Text(folder.name).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Image(systemName: selected.contains(folder.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(theme.palette.accent)
                            }.font(.system(size: 14)).padding(16).frame(minHeight: 52).homeGlass(radius: 18, showsFlowers: false)
                        }.buttonStyle(.plain)
                    }
                    if visible.isEmpty {
                        Text(folders.isEmpty ? "还没有文件夹，可在关注页添加。" : "没有匹配的文件夹")
                            .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
                    }
                }.padding(20)
            }
            .searchable(text: $query, prompt: "搜索文件夹")
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("加入／移出文件夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                ToolbarItem(placement: .confirmationAction) { Button {
                    do { try onSave(selected); dismiss() } catch { self.error = error.localizedDescription }
                } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存文件夹归属") }
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
}
