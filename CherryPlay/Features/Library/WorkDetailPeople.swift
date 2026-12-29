import SwiftUI
import SwiftData

/// 「相关」中的角色卡与社团/CV入口，复用花名册列表卡和既有导航。
struct WorkDetailPeople: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    let overview: WorkOverview
    let preparedPeople: PreparedPeople
    let seriesRevision: Int
    let onSeriesSaved: () -> Void
    @State private var seriesGroups = ObservedPreparation([SeriesGroup]())

    struct SeriesGroup: Equatable {
        let series: StorySeries
        let memberIDs: Set<UUID>
    }

    private struct SeriesInput: Equatable {
        let workID: UUID
        let visibleIDs: [UUID]
        let revision: Int
    }
    @Environment(\.appTheme) private var theme
    @Environment(LibraryNavigation.self) private var navigation
    @State private var showsActorOptions = false
    @State private var selectedActor: String?
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse) private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var catalog: HomeGreetingCatalog.Result?
    private var entries: [PickEntry] { preparedPeople.entries }

    @State private var leadingActors = ObservedPreparation([String]())
    private var actors: [String] { leadingActors.value }
    private var circles: [String] { LibraryWorkInfo.circleNames(in: overview) }
    var body: some View {
        // 保持可见作品顺序，来回切换故事可以复用同一份人物来源索引。
        let visibleWorks = works.contains { $0.id == work.id } ? works : works + [work]
        let request = HomeGreetingCatalog.Snapshot.unique(visibleWorks)
        // 编辑系列不会改变作品查询的 ID 清单，保存后用版本号重新准备。
        return cardContent
            .prepareObserved(seriesGroups, input: SeriesInput(workID: work.id, visibleIDs: works.map(\.id),
                                                              revision: seriesRevision)) { [work, works] in
                let series = work.storySeries
                guard !series.isEmpty else { return [] }
                let ids = Set(series.map(\.id))
                var members: [UUID: Set<UUID>] = [:]
                for story in works where story.id != work.id && !story.isDeleted {
                    for membership in story.storySeries where ids.contains(membership.id) {
                        members[membership.id, default: []].insert(story.id)
                    }
                }
                return series.compactMap { group in
                    members[group.id].map { SeriesGroup(series: group, memberIDs: $0) }
                }
            }
            .prepareObserved(leadingActors, input: HomeGreetingCatalog.Snapshot(work)) { [work, overview] in
                WorkSupportingCast.credits(for: work, overview: overview).filter { !$0.supporting }.map(\.name)
            }
            .task(id: request) { await load(request) }
            .preparePeople(catalog == nil ? nil : preparedPeople,
                           automatic: catalog?.automatic ?? [], sources: catalog?.sources ?? [],
                           profiles: profiles, workID: work.id)
    }

    private var leading: [PickEntry] {
        let cast = WorkSupportingCast.read(work.supportingCast)
        return entries.filter { cast?.includes($0, workID: work.id) != true }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            WorkSeriesRelatedView(work: work, leading: leading, visibleWorks: works,
                                  seriesGroups: seriesGroups.value, catalog: catalog, profiles: profiles,
                                  onSeriesSaved: onSeriesSaved)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: adaptive.visual(6)) { circleButton; actorButton }
                VStack(spacing: adaptive.visual(6)) { circleButton; actorButton }
            }
            RelatedListeningCalendar(works: [work], purchasedDates: LibraryWorkInfo.purchaseDate(in: overview).map { [$0] } ?? [])
            if let catalog, catalog.unreadableSources > 0 {
                Text("部分角色资料读取失败").font(.caption).foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

    private var circleButton: some View {
        Group {
            if circles.count == 1, let circle = circles.first {
                categoryLink(.circles, name: circle) { destinationLabel("社团作品", symbol: "building.2") }
            } else {
                Menu {
                    ForEach(circles, id: \.self) { circle in categoryLink(.circles, name: circle) { Text(circle) } }
                } label: { destinationLabel("社团作品", symbol: "building.2") }.disabled(circles.isEmpty)
            }
        }.buttonStyle(.plain)
    }
    private var actorButton: some View {
        Button {
            if let actor = actors.first, actors.count == 1 {
                openActor(actor)
            } else {
                showsActorOptions = true
            }
        } label: { destinationLabel("CV 作品", symbol: "person.wave.2") }
        .buttonStyle(.plain)
        .disabled(actors.isEmpty)
        .compactOptionPopoverAnchor(isPresented: $showsActorOptions) {
            CompactOptionPopover(rowCount: actors.count, width: 200) {
                ForEach(actors, id: \.self) { actor in
                    CompactOptionRow(title: actor) {
                        selectedActor = actor
                        showsActorOptions = false
                    }
                }
            }
            .onDisappear {
                guard let selectedActor else { return }
                self.selectedActor = nil
                openActor(selectedActor)
            }
        }
    }

    private func openActor(_ actor: String) {
        navigation.path.append(.category(LibraryCategoryFilter(category: .actors, name: actor)))
    }
    private func categoryLink<Label: View>(_ category: LibraryCategory, name: String, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: LibraryRoute.category(LibraryCategoryFilter(category: category, name: name))) { label() }
    }
    private var destinationInk: Color { theme == .day ? PickTagColor.rose.ink(for: theme) : theme.palette.accent }

    private func destinationLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.subheadline)
            .foregroundStyle(destinationInk)
            .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, adaptive.visual(12))
            .appGlass(radius: adaptive.visual(16))
    }

    private func load(_ request: [HomeGreetingCatalog.Snapshot]) async {
        let loaded = await HomeGreetingCatalog.shared.load(request)
        guard !Task.isCancelled else { return }
        catalog = loaded
    }
}


