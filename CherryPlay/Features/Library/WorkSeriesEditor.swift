import SwiftData
import SwiftUI

struct WorkSeriesEditor: View {
    let work: Work
    var onSave: () -> Void = {}
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil },
           sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @State private var editor: Editor?
    @State private var showsExisting = false

    private struct Editor: Identifiable {
        let id = UUID()
        let series: StorySeries?
    }

    private var availableSeries: [StorySeries] {
        var seen = Set(work.storySeries.map(\.id))
        return works.flatMap(\.storySeries).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let available = availableSeries
        return LibraryNavigationStack {
            List {
                ForEach(work.storySeries) { series in
                    Section {
                        Button {
                            editor = Editor(series: series)
                        } label: {
                            HStack(spacing: adaptive.visual(12)) {
                                Image(systemName: "rectangle.stack").foregroundStyle(theme.palette.accent)
                                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                                    Text(series.name.isEmpty ? "未命名系列" : "系列 · " + series.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(memberCount(in: series)) 部作品").font(.caption)
                                        .foregroundStyle(theme.palette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "pencil").foregroundStyle(theme.palette.accent)
                            }
                            .frame(minHeight: AppLayout.interactionHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("编辑系列名称和作品")
                        .modifier(WorkChecklistRow(compactInsets: true, first: true, last: true))
                    }.listSectionSeparator(.hidden)
                }
                Section {
                    Button("新建系列", systemImage: "plus.circle") { editor = Editor(series: nil) }
                        .frame(minHeight: AppLayout.interactionHeight)
                        .modifier(WorkChecklistRow(compactInsets: true, first: true, last: available.isEmpty))
                    if !available.isEmpty {
                        Button(showsExisting ? "收起已有系列" : "加入已有系列", systemImage: "rectangle.stack") {
                            showsExisting.toggle()
                        }
                        .frame(minHeight: AppLayout.interactionHeight)
                        .modifier(WorkChecklistRow(compactInsets: true, last: !showsExisting))
                        if showsExisting {
                            ForEach(available) { series in
                                Button {
                                    editor = Editor(series: series)
                                } label: {
                                    HStack {
                                        Text(series.name.isEmpty ? "未命名系列" : series.name)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption2)
                                    }
                                    .frame(minHeight: AppLayout.interactionHeight)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .modifier(WorkChecklistRow(compactInsets: true, last: series.id == available.last?.id))
                            }
                        }
                    }
                }.listSectionSeparator(.hidden)
            }
            .listStyle(.grouped)
            .listSectionSpacing(16)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .modifier(PlayerSheetBackground())
            .font(.subheadline)
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .styledNavigationTitle("作品系列")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("关闭")
                }
            }
            .sheet(item: $editor) { editor in
                WorkSeriesMembershipEditor(work: work, series: editor.series, onSave: onSave)
            }
        }
    }

    private func memberCount(in series: StorySeries) -> Int {
        works.filter { $0.storySeries.contains(where: { $0.id == series.id }) }.count
    }
}

