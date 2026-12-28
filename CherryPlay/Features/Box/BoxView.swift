import SwiftUI
import SwiftData

struct ListeningTrailView: View {
    @State private var selection: BoxPage = .listening
    @State private var summaryIsAnnual: Bool?

    var body: some View {
        LibraryNavigationStack {
            Group {
                switch selection {
                case .purchases:
                    PurchaseRankingView(period: .all, sort: .spending, category: .actors)
                default:
                    ListeningStatisticsView()
                }
            }
            .id(selection).transition(.opacity)
            .environment(\.boxPageSelection, $selection)
            .environment(\.openTrailSummary, { summaryIsAnnual = $0 })
            .accessibilityHidden(summaryIsAnnual != nil)
            .overlay {
                if let summaryIsAnnual {
                    MonthlyListeningSummary(isAnnual: summaryIsAnnual,
                                            initialKind: selection == .purchases ? .purchase : .listening) {
                        self.summaryIsAnnual = nil
                    }
                }
            }
        }
    }
}

struct TrailSummaryButton: View {
    @Environment(\.openTrailSummary) private var openSummary
    @State private var showingOptions = false

    var body: some View {
        Button { showingOptions = true } label: {
            RosterToolIcon(symbol: "gift")
        }
        .accessibilityLabel("月度与年度总结")
        .popover(isPresented: $showingOptions.transaction(playerPopupTransaction)) {
            CompactOptionPopover(rowCount: 2) {
                CompactOptionRow(title: "月度总结", symbol: "calendar") { select(isAnnual: false) }
                CompactOptionRow(title: "年度总结", symbol: "chart.bar.xaxis") { select(isAnnual: true) }
            }
        }
    }

    private func select(isAnnual: Bool) {
        showingOptions = false
        openSummary(isAnnual)
    }
}

