import SwiftUI
import SwiftData
import UIKit

enum WorkDetailPanel: String, Identifiable {
    case introduction, management, information
    var id: String { rawValue }
}

/// 播放器只在打开面板时按作品身份读取文字档案。
struct WorkInformationSheet: View {
    @Query private var works: [Work]
    @State private var overview: WorkOverview?
    @Environment(\.dismiss) private var dismiss
    private let playerPage: PlayerInformationPage?
    private let showsUnifiedBackground: Bool
    private let onClose: (() -> Void)?

    init(workID: UUID, playerPage: PlayerInformationPage? = nil,
         showsUnifiedBackground: Bool = false, onClose: (() -> Void)? = nil) {
        self.playerPage = playerPage
        self.showsUnifiedBackground = showsUnifiedBackground
        self.onClose = onClose
        _works = Query(filter: #Predicate<Work> { $0.id == workID })
    }

    var body: some View {
        if let work = works.first, !work.isDeleted {
            Group {
                if let overview {
                    WorkDetailSheet(work: work, panel: .information, overview: overview, usesExternalBackground: true, onClose: onClose,
                                    hidesListBackground: showsUnifiedBackground, playerPage: playerPage)
                } else if let playerPage {
                    playerPage.backdrop.overlay { ProgressView() }
                } else {
                    LibraryNavigationStack {
                        List {
                            ProgressView("正在读取作品资料…")
                                .listRowBackground(Color.clear)
                        }
                            .scrollContentBackground(showsUnifiedBackground ? .hidden : .automatic)
                            .toolbarBackground(.hidden, for: .navigationBar)
                            .toolbar(.visible, for: .navigationBar)
                            .styledNavigationTitle("作品资料")
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("返回") {
                                    if let onClose { onClose() } else { dismiss() }
                                } }
                            }
                    }
                }
            }
            .task(id: work.overviewArchive) {
                let archive = work.overviewArchive
                let loaded = await Task.detached(priority: .userInitiated) {
                    guard let metadata = WorkMetadataArchive.read(archive) else { return WorkOverview() }
                    return WorkOverview(importFallbackTitle: metadata.importFallbackTitle,
                                        fields: metadata.fields, userFields: metadata.userFields,
                                        synopsis: metadata.synopsis, characters: metadata.characters,
                                        appreciation: metadata.appreciation)
                }.value
                guard !Task.isCancelled else { return }
                overview = loaded
            }
        } else if let playerPage {
            playerPage.backdrop.overlay { Button("返回播放器", action: playerPage.close) }
        } else {
            LibraryNavigationStack {
                ContentUnavailableView("作品已不可用", systemImage: "doc.questionmark")
                    .toolbarBackground(.hidden, for: .navigationBar)
                    .toolbar(.visible, for: .navigationBar)
                            .styledNavigationTitle("作品资料")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("返回") {
                                    if let onClose { onClose() } else { dismiss() }
                                } }
                    }
            }
        }
    }
}