private struct WorkSeriesMembershipEditor: View {
    let work: Work
    @Query(sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    let series: StorySeries?
    let onSave: () -> Void
    private var seriesID: UUID? { series?.id }
    @State private var name = ""
    @State private var selected: Set<UUID> = []
    @State private var snapshot: [UUID: Membership]?
    @State private var error: String?
    @State private var showsWorkPicker = false
    @State private var memberRows: [WorkPickerRow]?

    private struct Membership: Equatable {
        let id: UUID?
        let name: String?
        let additional: Data?

        init(_ work: Work) {
            id = work.seriesID
            name = work.seriesName
            additional = work.otherSeriesData
        }

        func restore(_ work: Work) {
            work.seriesID = id
            work.seriesName = name
            work.otherSeriesData = additional
        }
    }

    private var candidates: [Work] {
        works.filter { $0.id != work.id && !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }
    }

    private var visibleMembers: [Work] {
        (selected.contains(work.id) ? [work] : []) + candidates.filter { selected.contains($0.id) }
    }

    var body: some View {
        LibraryNavigationStack {
            List {
                Section {
                    header("系列")
                    TextField("系列名称", text: $name)
                        .frame(minHeight: 44)
                        .modifier(WorkChecklistRow(compactInsets: true, first: true, last: true))
                }
                .listSectionSeparator(.hidden)

                Section {
                    header("系列作品")
                    ForEach(visibleMembers) { member in
                        let info = memberRows?.first { $0.id == member.id }
                        HStack(spacing: adaptive.visual(10)) {
                            CollectionWorkLabel(title: member.displayTitle, cover: info?.cover, actors: info?.actors ?? "")
                            if member.id != work.id || seriesID != nil {
                                Button {
                                    selected.remove(member.id)
                                } label: {
                                    Image(systemName: "minus.circle").frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("从系列移出作品")
                            }
                        }
                        .modifier(WorkChecklistRow(compactInsets: true, first: member.id == visibleMembers.first?.id))
                    }
                    Button("选择系列作品", systemImage: "plus.circle") { showsWorkPicker = true }
                        .frame(minHeight: 44)
                        .modifier(WorkChecklistRow(compactInsets: true, first: visibleMembers.isEmpty, last: true))
                }
                .listSectionSeparator(.hidden)
            }
            .listStyle(.grouped)
            .listSectionSpacing(16)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .modifier(PlayerSheetBackground())
            .font(.subheadline)
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .styledNavigationTitle(series == nil ? "新建系列" : "编辑系列")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("保存")
                        .disabled(snapshot == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .prepareWorkPickerRows(works: visibleMembers, query: .constant(""), matches: $memberRows)
            .sheet(isPresented: $showsWorkPicker) {
                let selectable = seriesID == nil ? candidates : [work] + candidates
                WorkSeriesWorkPicker(works: selectable, selected: selected.intersection(selectable.map(\.id))) { picked in
                    selected.subtract(selectable.map(\.id))
                    selected.formUnion(picked)
                }
            }
            .onAppear {
                guard snapshot == nil else { return }
                snapshot = Dictionary(uniqueKeysWithValues: works.map { ($0.id, Membership($0)) })
                loadDraft()
            }
            .alert("未能保存系列", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: adaptive.visual(6), trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func loadDraft() {
        let members = seriesID.map { id in works.filter { $0.storySeries.contains { $0.id == id } } } ?? []
        name = members.first(where: { $0.id == work.id })?.storySeries.first(where: { $0.id == seriesID })?.name
            ?? members.lazy.flatMap(\.storySeries).first(where: { $0.id == seriesID })?.name ?? series?.name ?? ""
        selected = Set(members.map(\.id)).union([work.id])
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let snapshot else { return }
        let id = seriesID ?? UUID()
        guard seriesID == nil || selected.contains(work.id) || work.storySeries.contains(where: { $0.id == id }) else {
            error = "选择已有系列时，请加入当前作品。"
            return
        }
        let changed = works.filter { selected.contains($0.id) || $0.storySeries.contains { $0.id == id } }
        let liveIDs = Set(changed.map(\.id))
        guard selected.isSubset(of: liveIDs), !work.isDeleted,
              changed.allSatisfy({ snapshot[$0.id] == Membership($0) }) else {
            error = "作品系列已有变化，请关闭后重新编辑。"
            return
        }

        let previous = changed.map { ($0, Membership($0)) }
        do {
            for candidate in changed {
                var memberships = try StorySeries.memberships(first: candidate.seriesID, name: candidate.seriesName,
                                                               additional: candidate.otherSeriesData)
                let updated = StorySeries(id: id, name: title)
                if let index = memberships.firstIndex(where: { $0.id == id }) {
                    if selected.contains(candidate.id) { memberships[index] = updated }
                    else { memberships.remove(at: index) }
                } else if selected.contains(candidate.id) {
                    memberships.append(updated)
                }
                candidate.seriesID = memberships.first?.id
                candidate.seriesName = memberships.first?.name
                candidate.otherSeriesData = memberships.count > 1 ? try JSONEncoder().encode(Array(memberships.dropFirst())) : nil
            }
            try context.save()
            onSave()
            dismiss()
        } catch {
            for (candidate, membership) in previous {
                membership.restore(candidate)
            }
            self.error = error.localizedDescription
        }
    }
}


/// 沿用收藏夹添加作品的封面行、搜索字段和多选交互。
private struct WorkSeriesWorkPicker: View {
    let works: [Work]
    @State var selected: Set<UUID>
    let onConfirm: (Set<UUID>) -> Void
    @State private var query = ""
    @State private var matches: [WorkPickerRow]?
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rows = (matches ?? []).movingToFront { selected.contains($0.id) }
        return LibraryNavigationStack {
            List {
                if works.isEmpty {
                    ContentUnavailableView("没有可加入的作品", systemImage: "rectangle.stack")
                        .listRowBackground(Color.clear)
                } else if matches == nil {
                    ProgressView().listRowBackground(Color.clear)
                } else if rows.isEmpty {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
                ForEach(rows) { row in
                    let included = selected.contains(row.id)
                    Button {
                        if included { selected.remove(row.id) } else { selected.insert(row.id) }
                    } label: {
                        HStack(spacing: adaptive.visual(10)) {
                            CollectionWorkLabel(title: row.title, cover: row.cover, actors: row.actors)
                            CollectionSelectionMark(selected: included).foregroundStyle(theme.palette.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(included ? .isSelected : [])
                    .modifier(WorkChecklistRow(compactInsets: true, first: row.id == rows.first?.id,
                                               last: row.id == rows.last?.id))
                }
            }
            .listStyle(.grouped)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .modifier(PlayerSheetBackground())
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .searchable(text: $query, prompt: WorkPickerRow.searchPrompt)
            .prepareWorkPickerRows(works: works, query: $query, matches: $matches)
            .styledNavigationTitle("选择系列作品")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onConfirm(selected)
                        dismiss()
                    } label: { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("确认选择")
                }
            }
        }
    }
}