struct RosterPickPage: View {
    let close: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        GeometryReader { viewport in
            PickView()
                .environment(\.boxPickViewportInsets, viewport.safeAreaInsets)
                .environment(\.closeRosterPick, close)
        }
        .background {
            Group {
                if theme == .day { DaytimePlayerColors.background(landscape: false) }
                else { HomeAtmosphere() }
            }
            .ignoresSafeArea(.container)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct PickView: View {
    @Environment(\.modelContext) private var context
    @State private var repairError: String?
    @State private var selection: BoxPage = .pickedForYou
    @State private var filter = PickedFilter.all
    @AppStorage(ListeningThresholds.workMinutesKey) private var workListeningMinutes = ListeningThresholds.defaultWorkMinutes
    @State private var preparedListening = PreparedListening()
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil },
           sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var preparedPeople = PreparedPeople()
    @State private var leadPeople = ObservedPreparation([PickEntry]())
    @State private var automatic: [PickEntry] = []
    @State private var sources: [PickSource] = []
    @State private var classified = ObservedPreparation(PickListeningClassification())
    @State private var catalogRequest = ObservedPreparation<[HomeGreetingCatalog.Snapshot]?>(nil)
    @State private var completedRequest: [HomeGreetingCatalog.Snapshot]?
    @State private var preparedInput: PreparationInput?

    private struct PreparationInput: Equatable {
        let request: [HomeGreetingCatalog.Snapshot]?
        let works: [PersistentIdentifier]
        let profiles: [PersistentIdentifier]
    }

    var body: some View {
        let request = catalogRequest.value
        let workIDs = works.map(\.persistentModelID)
        let input = PreparationInput(request: completedRequest, works: workIDs, profiles: profiles.map(\.persistentModelID))
        let ready = request != nil && completedRequest == request && preparedInput == input && preparedPeople.ready
        let canClassify = ready && classified.value.repairedWorks.isEmpty && classified.value.repairedPeople.isEmpty
        let thresholds = ListeningThresholds(workMinutes: workListeningMinutes)
        let heardWorkIDs = filter == .unheard ? preparedHeardWorkIDs(using: thresholds) : nil
        ZStack {
            Group {
                if selection == .pick2 {
                    BoxPick2View(filter: $filter, people: leadPeople.value, sources: sources,
                                 loading: !canClassify, heardWorkIDs: heardWorkIDs,
                                 classification: classified.value, saveCategory: savePerson)
                } else {
                    BoxPickedForYouView(filter: $filter, classification: classified.value, works: works,
                                         heardWorkIDs: heardWorkIDs, classificationReady: canClassify, saveCategory: saveWork)
                }
            }
            .id(selection).transition(.opacity)
        }
        .environment(\.boxPageSelection, $selection)
        .prepareListening(preparedListening, works: filter == .unheard ? works : [],
                          includesHiddenTracks: !thresholds.isWorkThresholdEnabled)
        .prepareObserved(catalogRequest, input: workIDs) { [works] in
            HomeGreetingCatalog.Snapshot.unique(works)
        }
        .task(id: input) {
            guard input.request != nil else { return }
            preparedPeople.connect(automatic: automatic, sources: sources, profiles: profiles)
            leadPeople.connect { [preparedPeople] in
                preparedPeople.entries.compactMap { $0.leadingAppearances() }
            }
            classified.connect { [works, profiles, preparedPeople] in
                Self.snapshot(works: works, profiles: profiles, entries: preparedPeople.entries)
            }
            preparedInput = input
        }
        .onDisappear {
            preparedPeople.disconnect()
            leadPeople.disconnect()
            classified.disconnect()
            preparedInput = nil
        }
        .task(id: ready ? classified.value : nil) {
            guard ready else { return }
            let snapshot = Self.snapshot(works: works, profiles: profiles, entries: preparedPeople.entries)
            guard !snapshot.repairedWorks.isEmpty || !snapshot.repairedPeople.isEmpty else { return }
            do {
                _ = try PickListeningClassification.write(works: snapshot.repairedWorks, people: snapshot.repairedPeople,
                                                          entries: preparedPeople.entries, in: context)
            } catch { repairError = error.localizedDescription }
        }
        .alert("分类整理失败", isPresented: Binding(get: { repairError != nil }, set: { if !$0 { repairError = nil } })) {
            Button("好", role: .cancel) { repairError = nil }
        } message: { Text(repairError ?? "") }
        .task(id: request) {
            guard let request, completedRequest != request else { return }
            let result = await HomeGreetingCatalog.shared.load(request)
            guard !Task.isCancelled else { return }
            automatic = result.automatic
            sources = result.sources
            completedRequest = request
        }
    }
    private func preparedHeardWorkIDs(using thresholds: ListeningThresholds) -> Set<UUID>? {
        let values = preparedListening.values
        let visibleIDs = works.lazy.filter { !$0.isDeleted }.map(\.id)
        guard visibleIDs.allSatisfy({ values[$0] != nil }) else { return nil }
        return Set(visibleIDs.filter { id in
            guard let value = values[id] else { return false }
            return thresholds.hasListenedToWork(seconds: value.seconds, lastListened: value.lastListened)
        })
    }

    private static func snapshot(works: [Work], profiles: [PickProfile], entries: [PickEntry]) -> PickListeningClassification {
        let workChoices = Dictionary(uniqueKeysWithValues: works.map { ($0.id, $0.pickedListeningCategory ?? "") })
        let personChoices = Dictionary(profiles.lazy.filter {
            $0.trashedAt == nil && !$0.permanentlyDeleted && $0.mergedIntoCatalogID == nil
        }.map { ($0.catalogID, $0.pickedListeningCategory ?? "") }, uniquingKeysWith: { first, _ in first })
        let links = Dictionary(entries.map { ($0.id, $0.workIDs) }, uniquingKeysWith: { first, _ in first })
        return PickListeningClassification(works: workChoices, people: personChoices.filter { links[$0.key] != nil }, links: links)
    }

    private func saveWork(_ category: PickedCategory?, _ work: Work) throws -> () throws -> Void {
        let entries = preparedPeople.entries
        let fresh = Self.snapshot(works: works, profiles: profiles, entries: entries)
        let changes = fresh.changing(category, work: work.id)
        return try PickListeningClassification.write(works: changes.works, people: changes.people, entries: entries, in: context)
    }

    private func savePerson(_ category: PickedCategory?, _ person: PickEntry) throws -> () throws -> Void {
        let entries = preparedPeople.entries
        let fresh = Self.snapshot(works: works, profiles: profiles, entries: entries)
        let changes = fresh.changing(category, person: person.id)
        return try PickListeningClassification.write(works: changes.works, people: changes.people, entries: entries, in: context)
    }

}

private struct BoxPick2View: View {
    @Environment(\.boxPageSelection) private var boxPageSelection
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @State private var quickPlayback = RosterQuickPlayback()
    @State private var classifying = false
    @State private var informationPerson: PickEntry?
    @State private var playbackInformation: [UUID: LibraryWorkInfo] = [:]
    @State private var categoryError: String?
    @Binding var filter: PickedFilter
    let people: [PickEntry]
    let sources: [PickSource]
    let loading: Bool
    let heardWorkIDs: Set<UUID>?
    let classification: PickListeningClassification
    let saveCategory: (PickedCategory?, PickEntry) throws -> () throws -> Void
    @State private var selectedID: String?
    @AppStorage("pick.people.shuffleSeed") private var shuffleSeed = 0