/// 只读作品资料与两类管理入口；作品名称只出现在详情封面卡。
struct WorkDetailSheet: View {
    @Environment(\.appLayout) private var adaptive
    let work: Work
    let panel: WorkDetailPanel
    let overview: WorkOverview
    var usesExternalBackground = false
    var onClose: (() -> Void)? = nil
    var hidesListBackground = false
    var playerPage: PlayerInformationPage?
    private var inPlayer: Bool { playerPage != nil }
    private var playerInk: PlayerColors? { playerPage?.ink }
    private var detailsText: Color { playerInk?.primaryText ?? theme.palette.primaryText }
    private var detailsSecondary: Color { playerInk?.secondaryText ?? theme.palette.secondaryText }
    private var supportingInk: Color {
        playerInk?.nightCover == true ? detailsSecondary : theme.supportingCreditInk
    }
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.dismiss) private var dismiss
    var onRoleCreated: ((PickEntry) -> Void)? = nil
    @State private var sheetNavigation = LibraryNavigation()
    var onTrashAfterMerge: () -> Void = {}
    var onSeriesSaved: () -> Void = {}
    @State private var mergingMetadata = false
    @State private var trashAfterMerge = false
    @State private var selectedName: String?
    @State private var createdRole: PickEntry?
    private enum Tab: String {
        case information = "基本信息", synopsis = "剧情简介", characters = "角色介绍", appreciation = "赏析"
    }
    @State private var credits = ObservedPreparation([WorkSupportingCast.Credit]())
    @State private var tab: Tab = .information
    @State private var saveError: String?
    @State private var editsTitle = false
    @State private var editsBasic = false
    @State private var editsSynopsis = false
    @State private var editsCharacters = false
    @State private var editsAppreciation = false
    @State private var updatesArtwork = false
    @State private var managesCircles = false
    @State private var managesCharacters = false
    @State private var editsSeries = false
    @State private var showsDLsiteDescription = false
    @State private var collectsDLsite = false
    @State private var applyingDLsite = false

    private var title: String {
        switch panel {
        case .information, .introduction: "作品资料"
        case .management: "资料编辑"
        }
    }

    var body: some View {
        LibraryNavigationStack(navigation: sheetNavigation) {
            Group {
                if let playerPage {
                    PlayerInformationLayout(page: playerPage, work: work, overview: overview,
                                            hasArchive: !playerArchiveTabs.isEmpty) {
                        readOnlyInformation
                    }
                } else if usesExternalBackground {
                    List {
                        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                            readOnlyInformation
                        }
                        .frame(maxWidth: 750)
                        .frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    .scrollContentBackground(hidesListBackground ? .hidden : .automatic)
                    .toolbarBackground(.hidden, for: .navigationBar)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: adaptive.visual(16)) {
                            switch panel {
                            case .information, .introduction:
                                readOnlyInformation
                            case .management:
                                editing
                            }
                        }
                        .padding(adaptive.visual(20)).frame(maxWidth: 750).frame(maxWidth: .infinity)
                    }
                    .background {
                        if panel == .management { HomeAtmosphere() }
                        else { AppAtmosphere() }
                    }
                    .toolbarBackground(.hidden, for: .navigationBar)
                }
            }
            .foregroundStyle(detailsText)
            .toolbar(inPlayer ? .hidden : (usesExternalBackground ? .visible : .automatic), for: .navigationBar)
            .prepareObserved(credits, input: HomeGreetingCatalog.Snapshot(work)) { [work, overview] in
                WorkSupportingCast.storyCredits(for: work, overview: overview)
            }
            .styledNavigationTitle(inPlayer ? "" : title)
            .toolbar {
                if panel == .management {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            PageActionSymbol(symbol: "xmark", nightColor: theme.palette.primaryText).frame(width: 44, height: 44)
                        }.accessibilityLabel("关闭").disabled(applyingDLsite)
                    }
                } else if usesExternalBackground && !inPlayer {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("返回") { if let onClose { onClose() } else { dismiss() } }
                    }
                } else if !inPlayer {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
            }
            .interactiveDismissDisabled(applyingDLsite)
            .overlay { if applyingDLsite { ProgressView("正在归档…").padding(adaptive.visual(16)).background(.regularMaterial, in: RoundedRectangle(cornerRadius: adaptive.visual(16))) } }
            .onAppear { if panel == .introduction { tab = .synopsis } }
            .alert("未能保存", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
            .sheet(isPresented: $mergingMetadata, onDismiss: {
                if trashAfterMerge { dismiss() }
            }) {
                WorkMetadataMergeSheet(sourceID: work.id) {
                    trashAfterMerge = true
                    onTrashAfterMerge()
                }
            }
            .sheet(isPresented: Binding(get: { selectedName != nil }, set: { if !$0 { selectedName = nil } }),
                   onDismiss: showCreatedRole) {
                PickProfileCreateSheet(requiredWork: work, initialName: selectedName ?? "") { createdRole = $0 }
                    .modifier(PlayerSheetBackground(enabled: usesExternalBackground))
            }
            .sheet(isPresented: $managesCharacters, onDismiss: showCreatedRole) {
                WorkCharacterManager(work: work, overview: overview) { createdRole = $0 }
            }
            .sheet(isPresented: $editsSeries) { WorkSeriesEditor(work: work, onSave: onSeriesSaved) }
            .sheet(isPresented: $managesCircles) { WorkCircleEditor(work: work, overview: overview) { dismiss() } }
            .sheet(isPresented: $updatesArtwork) { WorkArtworkUpdateSheet(work: work, overview: overview) }
            .sheet(isPresented: $editsTitle) { WorkTitleEditor(work: work, overview: overview) }
            .sheet(isPresented: $editsBasic) { WorkBasicInfoEditor(work: work, overview: overview) { dismiss() } }
            .sheet(isPresented: $editsSynopsis) { WorkIntroductionEditor(work: work, overview: overview, kind: .synopsis) { dismiss() } }
            .sheet(isPresented: $editsCharacters) { WorkIntroductionEditor(work: work, overview: overview, kind: .characters) { dismiss() } }
            .sheet(isPresented: $editsAppreciation) { WorkIntroductionEditor(work: work, overview: overview, kind: .appreciation) { dismiss() } }
            .sheet(isPresented: $showsDLsiteDescription) {
                if let description = overview.dlsiteDescription {
                    DLsiteDescriptionSavedSheet(work: work, description: description) { dismiss() }
                }
            }
            .sheet(isPresented: $collectsDLsite) {
                DLsiteMetadataPicker(onApply: { draft, cover, images in
                    applyingDLsite = true
                    Task {
                        defer { applyingDLsite = false; WorkArtworkUpdateStore.discard(cover); images.values.forEach { WorkArtworkUpdateStore.discard($0) } }
                        do { try await DLsiteExistingWorkStore.apply(draft, cover: cover, images: images, work: work, hasCover: overview.cover != nil, context: modelContext); dismiss() }
                        catch { saveError = error.localizedDescription }
                    }
                }, roleNames: Array(Set(WorkIntroduction.characters(from: overview.characters).map(\.name)
                    + WorkIntroduction.characters(from: work.customCharacters ?? "").map(\.name))).sorted())
            }
        }.tint(playerInk?.nightCover == true ? Color.white : theme.palette.accent)
    }

    private func showCreatedRole() {
        guard let createdRole else { return }
        self.createdRole = nil
        if let onRoleCreated {
            onRoleCreated(createdRole)
            dismiss()
        } else {
            sheetNavigation.openPerson(createdRole)
        }
    }

    private var playerArchiveTabs: [Tab] {
        let synopsis = work.customSynopsis ?? overview.synopsis
        let characters = work.customCharacters ?? overview.characters
        return [
            synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .synopsis,
            WorkIntroduction.characters(from: characters).isEmpty ? nil : .characters
        ].compactMap { $0 }
    }

    @ViewBuilder private var readOnlyInformation: some View {
        let rows = inPlayer ? [] : visibleInformation
        let synopsis = (work.customSynopsis ?? overview.synopsis).trimmingCharacters(in: .whitespacesAndNewlines)
        let characters = WorkIntroduction.characters(from: work.customCharacters ?? overview.characters)
        let appreciation = overview.appreciation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let available: [Tab] = inPlayer ? playerArchiveTabs : [
            rows.isEmpty ? nil : .information,
            synopsis.isEmpty ? nil : .synopsis,
            characters.isEmpty ? nil : .characters,
            appreciation.isEmpty ? nil : .appreciation
        ].compactMap { $0 }
        if let first = available.first {
            let current = available.contains(tab) ? tab : first
            if available.count > 1 {
                Picker("作品资料", selection: Binding(get: { current }, set: { tab = $0 })) {
                    ForEach(available, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented)
            }
            if inPlayer {
                ScrollView {
                    VStack(alignment: .leading, spacing: adaptive.visual(10)) {
                        archiveContent(current, rows: rows, synopsis: synopsis, characters: characters,
                                       appreciation: appreciation, single: available.count == 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }
                .id(current)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
            } else {
                archiveContent(current, rows: rows, synopsis: synopsis, characters: characters,
                               appreciation: appreciation, single: available.count == 1)
            }
        }
    }

    @ViewBuilder private func archiveContent(_ current: Tab, rows: [(key: String, value: String)],
                                             synopsis: String, characters: [WorkCharacter],
                                             appreciation: String, single: Bool) -> some View {
        switch current {
        case .information: information(rows)
        case .synopsis: textCard(synopsis, title: single ? current.rawValue : nil)
        case .characters: characterCards(characters)
        case .appreciation: textCard(appreciation, title: single ? current.rawValue : nil)
        }
    }

    private var visibleInformation: [(key: String, value: String)] {
        let fields = overview.effectiveFields
        return informationKeys(fields).compactMap { key in
            guard let value = field(key, fields: fields)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return (key, value)
        }
    }

    private func information(_ rows: [(key: String, value: String)]) -> some View {
        let primaryKeys = ["标题", "原标题", "声优", "社团"]
        let releaseKeys = ["销售平台", "门牌", "发售日", "更新日", DLsiteMetadataDraft.officialPriceField, "链接"]
        let purchaseKeys = ["购入价", "购入时间"]
        let creditKeys = ["作者", "编剧", "剧本", "插画", "音乐", "翻译"]
        let groupedKeys = primaryKeys + releaseKeys + purchaseKeys + creditKeys
        return VStack(alignment: .leading, spacing: adaptive.visual(12)) {
            let keys = inPlayer ? ["原标题", "声优", "社团"] : primaryKeys
            informationGroup(nil, keys: keys, rows: rows)
            informationGroup("发行信息", keys: releaseKeys, rows: rows)
            informationGroup("购入记录", keys: purchaseKeys, rows: rows)
            informationGroup("其他创作者", keys: creditKeys, rows: rows)
            informationGroup("其他资料", keys: rows.map(\.key).filter { !groupedKeys.contains($0) }, rows: rows)
        }
    }

    @ViewBuilder private func informationGroup(_ title: String?, keys: [String], rows: [(key: String, value: String)]) -> some View {
        let group = keys.compactMap { key in rows.first { $0.key == key } }
        if !group.isEmpty {
            WorkDetailCard(title: title, playerHeading: playerInk?.secondaryText, playerFill: playerInk?.readingCardFill) {
                ForEach(group, id: \.key) { row in
                    if row.key == "标题" || row.key == "原标题" {
                        WorkSelectableNotes(text: AttributedString(row.value),
                                            color: UIColor(row.key == "标题" ? detailsText : detailsSecondary),
                                            textStyle: row.key == "标题" ? .headline : .subheadline) { selectedName = $0 }
                    } else {
                        HStack(alignment: .top, spacing: adaptive.visual(12)) {
                            let label = row.key == DLsiteMetadataDraft.officialPriceField ? "原价" : (row.key == "声优" ? "CV" : row.key)
                            Text(label)
                                .accessibilityLabel(row.key == DLsiteMetadataDraft.officialPriceField ? DLsiteMetadataDraft.officialPriceLabel : label)
                                .foregroundStyle(detailsSecondary)
                                .frame(width: 72, alignment: .leading)
                            if row.key == "声优" {
                                VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                                    ForEach([false, true], id: \.self) { supporting in
                                        let names = credits.value.filter { $0.supporting == supporting }.map(\.name)
                                        if !names.isEmpty {
                                            Text((supporting ? "助演 · " : "主演 · ") + names.joined(separator: "、"))
                                                .foregroundStyle(supporting ? supportingInk : detailsText)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                            } else if row.key == "购入价", let price = PurchaseStatistics.price(overview.effectiveFields[row.key]) {
                                purchaseUnit.amountLine(price).textSelection(.enabled)
                            } else if row.key == "链接", let url = URL(string: row.value),
                                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""), let host = url.host {
                                Link(host == "dlsite.com" || host.hasSuffix(".dlsite.com") ? "DLsite 作品页" : host, destination: url)
                            } else {
                                WorkSelectableNotes(text: AttributedString(row.value), color: UIColor(detailsText)) {
                                    selectedName = $0
                                }
                            }
                        }.font(.subheadline).multilineTextAlignment(.leading)
                    }
                }
            }
        }
    }

    private func textCard(_ text: String, title: String?) -> some View {
        WorkDetailCard(title: title, playerHeading: playerInk?.secondaryText, playerFill: playerInk?.readingCardFill) { selectableNotes(text) }
    }

    private func selectableNotes(_ text: String) -> some View {
        WorkSelectableNotes(text: workNotes(text), color: UIColor(detailsText)) { selectedName = $0 }
    }

    private func informationKeys(_ fields: [String: String]) -> [String] {
        let defaults = ["标题", "原标题", "门牌", "声优", "社团", "发售日", "更新日", "购入价", "购入时间",
                        DLsiteMetadataDraft.officialPriceField, "作者", "编剧", "剧本", "插画", "音乐", "翻译", "销售平台", "链接"]
        let hidden = Set(["车牌", "发售日期", "购入日期", "CV", "聲優", "平台", "币种", "资料来源", "采集时间",
                          "来源封面地址", "社团资料来源", "翻译版本主页面RJ", "OpenList 压缩包来源"])
        return defaults + fields.keys.filter {
            !defaults.contains($0) && !hidden.contains($0) && !WorkInfoEditing.isLegacySeriesField($0)
        }.sorted()
    }

    private func field(_ key: String, fields: [String: String]) -> String? {
        switch key {
        case "门牌": fields["门牌"] ?? fields["车牌"] ?? WorkSalesIdentityStore.identity(for: work)?.code
        case "销售平台": fields["销售平台"] ?? fields["平台"] ?? (WorkSalesIdentity.resolve(fields: fields, platform: work.salesPlatform)?.platform == WorkSalesIdentity.dlsite ? "DLsite" : nil)
        case "标题": work.displayTitle(fallback: overview.importFallbackTitle ?? "")
        case "声优": credits.value.map(\.name).joined(separator: "、")
        case "发售日": fields["发售日"] ?? fields["发售日期"]
        case "购入时间": fields["购入时间"] ?? fields["购入日期"]
        case "链接": fields["链接"] ?? fields["资料来源"]
        case DLsiteMetadataDraft.officialPriceField: fields[key].flatMap { Int($0) }.map { $0.formatted() + " pt" } ?? fields[key]
        case "购入价": PurchaseStatistics.price(fields[key]).map { purchaseUnit.money($0) } ?? fields[key]
        default: fields[key]
        }
    }

    private func characterCards(_ values: [WorkCharacter]) -> some View {
        ForEach(values) { character in
            WorkDetailCard(title: character.name, playerHeading: playerInk?.secondaryText, playerFill: playerInk?.readingCardFill, onBuildRole: { selectedName = character.name }) {
                let fields = character.fields.filter {
                    !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !WorkRoleAppearance.isClassificationField(label: $0.label, value: $0.value)
                }
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    HStack(alignment: .top) {
                        Text(field.label).foregroundStyle(detailsSecondary)
                            .frame(width: 72, alignment: .leading)
                        selectableNotes(field.value)
                    }.font(.subheadline)
                }
                if !character.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    selectableNotes(character.description)
                }
            }
        }
    }

    private var editing: some View {
        LazyVStack(alignment: .leading, spacing: adaptive.visual(24)) {
            WorkManagementSection(title: "作品资料") {
                action("编辑作品名称", "pencil") { editsTitle = true }
                Divider()
                action("更换作品封面", "photo") { updatesArtwork = true }
                Divider()
                action("编辑基本信息", "list.bullet.rectangle") { editsBasic = true }
                Divider()
                action("编辑剧情简介", "text.alignleft") { editsSynopsis = true }
                Divider()
                action("编辑角色介绍", "person.text.rectangle") { editsCharacters = true }
                Divider()
                action("编辑赏析", "text.quote") { editsAppreciation = true }
            }
            WorkManagementSection(title: "社团、人物与 CV") {
                action("管理社团", "building.2") { managesCircles = true }
                Divider()
                action("管理角色与 CV", "person.2") { managesCharacters = true }
                Divider()
                action(work.seriesID == nil ? "增加作品系列" : "编辑作品系列", "rectangle.stack") { editsSeries = true }
            }
            action("归并作品资料", "arrow.triangle.merge") { mergingMetadata = true }
                .padding(.horizontal, adaptive.visual(20))
                .homeGlass(radius: adaptive.visual(12), showsFlowers: false)
            if overview.dlsiteDescription != nil {
                WorkEditorAction("整理已采集内容") { showsDLsiteDescription = true }
            }
            WorkEditorAction("从 DLsite 补充资料") { collectsDLsite = true }
        }
    }

    private func action(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            WorkManagementRow(title: title, symbol: symbol)
        }.buttonStyle(.plain)
    }
}

