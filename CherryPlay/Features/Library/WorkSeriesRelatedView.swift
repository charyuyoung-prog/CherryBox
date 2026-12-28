import SwiftData
import SwiftUI

struct WorkSeriesRelatedView: View {
    let work: Work
    let leading: [PickEntry]
    let visibleWorks: [Work]
    let seriesIDs: Set<UUID>
    private var seriesWorks: [Work] { visibleWorks.filter { seriesIDs.contains($0.id) } }
    @State private var relatedInfo = ObservedPreparation(RelatedStories())
    private struct RelatedStories: Equatable {
        var sharedLeadIDs = Set<UUID>()
        var groups: [(series: StorySeries, workIDs: [UUID])] = []

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.sharedLeadIDs == rhs.sharedLeadIDs && lhs.groups.elementsEqual(rhs.groups) {
                $0.series == $1.series && $0.workIDs == $1.workIDs
            }
        }
    }
    private struct RelatedInput: Equatable {
        let seriesWorks: [UUID]
        let people: [PickEntry]
        let leadingIDs: Set<String>
    }
    let catalog: HomeGreetingCatalog.Result?
    let profiles: [PickProfile]
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var editingGuests = false
    private enum Editor { case series, guests }
    @State private var showingOptions = false
    @State private var nextEditor: Editor?
    @State private var editingSeries = false
    @State private var people = PreparedPeople()
    @State private var seriesInformation: [UUID: LibraryWorkInfo] = [:]
    @State private var guestIDs = ObservedPreparation(Set<String>())
    @State private var draft: Set<String>?
    @State private var original: Data?
    @State private var originalMemberships: Set<UUID> = []
    @State private var error: String?

    private var candidates: [PickEntry] {
        let leadingIDs = Set(leading.map(\.id))
        let eligible = seriesWorks.filter { !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }
        let cast = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, WorkSupportingCast.read($0.supportingCast)) })
        return people.entries.filter { person in
            !leadingIDs.contains(person.id) && person.workIDs.contains { id in
                guard let record = cast[id] else { return false }
                return record?.includes(person, workID: id) != true
            }
        }.map { person in
            guard let source = person.sources.first(where: { source in
                guard let record = cast[source.id], !source.supporting, !WorkCV.split(source.actor).isEmpty else { return false }
                return record?.includes(person, workID: source.id) != true
            }) else {
                return person.profileSources
            }
            var card = person.usingSource(source.id)
            card.name = person.name
            return card
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Group {
            content
        }
        .sheet(isPresented: $editingGuests, onDismiss: { draft = nil }) { guestEditor }
    }

    @ViewBuilder private var content: some View {
        if !leading.isEmpty || !seriesWorks.isEmpty {
            let candidates = candidates
            let guests = candidates.filter { guestIDs.value.contains($0.id) }
            let shared = visibleWorks.filter { relatedInfo.value.sharedLeadIDs.contains($0.id) }
            let request = expanded ? HomeGreetingCatalog.Snapshot.unique(seriesWorks + shared) : []
            VStack(alignment: .leading, spacing: 0) {
                moduleHeader(guests: guests)
                if expanded {
                    VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                        if !leading.isEmpty || !guests.isEmpty {
                            HomeHorizontalShelf(metrics: adaptive) {
                                portraits(leading, supporting: false)
                                portraits(guests, supporting: true)
                            }
                        }
                        RelatedWorkShelf(title: "同主角作品", works: shared, information: seriesInformation)
                        ForEach(relatedInfo.value.groups, id: \.series.id) { group in
                            let ids = Set(group.workIDs)
                            RelatedWorkShelf(title: group.series.name.isEmpty ? "系列作品" : "系列 · " + group.series.name,
                                             works: seriesWorks.filter { ids.contains($0.id) }, information: seriesInformation)
                        }
                    }
                    .padding(.top, adaptive.visual(6))
                    .padding(.bottom, adaptive.visual(14))
                }
            }
            .padding(.horizontal, adaptive.visual(14))
            .appGlass(radius: adaptive.visual(16))
            .font(.subheadline)
            .foregroundStyle(theme.palette.primaryText)
            .tint(theme.palette.accent)
            .task(id: request) {
                guard !request.isEmpty else { return }
                let result = await HomeGreetingCatalog.shared.load(request, includingPeople: false, includingInformation: true)
                guard !Task.isCancelled else { return }
                seriesInformation = result.information
            }
            .onChange(of: people.ready && catalog != nil && !seriesIDs.isEmpty, initial: true) { _, ready in
                // 旧版只存角色 ID。资料齐全后补一次署名，保留手动填过的姓名。
                guard ready, work.seriesGuestCVNames == nil, !work.isDeleted, work.trashedAt == nil,
                      !editingGuests, let catalog, catalog.unreadableSources == 0 else { return }
                let ids = work.seriesGuestPersonIDs
                guard !ids.isEmpty, ids.isSubset(of: Set(candidates.map(\.id))),
                      let names = WorkSupportingCast.seriesCredits(selected: ids, candidates: candidates) else { return }
                work.seriesGuestCVNames = names
                do { try context.save() }
                catch {
                    work.seriesGuestCVNames = nil
                    self.error = error.localizedDescription
                }
            }
            .prepareObserved(guestIDs, input: work.id) { [work] in work.seriesGuestPersonIDs }
            .prepareObserved(relatedInfo, input: RelatedInput(seriesWorks: seriesWorks.map(\.id),
                                                             people: people.entries, leadingIDs: Set(leading.map(\.id)))) {
                [work, visibleWorks, seriesWorks, entries = people.entries, leading] in
                var result = RelatedStories()
                let leadingIDs = Set(leading.map(\.id))
                let leadEntries = entries.filter { leadingIDs.contains($0.id) }
                let visibleIDs = Set(visibleWorks.map(\.id)).subtracting([work.id])
                let matches = Set(leadEntries.flatMap(\.workIDs)).intersection(visibleIDs)
                for story in visibleWorks where matches.contains(story.id) {
                    let cast = WorkSupportingCast.read(story.supportingCast)
                    if leadEntries.contains(where: { $0.workIDs.contains(story.id)
                        && cast?.includes($0, workID: story.id) != true }) {
                        result.sharedLeadIDs.insert(story.id)
                    }
                }
                // 同时属于两组的作品优先展示在「同主角作品」。
                let remaining = seriesWorks.filter { !result.sharedLeadIDs.contains($0.id) }
                for series in work.storySeries {
                    let members = remaining.filter { story in
                        story.storySeries.contains { $0.id == series.id }
                    }
                    if !members.isEmpty {
                        result.groups.append((series, members.map(\.id)))
                    }
                }
                return result
            }
            .preparePeople(catalog != nil && (expanded || editingGuests || work.seriesGuestIDs != nil) ? people : nil,
                           automatic: catalog?.automatic ?? [], sources: catalog?.sources ?? [], profiles: profiles)

        } else {
            HStack(spacing: 0) {
                relatedTitle
                relatedOptionsButton
            }
            .padding(.horizontal, adaptive.visual(14))
            .foregroundStyle(theme.palette.primaryText)
        }
    }

    private var guestEditor: some View {
        LibraryNavigationStack {
            guestSelection(candidates, selected: draft ?? [])
                .styledNavigationTitle("编辑出场角色")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { editingGuests = false } label: { PageActionSymbol(symbol: "xmark") }
                            .accessibilityLabel("取消")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button { if let draft { save(draft) } } label: { PageActionSymbol(symbol: "checkmark") }
                            .accessibilityLabel("保存")
                        .disabled(!people.ready || candidates.isEmpty)
                    }
                }
                .alert("未能保存出场角色", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }
    }

    private var relatedTitle: some View {
        Text("相关").font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var relatedOptionsButton: some View {
        Button { showingOptions = true } label: {
            Image(systemName: "plus")
                .font(.caption.weight(.regular))
                .foregroundStyle(theme.palette.accent)
                .frame(width: adaptive.visual(26), height: adaptive.visual(19))
                .background(theme.palette.accent.opacity(theme == .day ? 0.12 : 0.17), in: Capsule())
                .padding(.leading, adaptive.visual(4))
                .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("编辑相关资料")
        .compactOptionPopoverAnchor(isPresented: $showingOptions) {
            CompactOptionPopover(rowCount: 2, width: 184) {
                CompactOptionRow(title: "编辑系列", symbol: "rectangle.stack") { selectEditor(.series) }
                CompactOptionRow(title: "编辑出场角色", symbol: "person.2") { selectEditor(.guests) }
            }
            .onDisappear {
                guard !showingOptions, let nextEditor else { return }
                self.nextEditor = nil
                switch nextEditor {
                case .series: editingSeries = true
                case .guests: beginGuestEdit()
                }
            }
        }
        .sheet(isPresented: $editingSeries) { WorkSeriesEditor(work: work) }
    }

    private func selectEditor(_ editor: Editor) {
        nextEditor = editor
        showingOptions = false
    }

    private func moduleHeader(guests: [PickEntry]) -> some View {
        let summary = [
            leading.isEmpty ? nil : "主角 \(leading.count)",
            guests.isEmpty ? nil : "出场 \(guests.count)",
            seriesWorks.isEmpty ? nil : "系列 \(seriesWorks.count)"
        ].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 0) {
            relatedTitle
            relatedOptionsButton
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: adaptive.visual(8)) {
                    Spacer(minLength: adaptive.visual(4))
                    if !expanded {
                        Text(summary)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(theme.palette.secondaryText)
                            .lineLimit(1)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                }.frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起相关" : "展开相关")
            .accessibilityValue(expanded ? "" : summary)
        }
    }

    private func portraits(_ entries: [PickEntry], supporting: Bool) -> some View {
        ForEach(entries) { person in
            let displayed = supporting ? person : person.usingSource(work.id)
            PersonNavigationLink(entry: person) {
                HomeDutyPortraitCard(entry: displayed, metrics: adaptive, compactHeight: true,
                                     appearance: supporting ? .supporting : .leading)
            }.buttonStyle(.plain)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
    }

    private func beginGuestEdit() {
        original = work.seriesGuestIDs
        originalMemberships = Set(work.storySeries.map(\.id))
        draft = work.seriesGuestPersonIDs
        expanded = true
        editingGuests = true
    }

    private func guestSelection(_ candidates: [PickEntry], selected: Set<String>) -> some View {
        List {
            if seriesWorks.isEmpty {
                ContentUnavailableView("还没有同系列作品", systemImage: "rectangle.stack",
                                       description: Text("请先在「相关」的加号菜单中编辑系列，加入其他作品。"))
                    .listRowBackground(Color.clear)
            } else if !people.ready {
                ProgressView("正在读取系列人物…").listRowBackground(Color.clear)
            } else if candidates.isEmpty {
                ContentUnavailableView("没有可选的系列主演角色", systemImage: "person.2")
                    .listRowBackground(Color.clear)
            } else {
                sectionTitle("从系列主演中选择")
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: adaptive.visual(6), trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            ForEach(candidates) { person in
                let included = selected.contains(person.id)
                Button {
                    if included { draft?.remove(person.id) }
                    else { draft?.insert(person.id) }
                } label: {
                    HStack(spacing: adaptive.visual(12)) {
                        PickPortrait(cover: person.cover, silhouette: person.silhouette, photo: person.photo,
                                     photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment)
                            .frame(width: adaptive.visual(52), height: adaptive.visual(52))
                            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(12)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                            Text(person.name).font(.system(.subheadline, design: .serif).weight(.semibold))
                            if !person.leadingActor.isEmpty {
                                Text("CV · " + person.leadingActor).font(.caption).foregroundStyle(theme.palette.secondaryText)
                            }
                        }
                        Spacer()
                        CollectionSelectionMark(selected: included).foregroundStyle(theme.palette.accent)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(included ? .isSelected : [])
                .modifier(WorkChecklistRow(compactInsets: true, first: person.id == candidates.first?.id,
                                           last: person.id == candidates.last?.id))
            }
        }
        .listStyle(.grouped)
        .contentMargins(.horizontal, adaptive.pageInset, for: .scrollContent)
        .contentMargins(.top, 12, for: .scrollContent)
        .modifier(PlayerSheetBackground())
    }

    private func save(_ selected: Set<String>) {
        guard original == work.seriesGuestIDs, originalMemberships == Set(work.storySeries.map(\.id)), !work.isDeleted,
              selected.isSubset(of: Set(candidates.map(\.id))) else {
            error = "系列或主演名单已有变化，请取消后重新选择。"
            return
        }
        let previousCredits = work.seriesGuestCVNames
        do {
            work.seriesGuestIDs = selected.isEmpty ? nil : try JSONEncoder().encode(selected.sorted())
            work.seriesGuestCVNames = WorkSupportingCast.seriesCredits(selected: selected, candidates: candidates)
            try context.save()
            editingGuests = false
        } catch {
            work.seriesGuestIDs = original
            work.seriesGuestCVNames = previousCredits
            self.error = error.localizedDescription
        }
    }
}

/// 横滑作品卡用于故事系列与人物的各类相关作品。
struct RelatedWorkShelf: View {
    let title: String
    let works: [Work]
    let information: [UUID: LibraryWorkInfo]
    var showsMiniPlayer = false
    var person: PickEntry?
    var onQuickPlay: ((UUID) -> Void)?
    @Environment(\.appLayout) private var adaptive
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !works.isEmpty {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                HomeHorizontalShelf(metrics: adaptive) {
                    ForEach(works) { story in
                        if let onQuickPlay, let person {
                            link(story, actor: person.actor(in: story.id) ?? "")
                                .highPriorityGesture(LongPressGesture().onEnded { _ in onQuickPlay(story.id) })
                                .accessibilityAction(named: "快速播放") { onQuickPlay(story.id) }
                        } else {
                            link(story)
                        }
                    }
                }
            }
        }
    }

    private func link(_ story: Work, actor: String? = nil) -> some View {
        var info = information[story.id]
        if let actor { info?.actors = actor }
        return NavigationLink(value: LibraryRoute.work(story.id, showsMiniPlayer: showsMiniPlayer)) {
            WorkLibraryCard(work: story, mode: .grid, info: info, usesSingleLineTitle: true)
                .frame(width: adaptive.visual(typeSize.isAccessibilitySize ? 190 : 140))
        }.buttonStyle(.plain)
    }
}

struct PickAppearanceShelves: View {
    let person: PickEntry
    let confirmedPersonIDs: Set<String>
    let leading: [Work]
    let supporting: [Work]
    let information: [UUID: LibraryWorkInfo]
    let showsMiniPlayer: Bool
    let onQuickPlay: (UUID) -> Void

    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil && ($0.seriesID != nil || $0.seriesGuestIDs != nil) },
           sort: \Work.importedAt, order: .reverse) private var catalogWorks: [Work]
    @State private var references = ObservedPreparation([UUID]())
    private struct SeriesGroup: Identifiable, Equatable {
        let series: StorySeries
        let workIDs: Set<UUID>
        var id: UUID { series.id }
    }
    @State private var seriesGroups = ObservedPreparation([SeriesGroup]())
    @State private var supplementalInformation: [UUID: LibraryWorkInfo] = [:]

    private struct Request: Equatable {
        let catalogIDs: [UUID]
        let personIDs: Set<String>
        let directIDs: Set<UUID>
    }

    var body: some View {
        let directWorks = leading + supporting
        let directIDs = Set(directWorks.map(\.id))
        let referenceIDs = Set(references.value)
        let guestWorks = catalogWorks.filter { referenceIDs.contains($0.id) && !directIDs.contains($0.id) }
        let allSeriesIDs = Set(seriesGroups.value.flatMap(\.workIDs))
        let seriesWorks = catalogWorks.filter { allSeriesIDs.contains($0.id)
            && !directIDs.contains($0.id) && !referenceIDs.contains($0.id) }
        let supplementalRequest = expanded ? HomeGreetingCatalog.Snapshot.unique(guestWorks + seriesWorks) : []
        let info = information.merging(supplementalInformation) { primary, _ in primary }
        let guests = supporting + guestWorks
        let count = leading.count + guests.count + seriesWorks.count
        return VStack(alignment: .leading, spacing: 0) {
            if count > 0 {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: adaptive.visual(8)) {
                        Text("相关作品").font(.subheadline.weight(.semibold))
                        Spacer(minLength: adaptive.visual(4))
                        if !expanded {
                            Text("\(count) 部").font(.caption2.monospacedDigit()).foregroundStyle(theme.palette.secondaryText)
                        }
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold)).foregroundStyle(theme.palette.secondaryText)
                    }
                    .frame(minHeight: AppLayout.interactionHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起相关作品" : "展开相关作品")
                .accessibilityValue("\(count) 部")
                if expanded {
                    VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                        RelatedWorkShelf(title: "主角", works: leading, information: info, showsMiniPlayer: showsMiniPlayer,
                                         person: person, onQuickPlay: onQuickPlay)
                        RelatedWorkShelf(title: "出场", works: guests, information: info, showsMiniPlayer: showsMiniPlayer)
                        ForEach(seriesGroups.value) { group in
                            RelatedWorkShelf(title: group.series.name.isEmpty ? "系列" : "系列 · " + group.series.name,
                                             works: seriesWorks.filter { group.workIDs.contains($0.id) },
                                             information: info, showsMiniPlayer: showsMiniPlayer)
                        }
                    }
                    .padding(.top, adaptive.visual(6))
                    .padding(.bottom, adaptive.visual(14))
                }
            }
        }
        .padding(.horizontal, adaptive.visual(14))
        .appGlass(radius: adaptive.visual(16))
        .prepareObserved(references, input: Request(catalogIDs: catalogWorks.map(\.id),
                                                   personIDs: confirmedPersonIDs, directIDs: directIDs)) {
            [catalogWorks, confirmedPersonIDs, directIDs] in
            catalogWorks.filter {
                !directIDs.contains($0.id) && !$0.seriesGuestPersonIDs.isDisjoint(with: confirmedPersonIDs)
            }.map(\.id)
        }
        .prepareObserved(seriesGroups, input: Request(catalogIDs: catalogWorks.map(\.id),
                                                       personIDs: confirmedPersonIDs, directIDs: Set(leading.map(\.id)))) {
            [catalogWorks, leading] in
            var seen = Set<UUID>()
            let groups = leading.flatMap(\.storySeries).filter { seen.insert($0.id).inserted }
            var members: [UUID: Set<UUID>] = [:]
            for story in catalogWorks {
                for series in story.storySeries where seen.contains(series.id) {
                    members[series.id, default: []].insert(story.id)
                }
            }
            return groups.map { SeriesGroup(series: $0, workIDs: members[$0.id, default: []]) }
        }
        .task(id: supplementalRequest) {
            guard !supplementalRequest.isEmpty else { return }
            let result = await HomeGreetingCatalog.shared.load(supplementalRequest, includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            supplementalInformation = result.information
        }
    }
}