    var body: some View {
        let matching = people.filter { person in
            filter.includes(category: classification.people[person.id],
                            unheard: heardWorkIDs?.isDisjoint(with: person.workIDs) == true)
        }
        let shown = matching.sorted {
            boxPickRank($0.id, seed: UInt64(shuffleSeed)) < boxPickRank($1.id, seed: UInt64(shuffleSeed))
        }
        BoxPickCarousel(items: shown, selectedID: $selectedID, filterID: filter.rawValue, shuffleSeed: UInt64(shuffleSeed)) {
            if let boxPageSelection {
                BoxPageHeading(selection: boxPageSelection) {
                    Button {
                        selectedID = nil
                        shuffleSeed = Int.random(in: 1 ... Int.max)
                    } label: {
                        BoxPickToolIcon(symbol: "shuffle", outlined: true)
                    }
                    .disabled(shown.count < 2)
                    .accessibilityLabel("随机排序")
                    Button { classifying = true } label: {
                        BoxPickToolIcon(symbol: "star", outlined: true)
                    }
                    .disabled(loading)
                    .accessibilityLabel("打开 Dinder")
                }
            }
        } filters: {
            BoxPickFilters(selection: $filter)
                .onChange(of: filter) { selectedID = nil }
        } empty: {
            if loading || (filter == .unheard && heardWorkIDs == nil) {
                ProgressView("正在读取人物…")
            } else {
                ContentUnavailableView(filter == .all ? "还没有人物" : "没有符合筛选的人物",
                                       systemImage: "person.crop.rectangle")
            }
        } card: { person, width, height in
            let playing = player.isPlaying && player.currentTrack.map { person.workIDs.contains($0.workID) } == true
            BoxPickPersonCard(person: person, width: width, height: height,
                              category: classification.people[person.id],
                              playing: playing, openInformation: { informationPerson = person },
                              play: {
                                  if playing { player.togglePlayback() }
                                  else { quickPlayback.beginQuickPlayback(person.workIDs, resumesPlayback: resumesPlayback,
                                                                         player: player, context: context) }
                              }, changeCategory: loading ? nil : { category in
                                  do { _ = try saveCategory(category, person) }
                                  catch { categoryError = error.localizedDescription }
                              })
        }
        .onAppear { if shuffleSeed == 0 { shuffleSeed = Int.random(in: 1 ... Int.max) } }
        .allowsHitTesting(quickPlayback.choices.isEmpty)
        .accessibilityHidden(!quickPlayback.choices.isEmpty)
        .overlay {
            if !quickPlayback.choices.isEmpty {
                RosterQuickPlaybackPicker(
                    choices: quickPlayback.choices,
                    information: playbackInformation,
                    queuedIDs: Set(player.pendingItems.filter { $0.kind == .work }.map(\.id)),
                    dismiss: quickPlayback.dismissQuickPlaybackPicker,
                    select: { quickPlayback.startQuickPlayback($0, resumesPlayback: resumesPlayback, player: player, context: context) },
                    enqueue: { quickPlayback.enqueueQuickPlaybackChoices($0, player: player, context: context) })
            }
        }
        .task(id: quickPlayback.choices.map(\.id)) {
            let ids = Set(quickPlayback.choices.map(\.id))
            playbackInformation = Dictionary(sources.lazy.filter { ids.contains($0.id) }.map {
                ($0.id, LibraryWorkInfo(overview: $0.overview, source: $0))
            }, uniquingKeysWith: { first, _ in first })
        }
        .onDisappear { quickPlayback.cancelQuickPlayback() }
        .alert("无法播放", isPresented: Binding(get: { quickPlayback.error != nil }, set: { if !$0 { quickPlayback.error = nil } })) {
            Button("好", role: .cancel) { quickPlayback.error = nil }
        } message: { Text(quickPlayback.error ?? "") }
        .alert("分类未保存", isPresented: Binding(get: { categoryError != nil }, set: { if !$0 { categoryError = nil } })) {
            Button("好", role: .cancel) { categoryError = nil }
        } message: { Text(categoryError ?? "") }
        .modifier(BoxPickInformationOverlay(item: $informationPerson) { person, close in
            BoxPickPersonInformation(person: person, close: close)
        })
        .modifier(BoxPickDinderOverlay(isPresented: $classifying) { close in
            BoxPickPersonDinder(people: people, classification: classification, saveCategory: saveCategory, close: close)
        })
    }

}

private struct BoxPickPersonDinder: View {
    let people: [PickEntry]
    let classification: PickListeningClassification
    let saveCategory: (PickedCategory?, PickEntry) throws -> () throws -> Void
    let close: () -> Void
    @Query private var profiles: [PickProfile]