struct WorkManagementSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        SettingsSection(title, symbol: "", titleFont: .system(size: 13),
            contentInset: 20, showsTitleSymbol: false, contentVerticalInset: 0,
            titleHorizontalInset: 0, titleMinHeight: 16, radius: 12) { content }
    }
}

struct WorkManagementRow: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let symbol: String
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: adaptive.visual(8)) {
            SettingsIconLabel(title, symbol: symbol, spacing: 12, columnWidth: 18, iconSize: 18, iconWeight: .medium)
                .appFormFont(.body)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(theme.palette.secondaryText).accessibilityHidden(true)
        }.frame(minHeight: 52).contentShape(Rectangle())
    }
}

private func workNotes(_ text: String) -> AttributedString {
    let clean = text.replacingOccurrences(of: #"(?m)^#{1,6}\s+"#, with: "", options: .regularExpression)
    return (try? AttributedString(markdown: clean, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(clean)
}

private struct WorkSelectableNotes: UIViewRepresentable {
    let text: AttributedString
    let color: UIColor
    var textStyle: UIFont.TextStyle = .subheadline
    let onBuild: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBuild: onBuild) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onBuild = onBuild
        // 保留原有的手势选区，只有正文或主题变化时才替换文本。
        let rendered = NSMutableAttributedString(string: "")
        let baseFont = UIFont.preferredFont(forTextStyle: textStyle)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        for run in text.runs {
            let intent = run.inlinePresentationIntent
            var traits = baseFont.fontDescriptor.symbolicTraits
            if intent?.contains(.stronglyEmphasized) == true { traits.insert(.traitBold) }
            if intent?.contains(.emphasized) == true { traits.insert(.traitItalic) }
            let font = baseFont.fontDescriptor.withSymbolicTraits(traits).map {
                UIFont(descriptor: $0, size: baseFont.pointSize)
            } ?? baseFont
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph
            ]
            let content = NSMutableAttributedString(string: String(text.characters[run.range]), attributes: attributes)
            let range = NSRange(location: 0, length: content.length)
            if let link = run.link { content.addAttribute(.link, value: link, range: range) }
            if intent?.contains(.strikethrough) == true {
                content.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            rendered.append(content)
        }
        if view.attributedText != rendered { view.attributedText = rendered }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onBuild: (String) -> Void

        init(onBuild: @escaping (String) -> Void) { self.onBuild = onBuild }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let text = textView.text, let selection = Range(range, in: text) else { return nil }
            let name = text[selection].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let action = UIAction(title: "建人物", image: UIImage(systemName: "person.badge.plus")) { [weak self] _ in
                textView.resignFirstResponder()
                self?.onBuild(name)
            }
            return UIMenu(children: [action] + suggestedActions)
        }
    }
}
