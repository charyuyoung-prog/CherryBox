import SwiftUI
import SwiftData

struct DLsiteWatchPreferencesSheet: View {
    enum Section { case all, price, activity }
    let code: String
    var section: Section = .all
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var priceTarget = ""
    @State private var discountTarget = ""
    @State private var targetKind: DLsiteWatchGoalKind = .price
    @State private var tags: [DLsiteWatchTagDraft] = []
    @State private var selected: Set<UUID> = []
    @State private var loaded = false
    @State private var showingTags = false
    @State private var error: String?

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if section != .activity { priceEditor }
                    if section != .price { activityEditor }
                }.padding(20)
            }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle(pageTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                ToolbarItem(placement: .confirmationAction) { Button { save() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存").disabled(!loaded) }
            }
            .task { load() }
            .sheet(isPresented: $showingTags, onDismiss: reloadTags) { DLsiteWatchTagSheet() }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
    private var pageTitle: String {
        switch section { case .all: "整理关注"; case .price: "价格目标"; case .activity: "往期活动" }
    }

    private var priceEditor: some View {
        HomeSection(title: "价格目标", showsFlowers: false, titleStyle: .headline, accessory: {
            Text(targetKind == .price ? "JPY" : "% OFF").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
        }) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsSegmentedControl(selection: $targetKind, values: DLsiteWatchGoalKind.allCases, title: \.rawValue, accessibilityTitle: \.rawValue, label: "目标类型", fontSize: 14)
                TextField("留空则不设置", text: Binding(get: { targetKind == .price ? priceTarget : discountTarget }, set: { if targetKind == .price { priceTarget = $0 } else { discountTarget = $0 } }))
                    .keyboardType(.numberPad).textFieldStyle(.plain).font(.system(size: 14))
                    .padding(.horizontal, 20).frame(minHeight: 52)
                    .background {
                        if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
                        else { HomeSettingsCardSurface(radius: 14) }
                    }
                    .accessibilityLabel(targetKind == .price ? "心理价位，整数日元" : "心理折扣，0至100整数，百分比OFF")
                Text(targetKind == .price ? "现价达到或低于此金额时心形变红；手动刷新首次达标时提示。" : "折扣达到或高于目标时心形变红。例如50代表50% OFF（五折）；手动刷新首次达标时提示。")
                    .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

    private var activityEditor: some View {
        HomeSection(title: "活动标签", showsFlowers: false, titleStyle: .headline, accessory: {
            Button { showingTags = true } label: { RosterToolIcon(symbol: "ellipsis", subdued: true) }
                .buttonStyle(.plain).frame(height: 20).accessibilityLabel("管理活动标签")
        }) {
            if tags.isEmpty { Text("还没有活动标签").font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText) }
            PickTagLayout(spacing: 8) {
                ForEach(tags) { tag in
                    Button { if !selected.insert(tag.id).inserted { selected.remove(tag.id) } } label: {
                        PickTagBadge(tag: PickTag(category: .other, name: tag.name), usesLibraryColor: false,
                                     symbol: selected.contains(tag.id) ? "checkmark.circle.fill" : "circle")
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @MainActor private func load() {
        guard !loaded else { return }
        do {
            let isolated = ModelContext(context.container), selectedCode = code
            var query = FetchDescriptor<DLsiteWatchRecord>(predicate: #Predicate { $0.code == selectedCode }); query.fetchLimit = 1
            guard let record = try isolated.fetch(query).first else { throw DLsiteWatchEditing.Invalid(reason: "关注记录已不存在。") }
            priceTarget = record.targetPrice.map(String.init) ?? ""
            discountTarget = record.targetDiscount.map(String.init) ?? ""
            targetKind = record.targetDiscount == nil ? .price : .discount
            tags = try isolated.fetch(FetchDescriptor<DLsiteWatchTag>(sortBy: [SortDescriptor(\.name)])).map { .init(id: $0.id, name: $0.name) }
            selected = Set(tags.filter { (record.activityTags ?? []).contains($0.name) }.map(\.id))
            loaded = true
        } catch { self.error = error.localizedDescription }
    }
    @MainActor private func reloadTags() {
        do {
            let isolated = ModelContext(context.container)
            tags = try isolated.fetch(FetchDescriptor<DLsiteWatchTag>(sortBy: [SortDescriptor(\.name)])).map { .init(id: $0.id, name: $0.name) }
            selected.formIntersection(Set(tags.map(\.id)))
        } catch { self.error = error.localizedDescription }
    }
    @MainActor private func save() {
        do {
            try DLsiteWatchEditing.savePreferences(code: code, targetText: targetKind == .price ? priceTarget : discountTarget, tagIDs: selected, targetKind: targetKind, context: ModelContext(context.container))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct DLsiteWatchTagSheet: View {
    @State private var tags: [DLsiteWatchTagDraft] = []
    @State private var newName = ""
    @State private var editingID: UUID?
    @State private var editingName = ""
    @State private var showingEdit = false
    @State private var loaded = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        TextField("新标签名称", text: $newName).font(.system(size: 14)).textFieldStyle(.plain)
                            .submitLabel(.done).onSubmit { appendNewTag() }
                        Button { appendNewTag() } label: {
                            RosterToolIcon(symbol: "plus", subdued: true)
                        }.buttonStyle(.plain).accessibilityLabel("添加标签")
                    }.padding(.leading, 20).padding(.trailing, 4).frame(minHeight: 52)
                        .background {
                            if theme == .day { RoundedRectangle(cornerRadius: 14).fill(.white) }
                            else { HomeSettingsCardSurface(radius: 14) }
                        }
                    PickTagLayout(spacing: 8) {
                        ForEach(tags) { tag in
                            Button { editingID = tag.id; editingName = tag.name; showingEdit = true } label: {
                                PickTagBadge(tag: PickTag(category: .other, name: tag.name), usesLibraryColor: false, symbol: "pencil")
                                    .frame(minHeight: 44)
                            }.buttonStyle(.plain).accessibilityLabel("编辑标签 " + tag.name)
                        }
                    }
                }.padding(20)
            }
            .background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("管理活动标签")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                ToolbarItem(placement: .confirmationAction) { Button { save() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存").disabled(!loaded) }
            }
            .alert("编辑标签", isPresented: $showingEdit) {
                TextField("标签名称", text: $editingName)
                Button("取消", role: .cancel) {}
                Button("确定") { renameTag() }
                Button("删除标签", role: .destructive) { tags.removeAll { $0.id == editingID } }
            }
            .task { load() }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
    private func appendNewTag() {
        let previousCount = tags.count
        add(newName)
        if tags.count > previousCount { newName = "" }
    }
    private func renameTag() {
        let name = editingName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = tags.firstIndex(where: { $0.id == editingID }) else { return }
        guard !name.isEmpty, name.count <= 40,
              !tags.contains(where: { $0.id != editingID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            error = "请输入 1–40 个字且不重复的名称。"; return
        }
        tags[index].name = name
    }
    private func add(_ text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40, !tags.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { error = "请输入 1–40 个字且不重复的名称。"; return }
        tags.append(.init(id: UUID(), name: name))
    }
    @MainActor private func load() {
        guard !loaded else { return }
        do {
            tags = try ModelContext(context.container).fetch(FetchDescriptor<DLsiteWatchTag>(sortBy: [SortDescriptor(\.name)])).map { .init(id: $0.id, name: $0.name) }; loaded = true
        } catch { self.error = error.localizedDescription }
    }
    @MainActor private func save() {
        do {
            let normalized = tags.map { DLsiteWatchTagDraft(id: $0.id, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines)) }
            try DLsiteWatchEditing.saveTags(normalized, context: ModelContext(context.container)); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