    var body: some View {
        let unavailable = Set(profiles.filter {
            $0.trashedAt != nil || $0.permanentlyDeleted || $0.mergedIntoCatalogID != nil
        }.map(\.catalogID))
        let effectiveCategory: (PickEntry) -> PickedCategory? = { classification.people[$0.id] }
        BoxPickClassificationDeck(items: people.filter { !unavailable.contains($0.id) }, unit: "人",
                                  effectiveCategory: effectiveCategory, save: { try saveCategory($0, $1) }, close: close, waitsForArtwork: true) { person, width, height, category, setReady in
            BoxPickPersonCard(person: person, width: width, height: height, compact: true,
                              category: category ?? effectiveCategory(person),
                              artworkReady: setReady)
        }
    }

}

private struct BoxPickPersonInformation: View {
    @Environment(\.appLayout) private var adaptive
    let person: PickEntry
    let close: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        let introduction = person.introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        let facts = person.detailLayout.displayFields(person.fields).filter {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        VStack(spacing: 0) {
            HStack {
                Text("人物资料").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .frame(width: AppLayout.interactionHeight, height: AppLayout.interactionHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭人物资料")
            }
            .padding(.leading, adaptive.visual(20)).padding(.trailing, adaptive.visual(8))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                    Text(person.name).font(.title2.weight(.semibold))
                        .workNamePrivacy()
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        if !person.creditedActors.isEmpty {
                            LabeledContent("CV", value: person.creditedActors.joined(separator: "、"))
                        }
                        ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                            LabeledContent(fact.label, value: fact.value)
                        }
                    }
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        Text("人物简介").font(.headline).accessibilityAddTraits(.isHeader)
                        Text(introduction.isEmpty ? "暂无人物简介" : introduction)
                            .foregroundStyle(theme.palette.secondaryText)
                            .textSelection(.enabled)
                    }
                    if !person.tags.isEmpty {
                        VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                            Text("标签").font(.headline).accessibilityAddTraits(.isHeader)
                            PickTagLayout {
                                ForEach(person.tags) { tag in
                                    PickTagBadge(tag: tag)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(adaptive.visual(20))
            }
        }
        .foregroundStyle(theme.palette.primaryText)
    }
}

private struct BoxPickPersonCard: View {
    @Environment(\.appLayout) private var adaptive
    private static let factColors: [PickTagColor] = [.lavender, .rose, .blue, .mint, .gold]

