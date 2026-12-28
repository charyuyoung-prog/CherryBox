import SwiftUI
import SwiftData

/// 人物名片引用作品摘录和用户修改，关联作品仍进入原作品详情。
struct PickDetailView: View {
    @Environment(\.appLayout) private var adaptive
    let entry: PickEntry
    var showsMiniPlayer = false
    var tagSuggestions: [PickTag] = []
    @ScaledMetric(relativeTo: .title) private var nameTitleSize: CGFloat = 24
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var preparedPeople = PreparedPeople()
    @State private var preparedWorks = PreparedRelatedWorks()
    @State private var confirmsTrash = false
    @Environment(\.showPlayer) private var showPlayer
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumesPlayback = true
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.pickTagCategoryTexts) private var categoryTexts
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var works: [Work]
    @Query private var profiles: [PickProfile]
    @State private var sources: [PickSource] = []
    @State private var automaticEntries: [PickEntry] = []
    @State private var information: [UUID: LibraryWorkInfo] = [:]
    @State private var unreadable = 0
    @State private var favoriteError: String?
    @State private var showingProfileMenu = false
    @State private var pendingProfileMenuAction: ProfileMenuAction?
    @State private var showingMergeRecords = false
    @State private var editing = false
    @State private var editingTags = false
    @State private var editingPhoto = false
    @State private var merging = false
    @State private var quickPlaybackTask: Task<Void, Never>?
    @State private var quickPlaybackError: String?
    @State private var isHeaderExpanded = false
    @State private var headerTint: (source: ArtworkLoadInput, color: Color)?
    @AppStorage(ArtworkPrivacy.key) private var hidesArtwork = false
    @State private var panel: Panel = .introduction

    private enum Panel { case works, introduction }

    private enum ProfileMenuAction {
        case editProfile, editPhoto, editTags, merge, mergeRecords, confirmTrash
    }

    private var profile: PickProfile? { profiles.first { $0.catalogID == entry.id } }
    private var selected: [Work] { preparedWorks.works }
    // body只读准备好的值；不能在导航／布局更新中重新遍历人物库。
    private var current: PickEntry { preparedPeople.entries.first { $0.id == entry.id } ?? entry }

    init(entry: PickEntry, showsMiniPlayer: Bool = false, tagSuggestions: [PickTag] = []) {
        self.entry = entry
        self.showsMiniPlayer = showsMiniPlayer
        self.tagSuggestions = tagSuggestions
        let id = entry.id
        let legacy = entry.legacyIDs
        let workIDs = entry.workIDs
        // 自动来源及后续手动关联／归并都在查询中覆盖，不为单人物查询整库作品。
        _works = Query(filter: #Predicate<Work> { work in
            !work.isHidden && work.trashedAt == nil &&
                (workIDs.contains(work.id) || work.characterProfiles.contains { profile in
                    profile.catalogID == id || profile.mergedIntoCatalogID == id
                })
        }, sort: \Work.importedAt, order: .reverse)
        _profiles = Query(filter: #Predicate<PickProfile> {
            $0.catalogID == id || $0.mergedIntoCatalogID == id || legacy.contains($0.catalogID)
        })
    }

    private var base: PickEntry {
        // 传给编辑器的来源快照不含自定义字段，便于准确保留未编辑资料的跟随状态。
        let visible = current
        var base = visible
        if let source = visible.sources.first { base.name = source.name; base.actor = source.actor }
        base.silhouette = nil
        return base.usingSource(profile?.sourceWorkID)
    }

    private func page(_ person: PickEntry, leading: [Work], supporting: [Work]) -> some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                identityCard(person)
                DetailCategoryBar(options: [Panel.introduction, .works], selection: $panel) {
                    $0 == .introduction ? "人物介绍" : "相关作品"
                }.accessibilityLabel("人物名片内容")
                if panel == .introduction {
                    introductionPanel(person)
                } else {
                    relatedWorksPanel(person, leading: leading, supporting: supporting)
                }
                if unreadable > 0 {
                    Text("\(unreadable) 部作品的资料暂时无法读取。").font(.footnote).foregroundStyle(theme.palette.secondaryText)
                }
            }.padding(.horizontal, adaptive.visual(20)).padding(.bottom, adaptive.visual(24)).frame(maxWidth: 750, alignment: .leading).frame(maxWidth: .infinity).playbackContentPadding()
        }
        .safeAreaInset(edge: .bottom) { if showsMiniPlayer { MiniPlayerView { showPlayer() } } }
        .background { AppAtmosphere() }.foregroundStyle(theme.palette.primaryText)
        .styledNavigationTitle("Profile", serif: true)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { profileToolbar }
        .navigationDestination(isPresented: $showingMergeRecords) { [targetID = entry.id] in
            PickMergeRecordsView(targetID: targetID)
        }
    }

    var body: some View {
        let person = current
        let selected = self.selected
        let supporting = selected.filter { WorkSupportingCast.read($0.supportingCast)?.includes(person, workID: $0.id) == true }
        let supportingIDs = Set(supporting.map(\.id))
        let leading = selected.filter { !supportingIDs.contains($0.id) }
        return page(person, leading: leading, supporting: supporting)
        .onChange(of: profile?.trashedAt) { if profile?.trashedAt != nil { dismiss() } }
        .onChange(of: profile?.mergedIntoCatalogID) { if profile?.mergedIntoCatalogID != nil { dismiss() } }
        .alert("移入角色回收站？", isPresented: $confirmsTrash) {
            Button("取消", role: .cancel) { }
            Button("移入回收站", role: .destructive) {
                do { try PickTrashStore.move(person, in: context); dismiss() }
                catch { favoriteError = error.localizedDescription }
            }
        } message: {
            Text("角色暂时从花名册和首页移除，作品、音轨及作品统计保留。30天内可从「设定 → 回收站 → 角色」恢复；到期后永久清除角色整理资料。")
        }
        .alert("无法保存最爱", isPresented: Binding(
            get: { favoriteError != nil }, set: { if !$0 { favoriteError = nil } }
        )) {
            Button("好", role: .cancel) { favoriteError = nil }
        } message: { Text(favoriteError ?? "") }
        .sheet(isPresented: $editing) {
            PickProfileEditor(entry: base, profile: profile, works: selected)
        }
        .sheet(isPresented: $merging) { PickMergeSheet(source: person) }
        .sheet(isPresented: $editingPhoto) {
            let sourceID = person.portraitSource?.id
            PickPhotoEditor(entry: person.profileSources.usingSource(sourceID),
                            work: leading.first { $0.id == sourceID }, profile: profile)
        }
        .sheet(isPresented: $editingTags) { PickTagEditor(entry: person, suggestions: tagSuggestions) }
        .task(id: HomeGreetingCatalog.Snapshot.unique(selected)) {
            await loadSources()
        }
        .prepareRelatedWorks(preparedWorks, entry: entry, works: works, profiles: profiles)
        .preparePeople(preparedPeople, automatic: automaticEntries.isEmpty ? [entry] : automaticEntries, sources: sources, profiles: profiles)

    }

    @ToolbarContentBuilder private var profileToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showingProfileMenu = true
            } label: {
                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain).accessibilityLabel("人物名片选项")
            .popover(isPresented: $showingProfileMenu, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                let hasMergeRecords = profiles.contains { $0.mergedIntoCatalogID == entry.id }
                CompactOptionPopover(rowCount: hasMergeRecords ? 6 : 5, width: 190) {
                    CompactOptionRow(title: "编辑人物资料", symbol: "pencil") { chooseProfileMenuAction(.editProfile) }
                    CompactOptionRow(title: "更换人物照片", symbol: "photo") { chooseProfileMenuAction(.editPhoto) }
                    CompactOptionRow(title: "标签管理", symbol: "tag") { chooseProfileMenuAction(.editTags) }
                    CompactOptionRow(title: "归并到已有名片", symbol: "person.2") { chooseProfileMenuAction(.merge) }
                    if hasMergeRecords {
                        CompactOptionRow(title: "归并记录", symbol: "doc.text") { chooseProfileMenuAction(.mergeRecords) }
                    }
                    CompactOptionRow(title: "移入角色回收站", symbol: "trash") { chooseProfileMenuAction(.confirmTrash) }
                        .foregroundStyle(.red)
                }
                .onDisappear(perform: runProfileMenuAction)
            }
        }
    }

    private func chooseProfileMenuAction(_ action: ProfileMenuAction) {
        pendingProfileMenuAction = action
        showingProfileMenu = false
    }

    private func runProfileMenuAction() {
        guard !showingProfileMenu, let action = pendingProfileMenuAction else { return }
        pendingProfileMenuAction = nil
        switch action {
        case .editProfile: editing = true
        case .editPhoto: editingPhoto = true
        case .editTags: editingTags = true
        case .merge: merging = true
        case .mergeRecords: showingMergeRecords = true
        case .confirmTrash: confirmsTrash = true
        }
    }

    private func loadSources() async {
        let loaded = await HomeGreetingCatalog.shared.load(HomeGreetingCatalog.Snapshot.unique(selected), includingInformation: true)
        guard !Task.isCancelled else { return }
        sources = loaded.sources; information = loaded.information; unreadable = loaded.unreadableSources
        automaticEntries = loaded.automatic
    }

    private func introductionPanel(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(20)) {
            let sections = person.detailLayout.sections.filter { $0 != .keywords || !person.tags.isEmpty }
            ForEach(sections, id: \.self) { section in
                VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                    switch section {
                    case .information:
                        basicInformation(person)
                    case .keywords:
                        profileSectionHeader("关键词", showsManagement: true)
                        tagsContent(person)
                    case .introduction:
                        profileSectionHeader("个人简介")
                        if person.introduction.isEmpty {
                            Text("暂无个人简介")
                                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        } else {
                            Text(notes(person.introduction)).font(.subheadline).lineSpacing(5).textSelection(.enabled)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(16)).appGlass(radius: adaptive.visual(22))
            }
        }
    }

    @ViewBuilder private func basicInformation(_ person: PickEntry) -> some View {
        profileSectionHeader("基本信息")
        if person.fields.isEmpty {
            Text("暂无基本信息")
                .font(.subheadline).foregroundStyle(theme.palette.secondaryText)
        }
        let fields = person.detailLayout.displayFields(person.fields)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: adaptive.visual(16)),
                                 count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: adaptive.visual(12)) {
            ForEach(fields.indices, id: \.self) { index in
                let field = fields[index]
                HStack(spacing: adaptive.visual(6)) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(field.label).font(.caption)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(theme.palette.secondaryText)
                    .frame(width: typeSize.isAccessibilitySize ? 72 : 28)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(field.value.isEmpty ? "未填写" : field.value).font(.subheadline)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// 三张资料卡共用标题行高度和分隔线，避免按钮改变标题的位置。
    private func profileSectionHeader(_ title: String, showsManagement: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(4)) {
            HStack(alignment: .center, spacing: adaptive.visual(12)) {
                Text(title).font(.system(.headline, design: .rounded).weight(.semibold))
                    .foregroundStyle(theme.palette.accent)
                    .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(5))
                    .background {
                        Capsule()
                            .fill(LinearGradient(colors: [theme.palette.accent.opacity(theme == .day ? 0.12 : 0.16), theme.palette.accent.opacity(theme == .day ? 0.035 : 0.06)],
                                                 startPoint: .leading, endPoint: .trailing))
                    }
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if showsManagement {
                    Button("管理", systemImage: "slider.horizontal.3") { editingTags = true }
                        .font(.subheadline).frame(minHeight: 36)
                        .accessibilityLabel("标签管理")
                }
            }.frame(minHeight: 36, alignment: .center)
            Rectangle().fill(theme.palette.accent.opacity(theme == .day ? 0.16 : 0.24)).frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func relatedWorksPanel(_ person: PickEntry, leading: [Work], supporting: [Work]) -> some View {
        let mergedIDs = profiles.filter { $0.mergedIntoCatalogID == person.id }.map(\.catalogID)
        let confirmedIDs = Set(mergedIDs + [person.id, entry.id])
        return VStack(alignment: .leading, spacing: adaptive.visual(16)) {
            PickAppearanceShelves(person: person, confirmedPersonIDs: confirmedIDs, leading: leading, supporting: supporting,
                                  information: information, showsMiniPlayer: showsMiniPlayer, onQuickPlay: startQuickPlayback)
            if !leading.isEmpty {
                RelatedListeningCalendar(works: leading, purchasedDates: leading.compactMap { information[$0.id]?.purchased })
            }
        }
        .alert("无法播放", isPresented: Binding(
            get: { quickPlaybackError != nil }, set: { if !$0 { quickPlaybackError = nil } }
        )) { Button("好", role: .cancel) { quickPlaybackError = nil } }
        message: { Text(quickPlaybackError ?? "") }
        .onDisappear {
            quickPlaybackTask?.cancel()
            quickPlaybackTask = nil
            quickPlaybackError = nil
        }
    }

    private func startQuickPlayback(_ workID: UUID) {
        quickPlaybackTask?.cancel()
        quickPlaybackError = nil
        quickPlaybackTask = Task { @MainActor in
            let failure = await PickQuickPlayback.play(workID, resumes: resumesPlayback, player: player, context: context)
            guard !Task.isCancelled else { return }
            quickPlaybackError = failure
        }
    }

    private func identityCard(_ person: PickEntry) -> some View {
        DetailHeaderResizeControl(isExpanded: $isHeaderExpanded, subject: "人物") { dragOffset in
            PickHeaderLayout(expansion: isHeaderExpanded ? 1 : 0, dragOffset: dragOffset) {
                compactIdentityCard(person)
                    .opacity(isHeaderExpanded ? 0 : 1)
                    .allowsHitTesting(!isHeaderExpanded)
                    .accessibilityHidden(isHeaderExpanded)
                expandedIdentityCard(person)
                    .opacity(isHeaderExpanded ? 1 : 0)
                    .allowsHitTesting(isHeaderExpanded)
                    .accessibilityHidden(!isHeaderExpanded)
            }
        }
    }

    private func compactIdentityCard(_ person: PickEntry) -> some View {
        let tintSource = headerTintSource(for: person)
        let identity = VStack(alignment: .leading, spacing: adaptive.visual(4)) {
            Text(person.name).font(.headline.weight(adaptive.prefersLighterInk ? .medium : .semibold))
            if !person.creditedActors.isEmpty {
                Text("CV · \(person.creditedActors.joined(separator: "、"))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.palette.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)

        return Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    identityPortrait(person)
                        .frame(height: adaptive.visual(120)).padding(.top, 44)
                        .mask(LinearGradient(colors: [.white, .white, .clear], startPoint: .top, endPoint: .bottom))
                    identity.padding(.horizontal, adaptive.visual(12)).padding(.bottom, 44)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                HomeArtworkLayout(minimumHeight: adaptive.visual(140), leadingFraction: 0.60,
                                  padding: adaptive.visual(12), fillsProposedHeight: true) {
                    identity.padding(.vertical, 34)
                }
                .background {
                    GeometryReader { geometry in
                        identityPortrait(person)
                            .frame(width: geometry.size.width * 0.68, height: geometry.size.height)
                            .mask {
                                LinearGradient(stops: [
                                    .init(color: .white, location: 0),
                                    .init(color: .white, location: 0.44),
                                    .init(color: .white.opacity(0.15), location: 0.80),
                                    .init(color: .clear, location: 1)
                                ], startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            favoriteButton(person).padding(.trailing, adaptive.visual(6))
        }
        .background {
            if let headerTint, headerTint.source == tintSource {
                LinearGradient(colors: [.clear, headerTint.color.opacity(theme == .day ? 0.24 : 0.22)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .homeGlass(radius: adaptive.visual(16), artwork: true)
        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
        .task(id: tintSource) {
            guard let tintSource else { headerTint = nil; return }
            guard let request = await tintSource.request(),
                  let image = await ArtworkThumbnailCache.load(request),
                  !Task.isCancelled,
                  let color = await BoxPickArtworkGlass.tint(from: image),
                  !Task.isCancelled else { return }
            headerTint = (tintSource, color)
        }
    }

    private func headerTintSource(for person: PickEntry) -> ArtworkLoadInput? {
        guard !hidesArtwork else { return nil }
        if let photo = person.photo, let url = person.photoURL {
            guard photo.valid else { return nil }
            return ArtworkLoadInput(url: url, pixels: 160, crop: PickPhotoPreview.crop(for: photo))
        }
        guard person.silhouette == nil, let cover = person.cover else { return nil }
        return ArtworkLoadInput(url: cover, pixels: 160)
    }

    private func identityPortrait(_ person: PickEntry) -> some View {
        PickPortrait(cover: person.cover, silhouette: person.silhouette, photo: person.photo,
                     photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment)
            .accessibilityHidden(true)
    }

    private func expandedIdentityCard(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(12)) {
            identityPortrait(person)
                .frame(height: adaptive.visual(typeSize.isAccessibilitySize ? 280 : 320))
                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                .overlay(alignment: .topTrailing) {
                    favoriteButton(person).padding(adaptive.visual(6))
                }
            ZStack(alignment: .bottomTrailing) {
                VStack(alignment: .center, spacing: adaptive.visual(6)) {
                    Text(person.name).font(.system(size: max(18, nameTitleSize * (1 - (1 - adaptive.visualScale) * 0.45)), weight: adaptive.prefersLighterInk ? .medium : .semibold, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    if !person.creditedActors.isEmpty {
                        Text("CV · \(person.creditedActors.joined(separator: "、"))").font(.body)
                            .foregroundStyle(theme.palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.multilineTextAlignment(.center)
                    .padding(.horizontal, typeSize.isAccessibilitySize && adaptive.visualScale < 1 ? 0 : adaptive.visual(64))
                    .frame(maxWidth: .infinity, minHeight: adaptive.visual(64), alignment: .center)
                    .accessibilityElement(children: .combine)
                HomeFloralEtching(theme: theme, showsWholeFlower: true)
                    .frame(width: adaptive.visual(76), height: adaptive.visual(64)).opacity(1.5).offset(x: adaptive.visual(8), y: adaptive.visual(8))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(adaptive.visual(16)).appGlass(radius: adaptive.visual(22))
    }

    private func favoriteButton(_ person: PickEntry) -> some View {
        return Button {
            Task {
                do { try await PickFavorites.update(.person(person.id), in: context) }
                catch { favoriteError = error.localizedDescription }
            }
        } label: {
            Image(systemName: person.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: adaptive.symbol(17), weight: .medium))
                .foregroundStyle((person.isFavorite ? theme.palette.accent : theme.palette.primaryText).opacity(0.85))
                .frame(width: adaptive.visual(34), height: adaptive.visual(34))
                .background(theme.palette.surface.opacity(0.3), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(person.isFavorite ? "取消最爱" : "添加到最爱")：\(person.name)")
        .accessibilityValue(person.isFavorite ? "已添加" : "未添加")
    }

    private func tagsContent(_ person: PickEntry) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(12)) {
            ForEach(PickTagCategory.allCases) { category in
                let tags = person.tags.filter { $0.category == category }
                if !tags.isEmpty {
                    tagCategoryCell(category, tags: tags)
                }
            }
        }
    }

    private func tagCategoryCell(_ category: PickTagCategory, tags: [PickTag]) -> some View {
        PickTagLayout(spacing: adaptive.visual(6)) {
            ForEach(tags) { tag in
                TagNavigationLink(tag: tag) {
                    PickTagBadge(tag: tag)
                }.buttonStyle(.plain)
                    .accessibilityLabel("查看\(tag.name)人物合集")
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(adaptive.visual(12))
            .background(theme.palette.accent.opacity(theme == .day ? 0.045 : 0.075), in: RoundedRectangle(cornerRadius: adaptive.visual(12)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(categoryTexts.title(category))
    }

    private func notes(_ text: String) -> AttributedString {
        let clean = text.replacingOccurrences(of: #"(?m)^#{1,6}\s+"#, with: "", options: .regularExpression)
        return (try? AttributedString(markdown: clean, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(clean)
    }
}

/// 同时测量两种题头的自然高度，让滚动内容和手柄一起跟随拖动。
private struct PickHeaderLayout: Layout {
    var expansion: CGFloat
    var dragOffset: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(expansion, dragOffset) }
        set { (expansion, dragOffset) = (newValue.first, newValue.second) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let naturalSize = ProposedViewSize(width: width, height: nil)
        let compactHeight = subviews[0].sizeThatFits(naturalSize).height
        let expandedHeight = subviews[1].sizeThatFits(naturalSize).height
        let height = compactHeight + (expandedHeight - compactHeight) * expansion + dragOffset
        return CGSize(width: width, height: min(max(compactHeight, expandedHeight),
                                               max(min(compactHeight, expandedHeight), height)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        subviews[1].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
