import SwiftUI
import SwiftData

/// 一个页面勾选全部成员；搜索只改变展示，保存时一次应用当前标签的增减。
struct PickTagMembershipEditor: View {
    @Environment(\.appLayout) private var adaptive
    let tag: PickTag
    let entries: [PickEntry]
    @State private var initialIDs: Set<String>
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var selected: Set<String>
    @State private var query = ""
    @State private var error: String?

    init(tag: PickTag, entries: [PickEntry]) {
        self.tag = tag
        self.entries = entries
        let memberIDs = Set(PickTags.matching(entries, tag: tag).map(\.id))
        _initialIDs = State(initialValue: memberIDs)
        _selected = State(initialValue: memberIDs)
    }

    private var filtered: [PickEntry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter {
            text.isEmpty || $0.name.localizedStandardContains(text) || $0.leadingActor.localizedStandardContains(text)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var surface: Color { theme.editorSurface }

    var body: some View {
        let results = filtered
        let resultIDs = Set(results.map(\.id))
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        HStack {
                            PickTagBadge(tag: tag)
                            Spacer(minLength: 8)
                            Text("已选 \(selected.count) 位").font(.caption)
                                .foregroundStyle(theme.palette.secondaryText)
                        }
                        Text("勾选加入，取消勾选移除；保存后生效。")
                            .font(.footnote).foregroundStyle(theme.palette.secondaryText)
                    }
                    .padding(adaptive.visual(14)).frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))

                    HStack(spacing: adaptive.visual(8)) {
                        Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.secondaryText)
                        TextField("搜索角色名或 CV", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel("清除搜索")
                        }
                    }
                    .font(.subheadline).padding(.horizontal, adaptive.visual(14)).frame(minHeight: 44)
                    .background(surface, in: RoundedRectangle(cornerRadius: adaptive.visual(12)))

                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        HStack {
                            Text("人物 · \(results.count) 位").font(.subheadline.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                        }.padding(.horizontal, adaptive.visual(4))
                        VStack(spacing: 0) {
                            HStack(spacing: adaptive.visual(12)) {
                                Button("全选当前结果") { selected.formUnion(resultIDs) }
                                    .disabled(resultIDs.isEmpty || resultIDs.isSubset(of: selected))
                                Spacer(minLength: 4)
                                Button("取消当前结果") { selected.subtract(resultIDs) }
                                    .disabled(resultIDs.isDisjoint(with: selected))
                            }
                            .font(.footnote).frame(minHeight: 44).padding(.horizontal, adaptive.visual(14))
                            Divider().padding(.horizontal, adaptive.visual(14))
                            LazyVStack(spacing: 0) {
                                ForEach(results) { entry in
                                    memberRow(entry)
                                    if entry.id != results.last?.id { Divider().padding(.horizontal, adaptive.visual(14)) }
                                }
                            }
                            if results.isEmpty {
                                Text(query.isEmpty ? "暂无可管理的人物" : "没有匹配的人物")
                                    .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(14))
                            }
                        }.background(surface, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(.horizontal, adaptive.visual(16)).padding(.top, adaptive.visual(12)).padding(.bottom, adaptive.visual(20))
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background { AppAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent).buttonStyle(.plain)
            .styledNavigationTitle("管理人物")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try PickProfileStore.setTagMembership(tag, initialIDs: initialIDs,
                                selectedIDs: selected, entries: entries, in: context)
                            dismiss()
                        } catch { self.error = "未能保存，请重新核对人物。\n\(error.localizedDescription)" }
                    }.disabled(selected == initialIDs)
                }
            }
        }
    }

    private func memberRow(_ entry: PickEntry) -> some View {
        let isSelected = selected.contains(entry.id)
        return Button {
            if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
        } label: {
            HStack(spacing: adaptive.visual(12)) {
                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                    Text(entry.name).font(.subheadline.weight(.medium))
                    Text(([entry.leadingActor.isEmpty ? nil : "CV · \(entry.leadingActor)", "\(entry.workIDs.count) 部作品"]
                        .compactMap { $0 }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? theme.palette.accent : theme.palette.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, adaptive.visual(14)).padding(.vertical, adaptive.visual(6)).contentShape(Rectangle())
        }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