    let person: PickEntry
    let width: CGFloat
    let height: CGFloat
    var compact = false
    var category: PickedCategory?
    var playing = false
    var openInformation: (() -> Void)?
    var play: (() -> Void)?
    var changeCategory: ((PickedCategory?) -> Void)?
    var artworkReady: ((Bool) -> Void)?

    @Environment(\.appTheme) private var theme
    @State private var preparedGlass: (url: URL, glass: BoxPickArtworkGlass)?
    @State private var resolvedGlassURL: URL?
    @State private var resolvedPortraitURL: URL?

    private var isArtworkReady: Bool {
        guard let artworkURL else { return true }
        return resolvedPortraitURL == artworkURL && resolvedGlassURL == artworkURL
    }

    private var artworkGlass: BoxPickArtworkGlass? {
        guard let preparedGlass, preparedGlass.url == artworkURL else { return nil }
        return preparedGlass.glass
    }

    private var artworkURL: URL? {
        if person.photo != nil, let url = person.photoURL { return url }
        return person.silhouette == nil ? person.cover : nil
    }

    var body: some View {
        let introduction = person.introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        let facts = person.detailLayout.displayFields(person.fields).filter {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        VStack(alignment: .leading, spacing: adaptive.visual(10)) {
            GeometryReader { geometry in
                PickPortrait(cover: person.cover, silhouette: person.silhouette, photo: person.photo,
                             photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment,
                             onArtworkResolved: artworkReady == nil ? nil : { resolvedPortraitURL = artworkURL })
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
            .artworkPrivacy()
            .accessibilityHidden(true)
            .frame(height: min(height, width * (compact ? 1.55 : 1.62)) * (compact ? 0.45 : 0.40))
            .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
            .overlay(alignment: .topLeading) {
                if let category { BoxPickCategoryBadge(category: category, compact: compact, ink: cardInk) }
            }

            HStack(alignment: .firstTextBaseline, spacing: adaptive.visual(7)) {
                Text(person.name)
                    .font(.system(.headline, design: .serif).weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .workNamePrivacy()
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)

                if !person.creditedActors.isEmpty {
                    WorkDetailMetadataChip(title: "CV", value: person.creditedActors.joined(separator: "、"),
                                           color: PickTagColor.rose.ink(for: theme), compactFontSize: 12)
                }
            }

            if !facts.isEmpty {
                PickTagLayout(spacing: adaptive.visual(6), rowSpacing: 5, maxRows: 2) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                        let color = Self.factColors[index % Self.factColors.count]
                        WorkDetailMetadataChip(title: fact.label, value: fact.value,
                                               color: color.ink(for: theme), compactFontSize: 12)
                    }
                }
                .clipped()
            }

            BoxPickIntroduction(text: introduction.isEmpty ? "暂无人物简介" : introduction, ink: cardInk)

            if !compact { actions }
        }
        .padding(adaptive.visual(12))
        .frame(width: width, height: height, alignment: .topLeading)
        .foregroundStyle(cardInk)
        .background {
            BoxPickCardBackplate(width: width, height: height, compact: compact,
                                 tintColor: artworkGlass?.tint, frostedCover: artworkGlass?.cover)
        }
        .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(26)))
        .onChange(of: isArtworkReady, initial: true) { _, ready in
            artworkReady?(ready)
        }
        .task(id: artworkURL) {
            guard let url = artworkURL else { return }
            let glass = await BoxPickArtworkGlass.load(url)
            guard !Task.isCancelled else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                preparedGlass = glass.map { (url, $0) }
                resolvedGlassURL = url
            }
        }
    }

    private var actions: some View {
        HStack(spacing: adaptive.visual(8)) {
            if let play {
                Button(action: play) {
                    Label(playing ? "暂停收听" : "快速收听", systemImage: playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(DetailCategoryActionStyle(height: 44))
            }
            if let openInformation {
                Button(action: openInformation) { RosterToolIcon(symbol: "book.closed") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看人物资料")
            }
            if let changeCategory {
                BoxPickCategoryButton(category: category, changeCategory: changeCategory)
            }
        }
    }

    private var cardInk: Color {
        theme == .day ? Color(red: 0.25, green: 0.17, blue: 0.22) : Color(red: 0.98, green: 0.94, blue: 0.93)
    }
}

enum BoxPage: String {
    static let trailPages: [Self] = [.listening, .purchases]
    static let pickPages: [Self] = [.pickedForYou, .pick2]

    case purchases = "消费回顾"
    case listening = "收听回顾"
    case pickedForYou = "Pick"
    case pick2 = "Pick2"

    var title: String {
        switch self {
        case .purchases: "消费记录"
        case .listening: "收听记录"
        case .pickedForYou: "FLOW"
        case .pick2: "FLOW2"
        }
    }
}

extension EnvironmentValues {
    @Entry var boxPageSelection: Binding<BoxPage>? = nil
    @Entry var openTrailSummary: (Bool) -> Void = { _ in }
}

private extension EnvironmentValues {
    @Entry var closeRosterPick: (() -> Void)? = nil
}

struct BoxPageHeading<Tools: View>: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var selection: BoxPage
    @ViewBuilder let tools: () -> Tools

    @Environment(\.appTheme) private var theme
    @Environment(\.closeRosterPick) private var closeRosterPick

    var body: some View {
        RosterPageHeading(toolSpacing: isPick ? 2 : nil) {
            titleButton
        } tools: {
            if isPick, let closeRosterPick {
                Button(action: closeRosterPick) {
                    BoxPickToolIcon(symbol: "chevron.left", outlined: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回花名册")
            }
            tools().buttonStyle(.plain)
        }
    }

    private var isPick: Bool { BoxPage.pickPages.contains(selection) }
    private var pickOnPink: Bool { isPick && theme == .day }

    private var titleButton: some View {
        let pages = isPick ? BoxPage.pickPages : BoxPage.trailPages
        let index = pages.firstIndex(of: selection) ?? 0
        let nextPage = pages[(index + 1) % pages.count]
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) { selection = nextPage }
        } label: {
            HStack(alignment: .bottom, spacing: adaptive.visual(4)) {
                RosterPageTitle(title: selection.title, ink: pickOnPink ? DaytimePlayerColors.primary : nil)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(pickOnPink ? DaytimePlayerColors.secondary : theme.palette.secondaryText)
                    .padding(.bottom, adaptive.visual(8))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selection.title)
        .accessibilityHint("切换到\(nextPage.title)")
        .accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
#Preview("听迹") {
    ListeningTrailView()
        .modelContainer(for: [Work.self, DLsiteWatchRecord.self, DLsiteWatchFolder.self,
                              DLsiteWatchTag.self, DLsiteWatchBudget.self, DLsiteCreatorSubscription.self,
                              DLsiteEditionSubscription.self, PickProfile.self], inMemory: true)
}
#endif