/// 作品和人物的统计区共用同一套题头及月历，调用端决定作品统计范围。
struct RelatedListeningCalendar: View {
    let works: [Work]
    let purchasedDates: [Date]
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @State private var preparedListening = ObservedPreparation(WorkListeningHistory())
    @State private var calendarSelection = ListeningCalendarSelection()

    var body: some View {
        let history = preparedListening.value
        let calendar = ListeningHistory.calendar
        let today = calendar.startOfDay(for: .now)
        // 购入日期按 UTC 解析，先还原成用户填写的本地日历日。
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let purchaseDay = purchasedDates.min().flatMap {
            ListeningHistory.date(ListeningHistory.key($0, calendar: utc), calendar: calendar)
        }
        let joined = purchaseDay ?? works.map(\.importedAt).min().map { calendar.startOfDay(for: $0) }
        let daysSinceJoining = joined.map { max(0, calendar.dateComponents([.day], from: $0, to: today).day ?? 0) }
        let monthInterval = calendar.dateInterval(of: .month, for: calendarSelection.date)
        let monthly = ListeningHistory.calendarDays(in: calendarSelection.date, calendar: calendar)
            .compactMap { $0 }
            .filter { $0 <= today }
            .map { history.days[ListeningHistory.key($0), default: 0] }
        let dayCount = history.days.values.filter { $0 > 0 }.count
        let todayKey = ListeningHistory.key(today, calendar: calendar)
        let recentRecordedDay = history.days.filter { $0.value > 0 && $0.key <= todayKey }.keys.max()
            .flatMap { ListeningHistory.date($0, calendar: calendar) }
        let recentPlaybackDay = history.lastListened.map { calendar.startOfDay(for: $0) }
            .flatMap { $0 <= today ? $0 : nil }
        let lastListeningDay = [recentRecordedDay, recentPlaybackDay].compactMap { $0 }.max()
        let monthlyDayCount = monthly.filter { $0 > 0 }.count
        let monthLabel = monthInterval.map { calendar.isDate($0.start, equalTo: today, toGranularity: .month) } == true
            ? "本月" : "当月"
        return VStack(spacing: adaptive.visual(16)) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: adaptive.visual(14)) {
                    listeningMetrics(joined, daysSinceJoining, history.seconds, dayCount)
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                    listeningMetrics(joined, daysSinceJoining, history.seconds, dayCount)
                }
            }
            .padding(adaptive.visual(14))
            .homeGlass(showsFlowers: false)
            ReviewCalendarMonthCard(selection: calendarSelection,
                monthlyValue: "\(monthLabel)收听 \(ListeningHistory.reviewDuration(monthly.reduce(0, +)))",
                monthlyWorks: "收听 \(monthlyDayCount) 天", lastListeningDay: lastListeningDay) { date in
                    .listening(history.days[ListeningHistory.key(date), default: 0])
                }
        }
        .prepareObserved(preparedListening, input: works.map(\.id)) { [works] in
            var history = WorkListeningHistory()
            var seen = Set<UUID>()
            for work in works where seen.insert(work.id).inserted {
                history.add(WorkListeningStore.history(work))
            }
            return history
        }
    }

    @ViewBuilder
    private func listeningMetrics(_ joined: Date?, _ days: Int?, _ seconds: Double, _ dayCount: Int) -> some View {
        metric("已加入", value: days.map { "\($0) 天" } ?? "—",
               detail: joined?.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))) ?? "—")
        Divider().overlay(theme.palette.border)
        metric("累计收听", value: ListeningHistory.reviewDuration(seconds), detail: "收听 \(dayCount) 天")
    }

    private func metric(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(4)) {
            Text(title).font(.caption).foregroundStyle(theme.palette.secondaryText)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(theme.palette.primaryText).fixedSize(horizontal: true, vertical: false)
            Text(detail).font(.caption2).foregroundStyle(theme.palette.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
