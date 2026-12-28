import SwiftUI
import SwiftData

/// 从作品管理角色关联；每次操作单独保存，取消新建不产生名片。
struct WorkCharacterManager: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    let overview: WorkOverview
    var onCreated: (PickEntry) -> Void = { _ in }
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticEntries: [PickEntry] = []
    @State private var created: PickEntry?
    @State private var failures = 0
    @State private var creating = false
    @State private var choosingExisting = false
    @State private var roleQuery = ""
    @State private var initialRoleCV: WorkRoleCV.Assignment?
    @State private var managesLeadingCV = false
    private struct GuestPicker: Identifiable {
        let id = UUID()
        let name: String?
        let choosesExisting: Bool
    }
    @State private var guestPicker: GuestPicker?
    @State private var credits = ObservedPreparation([WorkSupportingCast.Credit]())
    private var leadingCredits: [String] { credits.value.filter { !$0.supporting }.map(\.name) }
    private var legacyGuests: [String] { credits.value.filter(\.supporting).map(\.name) }
    @State private var error: String?
    @State private var saving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var editsRoleCV = false
    @State private var focusRoleID: String?
    private struct RoleLists: Equatable {
        var linked: [PickEntry] = []
        var available: [PickEntry] = []
    }
    @State private var preparedIndex = ObservedPreparation(RoleLists())
    private struct PreparationInput: Equatable {
        let automatic: [PickEntry]
        let sources: [PickEntriesCache.SourceState]
        let profiles: [PersistentIdentifier]
    }

    /// 一次页面更新只合并一次来源，关联集合不在每个角色的筛选闭包中重建。
    static func roleIndex(sources: [PickSource], profiles: [PickProfile], workID: UUID, preparedAutomatic: [PickEntry]? = nil) -> (entries: [PickEntry], linkedIDs: Set<String>) {
        let automatic = preparedAutomatic ?? PickCatalog.build(sources)
        let entries = PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles, forManagement: true)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let linkedIDs = Set(PickProfileStore.entries(automatic: automatic, sources: sources, profiles: profiles,
                                                     includesSupportingAppearances: true)
            .filter { $0.workIDs.contains(workID) }.map(\.id))
        return (entries, linkedIDs)
    }
    private var signature: [HomeGreetingCatalog.Snapshot] {
        HomeGreetingCatalog.Snapshot.unique(works)
    }

    var body: some View {
        let index = preparedIndex.value
        return LibraryNavigationStack {
            List {
                let linked = index.linked.filter { entry in
                    !entry.sources.contains { $0.id == work.id && $0.supporting }
                }
                let leadNames = leadingCredits
                let options = WorkRoleCV.options(overview: overview, customCV: work.customCV, aliases: work.customCVAliases)
                Section {
                    heading("主演 CV")
                    ForEach(leadNames, id: \.self) { name in
                        let roles = linked.filter { WorkCV.split($0.actor(in: work.id) ?? "").contains(name) }
                        Text(name).font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .modifier(WorkChecklistRow(compactInsets: true, first: true))
                        ForEach(roles) { entry in
                            roleRow(entry)
                                .padding(.leading, adaptive.visual(12))
                                .modifier(WorkChecklistRow(compactInsets: true))
                        }
                        let assignment = options.first {
                            WorkRoleCV.actor($0.assignment, overview: overview, customCV: work.customCV,
                                             aliases: work.customCVAliases) == name
                        }?.assignment
                        Menu {
                            Button("新建角色", systemImage: "person.crop.rectangle.badge.plus") {
                                initialRoleCV = assignment
                                creating = true
                            }
                            Button("关联已有角色", systemImage: "person.crop.rectangle.stack") {
                                initialRoleCV = assignment
                                roleQuery = ""
                                choosingExisting = true
                            }
                        } label: {
                            Label("添加角色", systemImage: "plus")
                        }.disabled(assignment == nil)
                        .frame(minHeight: 44)
                        .padding(.leading, adaptive.visual(12))
                        .modifier(WorkChecklistRow(compactInsets: true, last: true))
                        Color.clear.frame(height: adaptive.visual(8))
                            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                    Button(leadNames.isEmpty ? "添加主演 CV" : "编辑主演 CV 名单", systemImage: "person.wave.2") {
                        managesLeadingCV = true
                    }
                    .frame(minHeight: 44)
                    .modifier(WorkChecklistRow(compactInsets: true, first: true, last: true))
                }.listSectionSeparator(.hidden)

                Section {
                    heading("助演 CV")
                    let guests = WorkCV.split(work.guestCVNames ?? "")
                    let additional = WorkSupportingCast.guestNames(manual: work.guestCVNames, automatic: work.seriesGuestCVNames,
                                                                  excluding: credits.value)
                    let allGuests = legacyGuests + additional
                    ForEach(allGuests, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            if guests.contains(name) {
                                Menu {
                                    Button("修改姓名", systemImage: "pencil") { guestPicker = .init(name: name, choosesExisting: false) }
                                    Button("移除署名", systemImage: "minus.circle", role: .destructive) { saveGuests(guests.filter { $0 != name }) }
                                } label: {
                                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                }.accessibilityLabel("管理助演 CV：\(name)")
                            } else if !legacyGuests.contains(name) {
                                Text("来自助演角色").font(.caption).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                        .frame(minHeight: 44)
                        .modifier(WorkChecklistRow(compactInsets: true, first: name == allGuests.first))
                    }
                    Menu {
                        Button("选择已有 CV", systemImage: "person.crop.rectangle") {
                            guestPicker = .init(name: nil, choosesExisting: true)
                        }
                        Button("填写姓名", systemImage: "pencil") {
                            guestPicker = .init(name: nil, choosesExisting: false)
                        }
                    } label: {
                        Label("添加助演 CV", systemImage: "plus.circle")
                    }
                        .frame(minHeight: 44)
                        .modifier(WorkChecklistRow(compactInsets: true, first: allGuests.isEmpty, last: true))
                }.listSectionSeparator(.hidden)
                if failures > 0 {
                    Text("部分作品资料暂时无法读取").font(.caption).foregroundStyle(theme.palette.secondaryText)
                }
            }
            .disabled(saving)
            .listStyle(.grouped)
            .font(.subheadline).textCase(nil).listSectionSpacing(16)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .modifier(PlayerSheetBackground())
            .tint(theme.palette.accent).foregroundStyle(theme.palette.primaryText)
            .styledNavigationTitle("管理角色与 CV")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { saveTask?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("完成")
                }
            }
            .prepareObserved(credits, input: HomeGreetingCatalog.Snapshot(work)) { [work, overview] in
                WorkSupportingCast.credits(for: work, overview: overview)
            }
            .prepareObserved(preparedIndex, input: PreparationInput(automatic: automaticEntries,
                sources: sources.map { PickEntriesCache.SourceState($0) }, profiles: profiles.map(\.persistentModelID))) {
                [sources, profiles, workID = work.id, automaticEntries] in
                let index = Self.roleIndex(sources: sources, profiles: profiles, workID: workID, preparedAutomatic: automaticEntries)
                return RoleLists(linked: index.entries.filter { index.linkedIDs.contains($0.id) },
                                 available: index.entries.filter { !index.linkedIDs.contains($0.id) })
            }
            .onDisappear { saveTask?.cancel() }
            .task(id: signature) { await load() }
            .sheet(isPresented: $creating, onDismiss: {
                if let created { onCreated(created); dismiss() }
            }) {
                PickProfileCreateSheet(requiredWork: work, initialRoleCV: initialRoleCV) { created = $0 }
            }
            .sheet(isPresented: $choosingExisting) { existingRolePicker }
            .sheet(isPresented: $managesLeadingCV) { WorkCVEditor(work: work, overview: overview) }
            .sheet(item: $guestPicker) { picker in
                ContributorNamePicker(kind: .cv, label: "CV", name: picker.name ?? "",
                                      choosesExisting: picker.choosesExisting, includesGuestCVs: true) { name in
                    confirmGuest(name, replacing: picker.name)
                }
            }
            .sheet(isPresented: $editsRoleCV) { WorkRoleCVEditor(work: work, overview: overview, focusRoleID: focusRoleID) }
            .alert("未能保存关联", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: adaptive.visual(6), trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func confirmGuest(_ name: String, replacing previous: String?) {
        let guests = WorkCV.split(work.guestCVNames ?? "").filter { $0 != previous }
        let automatic = WorkCV.split(work.seriesGuestCVNames ?? "")
        guard !(guests + leadingCredits + legacyGuests + automatic).contains(where: { PickCatalog.normalized($0) == PickCatalog.normalized(name) }) else {
            error = "本作已有这位 CV 的署名。"
            return
        }
        saveGuests(guests + [name])
    }

    private func saveGuests(_ names: [String]) {
        let previous = work.guestCVNames
        work.guestCVNames = names.isEmpty ? nil : names.joined(separator: "、")
        do { try context.save() }
        catch {
            work.guestCVNames = previous
            self.error = error.localizedDescription
        }
    }

    private var existingRolePicker: some View {
        let lists = preparedIndex.value
        let unassigned = lists.linked.filter { person in
            let current = person.sources.first { $0.id == work.id }
            return current?.supporting != true
                && Set(WorkCV.split(current?.actor ?? "")).isDisjoint(with: leadingCredits)
        }
        let available = (unassigned + lists.available).filter {
            roleQuery.isEmpty || [$0.name, $0.actor, $0.circle].contains { $0.localizedStandardContains(roleQuery) }
        }
        return LibraryNavigationStack {
            List {
                if available.isEmpty {
                    ContentUnavailableView("没有符合条件的角色", systemImage: "person.crop.rectangle")
                        .listRowBackground(Color.clear)
                }
                ForEach(available) { entry in
                    Button {
                        guard let assignment = initialRoleCV, !saving else { return }
                        saving = true
                        saveTask = Task {
                            defer { saving = false; saveTask = nil }
                            do {
                                try await PickProfileStore.setLinked(true, work: work, entry: entry,
                                                                    leadCredit: (assignment, overview), in: context)
                                choosingExisting = false
                            } catch is CancellationError { }
                            catch {
                                self.error = error.localizedDescription
                                choosingExisting = false
                            }
                        }
                    } label: {
                        HStack(spacing: adaptive.visual(12)) {
                            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo,
                                         photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                                .accessibilityHidden(true)
                            Text(entry.name)
                            Spacer()
                            Image(systemName: "plus.circle")
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(WorkChecklistRow(compactInsets: true, first: entry.id == available.first?.id,
                                               last: entry.id == available.last?.id))
                }
            }
            .listStyle(.grouped)
            .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
            .modifier(PlayerSheetBackground())
            .disabled(saving)
            .searchable(text: $roleQuery, prompt: "搜索角色、CV、社团")
            .styledNavigationTitle("关联已有角色")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { saveTask?.cancel(); choosingExisting = false } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
            }
        }
    }

    private func roleRow(_ entry: PickEntry) -> some View {
        HStack(spacing: adaptive.visual(12)) {
            PickPortrait(cover: entry.cover, silhouette: entry.silhouette, photo: entry.photo,
                         photoURL: entry.photoURL, builtinAdjustment: entry.builtinAdjustment)
                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: adaptive.visual(8)))
                .accessibilityHidden(true)
            Text(entry.name).font(.subheadline.weight(.medium)).foregroundStyle(theme.palette.primaryText)
            Spacer(minLength: 8)
            Button("设置 CV") { focusRoleID = entry.id; editsRoleCV = true }
                .font(.caption).frame(minWidth: 44, minHeight: 44).buttonStyle(.borderless)
                .accessibilityLabel("设置本作品 CV 对应：\(entry.name)")
            Button {
                guard !saving else { return }
                saving = true
                error = nil
                saveTask = Task {
                    defer { saving = false; saveTask = nil }
                    do { try await PickProfileStore.setLinked(false, work: work, entry: entry, in: context) }
                    catch is CancellationError { }
                    catch { self.error = error.localizedDescription }
                }
            } label: {
                Image(systemName: "minus.circle").frame(width: 44, height: 44)
            }.buttonStyle(.borderless).disabled(saving)
                .accessibilityLabel("移除关联：\(entry.name)")
        }
    }

    private func load() async {
        let result = await HomeGreetingCatalog.shared.load(signature)
        guard !Task.isCancelled else { return }
        sources = result.sources
        automaticEntries = result.automatic
        failures = result.unreadableSources
    }
}
