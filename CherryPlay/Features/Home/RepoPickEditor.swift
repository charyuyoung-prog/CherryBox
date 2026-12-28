import ImageIO
import Photos
import SwiftData
import SwiftUI
import UIKit

private let repoPickListInset: CGFloat = 20
private let repoPickSectionSpacing: CGFloat = 20
private let repoPickHeaderInsets = EdgeInsets(top: 0, leading: 4, bottom: 8, trailing: 4)

private struct RepoPickSource: Identifiable {
    let id: String
    let title: String
    let code: String
    let cv: String
    let circle: String
    var coverURL: URL? = nil
    var cover: CGImage? = nil
    var purchaseFields: [String: String] = [:]
    var purchaseDay: String? = nil
    var releaseDay: String? = nil
    var person: PickEntry? = nil

    var portraitCrop: ArtworkCrop? {
        guard let person, person.photoURL != nil, let photo = person.photo else { return nil }
        return ArtworkCrop(turns: photo.turns, zoom: photo.zoom, horizontal: photo.horizontal,
                           vertical: photo.vertical, layout: .square, adjustment: photo.adjustment)
    }

    var builtinPortrait: String? {
        guard let person else { return nil }
        return (PickSilhouette(rawValue: person.silhouette ?? "") ?? .short).rawValue
    }

    var details: String {
        [code, cv, circle].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var searchText: String { LibraryWorkInfo.searchText(title + "\n" + details) }
}

private struct RepoPickSlot: Identifiable {
    var id: String { work.id }
    var work: RepoPickSource
    var heading = ""
    var review = ""
    var isIncluded = true
    var lastListeningDay: String?
    var firstListeningOrImportDay: String?
    var customDate: Date?

    func timelineDay(using source: RepoTimelineDateSource) -> String? {
        switch source {
        case .lastListening: lastListeningDay
        case .firstListeningOrImport: firstListeningOrImportDay
        case .purchase: work.purchaseDay
        case .release: work.releaseDay
        case .custom: customDate.map { ListeningHistory.key($0) }
        }
    }
    var coverOverride: RepoPickDisplay.Cover? = nil
    var customWorkTitle: String? = nil

    var editableWorkTitle: String {
        get { customWorkTitle ?? work.title }
        set { customWorkTitle = newValue }
    }

    var posterTitle: String {
        let title = editableWorkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? work.title : title
    }

    func cover(using defaults: RepoPickDisplay) -> RepoPickDisplay.Cover {
        coverOverride ?? defaults.cover
    }

    var hasWrittenContent: Bool {
        !heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !review.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var posterReview: String { review.trimmingCharacters(in: .whitespacesAndNewlines) }
    var headingFits: Bool { heading.count <= RepoPickLimit.heading }
}

private enum RepoTimelineDateSource: String, CaseIterable {
    case lastListening = "最后收听时间"
    case firstListeningOrImport = "首次收听／导入时间"
    case purchase = "购入时间"
    case release = "发售时间"
    case custom = "自定义日期"

    var missingLabel: String {
        switch self {
        case .lastListening: "暂无收听记录"
        case .firstListeningOrImport: "暂无收听或导入日期"
        case .purchase: "暂无购入日期"
        case .release: "暂无发售日期"
        case .custom: "尚未设置日期"
        }
    }
}

private enum RepoTimelineTextSize: String, CaseIterable {
    case small = "小字版"
    case large = "大字版"
}

private struct RepoPickDisplay {
    var timelineDateSource = RepoTimelineDateSource.lastListening
    var timelineTextSize = RepoTimelineTextSize.large
    var title = true
    var code = true
    var cv = true
    var circle = true
    var receiptColor = RepoReceiptColor.pink
    var showsReviews = true
    var gridReviewLines = 6
    var receiptReviewLines = 3
    static let collectionReviewLines = 7
    var cover: Cover = .original

    func reviewLines(for format: RepoPickFormat) -> Int? {
        switch format {
        case .grid, .people: gridReviewLines
        case .receipt: receiptReviewLines
        case .reviewCollection: Self.collectionReviewLines
        case .listeningTimeline: nil
        }
    }

    enum Cover: String, CaseIterable {
        case original = "原图"
        case blurred = "模糊"
        case hidden = "隐藏"
    }
}

private enum RepoReceiptColor: String, CaseIterable {
    case pink = "粉色"
    case purple = "紫色"
    case white = "白色"

    var headingInk: Color {
        switch self {
        case .pink: Color(red: 0.53, green: 0.22, blue: 0.34)
        case .purple: Color(red: 0.25, green: 0.15, blue: 0.35)
        case .white: Color(red: 0.18, green: 0.18, blue: 0.20)
        }
    }

    var paper: Color {
        switch self {
        case .pink: Color(red: 1, green: 0.87, blue: 0.91)
        case .purple: Color(red: 0.73, green: 0.66, blue: 0.82)
        case .white: Color(red: 0.99, green: 0.98, blue: 0.96)
        }
    }
}

private enum RepoPickExportMode: String, CaseIterable {
    case day = "日间"
    case night = "夜间"
    case both = "都要"
    case transparent = "透明背景"

    var themes: [AppTheme] {
        switch self {
        case .day, .transparent: [.day]
        case .night: [.night]
        case .both: [.day, .night]
        }
    }
}

private enum RepoPickLimit {
    static let maxWorks = 9
    static let title = 24
    static let signature = 16
    static let heading = 8

    static func counter(_ value: String, limit: Int) -> some View {
        let count = value.count
        return Text(count > limit ? "超出 \(count - limit) 字 · \(count)/\(limit)" : "\(count)/\(limit) 字")
            .font(.caption.monospacedDigit())
            .foregroundStyle(count > limit ? Color.red : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct RepoPickWorkRow: View {
    @Environment(\.appLayout) private var adaptive
    let work: RepoPickSource
    var title: String? = nil
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: adaptive.visual(12)) {
            Group {
                if let cover = work.cover {
                    Image(decorative: cover, scale: 1)
                        .resizable().scaledToFill().frame(width: 58, height: 46)
                        .artworkPrivacy()
                } else if let person = work.person {
                    if work.coverURL == nil {
                        PickPortrait(cover: nil, silhouette: person.silhouette,
                                     builtinAdjustment: person.builtinAdjustment)
                            .artworkPrivacy()
                    } else {
                        PickPortrait(cover: person.cover, silhouette: person.silhouette,
                                     photo: person.photo, photoURL: person.photoURL)
                    }
                } else {
                    LocalArtwork(url: work.coverURL, maximumPixels: 256)
                }
            }
            .frame(width: 58, height: 46)
            .clipShape(.rect(cornerRadius: adaptive.visual(7)))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: adaptive.visual(4)) {
                Text(title ?? work.title).workNamePrivacy().font(.subheadline.weight(.semibold)).lineLimit(2)
                if let detail = subtitle ?? (work.details.isEmpty ? nil : work.details) {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }
}

private struct RepoPickDisplayFields: View {
    @Binding var display: RepoPickDisplay
    let limitsToTwo: Bool

    private var reachedLimit: Bool {
        limitsToTwo && [display.code, display.cv, display.circle].count(where: { $0 }) >= 2
    }

    var body: some View {
        Toggle("作品名", isOn: $display.title)
        Toggle("作品编号（RJ／BJ）", isOn: $display.code).disabled(reachedLimit && !display.code)
        Toggle("CV", isOn: $display.cv).disabled(reachedLimit && !display.cv)
        Toggle("社团", isOn: $display.circle).disabled(reachedLimit && !display.circle)
    }
}

enum RepoPickFormat: CaseIterable, Hashable {
    case grid, receipt, reviewCollection, listeningTimeline, people

    var maxWorks: Int {
        switch self {
        case .grid, .listeningTimeline, .people: RepoPickLimit.maxWorks
        case .receipt: 1
        case .reviewCollection: 8
        }
    }

    var icon: String {
        switch self {
        case .grid: "star"
        case .people: "person.2"
        case .receipt: "receipt"
        case .reviewCollection: "rectangle.split.2x1"
        case .listeningTimeline: "calendar"
        }
    }

    var title: String {
        switch self {
        case .grid: "FLOW 推荐格"
        case .people: "FLOW2"
        case .receipt: "单部作品小票"
        case .reviewCollection: "多作品 · 感想合集"
        case .listeningTimeline: "收听时间线"
        }
    }
}

struct RepoPickEditor: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme
    var format: RepoPickFormat = .grid
    var people: [PickEntry] = []
    var loadingPeople = false
    @Environment(\.boxPageSelection) private var boxPageSelection
    private var isPeople: Bool { format == .people }
    private var entryName: String { isPeople ? "人物" : "作品" }
    private var countUnit: String { isPeople ? "人" : "部" }
    private var isReceipt: Bool { format == .receipt }
    @Environment(\.playbackContentClearance) private var bottomClearance
    @AppStorage(ArtworkPrivacy.key) private var privateArtwork = false
    @AppStorage(WorkNamePrivacy.key) private var privateNames = false
    @State private var initializedPrivacy = false
    @State private var composing = false
    @State private var adding = false
    @State private var editing: RepoPickSlot?
    @State private var listEditMode = EditMode.inactive
    @State private var title = ""
    @State private var signature = ""
    @State private var display = RepoPickDisplay()
    @State private var displayDraft = RepoPickDisplay()
    @State private var upperReceiptFields: [WorkInfoRow] = []
    @State private var lowerReceiptFields: [WorkInfoRow] = []
    @State private var receiptEditMode = EditMode.inactive
    @State private var slots: [RepoPickSlot] = []
    @State private var previewing = false
    @State private var showingDisplaySettings = false
    @State private var titleDraft = ""
    @State private var signatureDraft = ""
    @State private var previewPage: PreviewPage?
    @State private var preparingPreview = false
    @State private var previewTask: Task<Void, Never>?
    @State private var saving = false
    @State private var showingExportOptions = false
    @State private var pendingExport: RepoPickExportMode?
    @State private var status: String?

    private struct PreviewPage {
        let poster: RepoPickPoster
        let size: CGSize
        let png: Data
        let theme: AppTheme
    }

    private var includedSlots: [RepoPickSlot] { slots.filter(\.isIncluded) }
    private var needsPairedWorks: Bool {
        format == .reviewCollection && !includedSlots.count.isMultiple(of: 2)
    }

    private var canPreview: Bool { !includedSlots.isEmpty && !needsPairedWorks }
    var body: some View {
        Group {
            if isReceipt { receiptEditor } else if composing { editor } else { selection }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isPeople, let boxPageSelection {
                BoxPageHeading(selection: boxPageSelection) { EmptyView() }
                    .padding(.horizontal, repoPickListInset)
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaPadding(.bottom, bottomClearance)
        .background { HomeAtmosphere() }
        .tint(theme.palette.accent)
        .styledNavigationTitle(isPeople ? "" : format.title)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if composing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("预览", action: makePreview).disabled(!canPreview || preparingPreview)
                }
            }
        }
        .onAppear {
            guard !initializedPrivacy else { return }
            if isReceipt { title = "DLSITE" }
            display.cover = privateArtwork ? (isReceipt ? .hidden : .blurred) : .original
            display.title = !privateNames
            if format == .reviewCollection {
                display.title = false
                display.circle = false
            }
            if isReceipt && privateNames {
                display.code = false
                display.cv = false
                display.circle = false
            }
            initializedPrivacy = true
        }
        .sheet(isPresented: $adding) {
            LibraryNavigationStack {
                if isPeople {
                    RepoPickPeoplePicker(people: people, loading: loadingPeople,
                                         existing: Set(slots.map(\.id)),
                                         capacity: format.maxWorks - includedSlots.count, add: addWorks)
                } else {
                    RepoPickSourcePicker(existing: isReceipt ? [] : Set(slots.map(\.id)),
                                         includedCount: isReceipt ? 0 : includedSlots.count,
                                         maxWorks: format.maxWorks, add: addWorks)
                }
            }
        }
        .sheet(item: $editing) { slot in
            LibraryNavigationStack {
                RepoPickEntryEditor(slot: slot, following: followingWorks(after: slot),
                                    timelineDateSource: format == .listeningTimeline ? display.timelineDateSource : nil,
                                    reviewLines: display.reviewLines(for: format)) { updated in
                    if let index = slots.firstIndex(where: { $0.id == updated.id }) { slots[index] = updated }
                }
            }
        }
        .navigationDestination(isPresented: $previewing) { preview }
        .navigationDestination(isPresented: $showingDisplaySettings) { displaySettings }
        .onChange(of: previewing) { _, shown in
            if !shown {
                previewTask?.cancel()
                previewPage = nil
            }
        }
        .onDisappear {
            if !previewing { previewTask?.cancel() }
        }
        .overlay {
            if preparingPreview { ProgressView("正在生成预览…").padding(adaptive.visual(16)).background(.regularMaterial, in: .rect(cornerRadius: adaptive.visual(12))) }
        }
        .disabled(preparingPreview)
        .alert("Repo 海报", isPresented: statusBinding(inPreview: false)) {
            Button("好") { status = nil }
        } message: { Text(status ?? "") }
    }

    private var selection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                Text("选择\(entryName)")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                addWorksButton(isPeople ? "选择人物" : "导入或选择作品")
                    .padding(.top, adaptive.visual(4))
                displaySettingsButton
                Text(format == .reviewCollection ? "每页可放 2、4、6 或 8 部作品。" : "每次制作一页，最多 \(format.maxWorks) \(countUnit)。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, repoPickListInset)
            .padding(.vertical, adaptive.visual(16))
        }
    }

    private var receiptEditor: some View {
        VStack(spacing: 0) {
            VStack(spacing: adaptive.visual(12)) {
                addWorksButton(slots.isEmpty ? "导入或选择作品" : "更换作品")
                displaySettingsButton
            }
            .padding(.horizontal, repoPickListInset)
            .padding(.vertical, adaptive.visual(12))
            Form {
                if let slot = slots.first {
                    Section {
                        RepoPickWorkRow(work: slot.work)
                    } header: {
                        repoSectionTitle("作品")
                    }
                    Section {
                        TextField("作品名", text: $slots[0].editableWorkTitle, axis: .vertical)
                            .lineLimit(1...4)
                    } header: {
                        repoSectionTitle("作品名")
                    }
                    receiptInfoSection("上侧信息填写", fields: $upperReceiptFields,
                                       destination: $lowerReceiptFields, moveLabel: "移到下侧",
                                       moveIcon: "arrow.down")
                    receiptInfoSection("下侧信息填写", fields: $lowerReceiptFields,
                                       destination: $upperReceiptFields, moveLabel: "移到上侧",
                                       moveIcon: "arrow.up")

                    Section {
                        TextField("想写的话（选填）", text: $slots[0].review, axis: .vertical)
                            .lineLimit(4...10)
                    } header: {
                        repoSectionTitle("感想")
                    } footer: {
                        Text("小票最多显示 \(display.receiptReviewLines) 行。")
                    }
                }
            }
            .environment(\.editMode, $receiptEditMode)
            .listSectionSpacing(repoPickSectionSpacing)
            .contentMargins(.top, 12, for: .scrollContent)
            .contentMargins(.horizontal, repoPickListInset, for: .scrollContent)
        }
    }

    private func receiptInfoSection(_ title: String, fields: Binding<[WorkInfoRow]>,
                                    destination: Binding<[WorkInfoRow]>,
                                    moveLabel: String, moveIcon: String) -> some View {
        Section {
            ForEach(fields) { $field in
                HStack(spacing: adaptive.visual(8)) {
                    VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                        TextField("项目名称", text: $field.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.palette.secondaryText)
                        TextField("内容（选填）", text: $field.value, axis: .vertical)
                            .lineLimit(1...5)
                            .accessibilityLabel(field.name.isEmpty ? "内容" : field.name)
                    }
                    if receiptEditMode.isEditing {
                        Button {
                            guard let index = fields.wrappedValue.firstIndex(where: { $0.id == field.id }) else { return }
                            let movedField = fields.wrappedValue.remove(at: index)
                            destination.wrappedValue.append(movedField)
                        } label: {
                            Image(systemName: moveIcon)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel(moveLabel)
                    }
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
                .deleteDisabled(!receiptEditMode.isEditing)
                .moveDisabled(!receiptEditMode.isEditing)
            }
            .onDelete { fields.wrappedValue.remove(atOffsets: $0) }
            .onMove { fields.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
        } header: {
            HStack {
                repoSectionTitle(title)
                Spacer()
                if !fields.wrappedValue.isEmpty || receiptEditMode.isEditing {
                    Button(receiptEditMode.isEditing ? "完成" : "编辑") {
                        receiptEditMode = receiptEditMode.isEditing ? .inactive : .active
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .listRowInsets(repoPickHeaderInsets)
        } footer: {
            repoActionButton("添加项目", icon: "plus") {
                fields.wrappedValue.append(WorkInfoRow(name: "", value: ""))
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            VStack(spacing: adaptive.visual(12)) {
                displaySettingsButton
                addWorksButton("继续添加\(entryName)")
                if needsPairedWorks {
                    Text("当前放入 \(includedSlots.count) 部。请加选或取消勾选一部，再预览。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

            }
            .padding(.horizontal, repoPickListInset)
            .padding(.vertical, adaptive.visual(12))

            Form {
                if listEditMode.isEditing {
                    Section {
                        workRows(slots)
                    } header: {
                        workListHeader("海报顺序")
                    }
                } else {
                    let unwritten = slots.filter { !$0.hasWrittenContent }
                    workSection("未填写", entries: unwritten, showsEdit: true)
                    workSection("已填写", entries: slots.filter(\.hasWrittenContent), showsEdit: unwritten.isEmpty)
                }
            }
            .listSectionSpacing(repoPickSectionSpacing)
            .contentMargins(.top, 12, for: .scrollContent)
            .contentMargins(.horizontal, repoPickListInset, for: .scrollContent)
            .environment(\.editMode, $listEditMode)
        }
    }

    private func addWorksButton(_ title: String) -> some View {
        repoActionButton(title, icon: "plus") { adding = true }
    }

    private var displaySettingsButton: some View {
        repoActionButton("统一设置", icon: "gearshape") {
            titleDraft = title
            signatureDraft = signature
            displayDraft = display
            showingDisplaySettings = true
        }
    }

    private func repoActionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(theme.palette.accent)
                .padding(.horizontal, adaptive.visual(12))
                .padding(.vertical, adaptive.visual(10))
                .frame(maxWidth: .infinity)
                .background(theme.palette.accent.opacity(0.16), in: .rect(cornerRadius: adaptive.visual(12)))
                .contentShape(.rect(cornerRadius: adaptive.visual(12)))
        }
        .buttonStyle(.plain)
    }

    private var displaySettings: some View {
        Form {
            Section {
                posterHeaderField(isReceipt ? "小票标题（可留白）" : "标题（选填）",
                                  text: $titleDraft, limit: RepoPickLimit.title)
                posterHeaderField("填表人（选填）", text: $signatureDraft, limit: RepoPickLimit.signature)
            } header: {
                repoSectionTitle(isReceipt ? "小票标题" : "海报标题")
            }
            if isReceipt {
                Section {
                    Picker("小票颜色", selection: $displayDraft.receiptColor) {
                        ForEach(RepoReceiptColor.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    repoSectionTitle("小票颜色")
                }
            }
            if format == .listeningTimeline {
                Section {
                    Picker("日期来源", selection: $displayDraft.timelineDateSource) {
                        ForEach(RepoTimelineDateSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("字号", selection: $displayDraft.timelineTextSize) {
                        ForEach(RepoTimelineTextSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    repoSectionTitle("时间线")
                } footer: {
                    if displayDraft.timelineDateSource == .custom {
                        Text("确认后，点开每部作品即可选择日期。")
                    }
                }
            }
            Section {
                if isPeople {
                    Toggle("人物名", isOn: $displayDraft.title)
                    Toggle("CV", isOn: $displayDraft.cv)
                    Toggle("社团", isOn: $displayDraft.circle)
                } else {
                    RepoPickDisplayFields(display: $displayDraft, limitsToTwo: format == .reviewCollection)
                }
            } header: {
                repoSectionTitle("档案信息")
            } footer: {
                if format == .reviewCollection {
                    Text("编号、CV、社团最多选两项。作品名单独设置，显示在感想上方。")
                }
            }
            Section {
                Toggle(isPeople ? "显示简介" : "显示感想", isOn: $displayDraft.showsReviews)
                if displayDraft.showsReviews && isReceipt {
                    Picker("小票感想行数", selection: $displayDraft.receiptReviewLines) {
                        Text("3 行").tag(3)
                        Text("6 行").tag(6)
                    }
                    .pickerStyle(.segmented)
                } else if displayDraft.showsReviews && (format == .grid || isPeople) {
                    Picker(isPeople ? "简介行数" : "感想行数", selection: $displayDraft.gridReviewLines) {
                        Text("6 行").tag(6)
                        Text("12 行").tag(12)
                    }
                    .pickerStyle(.segmented)
                } else if displayDraft.showsReviews {
                    Text(displayDraft.reviewLines(for: format).map { "每部作品的感想最多显示 \($0) 行。" }
                         ?? "感想行数随作品名和资料行的显示情况调整。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                repoSectionTitle(isPeople ? "简介" : "感想")
            }
            Section {
                Picker("封面", selection: $displayDraft.cover) {
                    let covers: [RepoPickDisplay.Cover] = isReceipt ? [.original, .blurred, .hidden] : [.original, .blurred]
                    ForEach(covers, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                repoSectionTitle("封面")
            } footer: {
                if !isReceipt { Text("可在各自\(entryName)里单独设置封面。单独设置优先。") }
            }
        }
        .scrollContentBackground(.hidden)
        .background { HomeAtmosphere() }
        .safeAreaPadding(.bottom, bottomClearance)
        .listSectionSpacing(repoPickSectionSpacing)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.horizontal, repoPickListInset, for: .scrollContent)
        .styledNavigationTitle("统一设置")
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("确认") {
                    title = titleDraft
                    signature = signatureDraft
                    display = displayDraft
                    showingDisplaySettings = false
                }
                .disabled(titleDraft.count > RepoPickLimit.title || signatureDraft.count > RepoPickLimit.signature)
            }
        }
    }

    private func posterHeaderField(_ prompt: String, text: Binding<String>, limit: Int) -> some View {
        let count = text.wrappedValue.count
        return HStack(alignment: .firstTextBaseline, spacing: adaptive.visual(12)) {
            TextField(prompt, text: text)
            Text("\(count)/\(limit) 字")
                .font(.caption.monospacedDigit())
                .foregroundStyle(count > limit ? Color.red : Color.secondary)
                .fixedSize()
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
    }

    private func repoSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.semibold))
            .foregroundStyle(theme.palette.secondaryText)
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(repoPickHeaderInsets)
    }

    private func workListHeader(_ title: String) -> some View {
        HStack {
            repoSectionTitle(title)
            Spacer()
            if !slots.isEmpty || listEditMode.isEditing {
                Button {
                    listEditMode = listEditMode.isEditing ? .inactive : .active
                } label: {
                    Image(systemName: listEditMode.isEditing ? "checkmark" : "pencil")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(listEditMode.isEditing ? "完成编辑" : "编辑\(entryName)列表")
            }
        }
        .listRowInsets(repoPickHeaderInsets)
    }

    @ViewBuilder
    private func workSection(_ title: String, entries: [RepoPickSlot], showsEdit: Bool) -> some View {
        if !entries.isEmpty {
            Section {
                workRows(entries)
            } header: {
                let heading = "\(title) · \(entries.count) \(countUnit)"
                if showsEdit {
                    workListHeader(heading)
                } else {
                    repoSectionTitle(heading)
                }
            }
        }
    }

    private func workRows(_ entries: [RepoPickSlot]) -> some View {
        ForEach(entries) { slot in
            HStack(spacing: adaptive.visual(8)) {
                if !listEditMode.isEditing {
                    Button {
                        if let index = slots.firstIndex(where: { $0.id == slot.id }) {
                            slots[index].isIncluded.toggle()
                        }
                    } label: {
                        Image(systemName: slot.isIncluded ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .frame(minWidth: 28, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(!slot.isIncluded && includedSlots.count >= format.maxWorks)
                    .accessibilityLabel(slot.isIncluded ? "已放入海报" : "未放入海报")
                    .accessibilityAddTraits(slot.isIncluded ? .isSelected : [])
                    .accessibilityHint(slot.isIncluded ? "从海报移出，保留草稿" : "放入海报")
                }
                Button {
                    if !listEditMode.isEditing { editing = slot }
                } label: {
                    HStack(spacing: adaptive.visual(8)) {
                        RepoPickWorkRow(work: slot.work, title: slot.posterTitle, subtitle: format == .listeningTimeline
                            ? slot.timelineDay(using: display.timelineDateSource) ?? display.timelineDateSource.missingLabel
                            : (slot.heading.isEmpty ? nil : slot.heading))
                        if !listEditMode.isEditing {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.borderless)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            .moveDisabled(!listEditMode.isEditing)
        }
        .onDelete { offsets in
            let removedIDs = Set(offsets.map { entries[$0].id })
            slots.removeAll { removedIDs.contains($0.id) }
        }
        .onMove { slots.move(fromOffsets: $0, toOffset: $1) }
    }

    private var preview: some View {
        VStack(spacing: 0) {
            if let page = previewPage {
                ScrollView {
                    if isReceipt, let image = UIImage(data: page.png) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: RepoPickPoster.width)
                            .padding(adaptive.visual(12))
                    } else {
                        Color.clear
                            .aspectRatio(page.size.width / page.size.height, contentMode: .fit)
                            .overlay(alignment: .topLeading) {
                                GeometryReader { proxy in
                                    page.poster
                                        .environment(\.dynamicTypeSize, .medium)
                                        .frame(width: RepoPickPoster.width)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .scaleEffect(proxy.size.width / RepoPickPoster.width, anchor: .topLeading)
                                }
                            }
                            .frame(maxWidth: RepoPickPoster.width)
                            .padding(adaptive.visual(12))
                    }
                }
                .accessibilityLabel("海报预览")
            }
        }
        .background { HomeAtmosphere() }
        .styledNavigationTitle("海报预览")
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(saving ? "保存中…" : "存到相册") { showingExportOptions = true }
                    .disabled(saving || preparingPreview)
                    .popover(isPresented: $showingExportOptions, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                        let modes = RepoPickExportMode.allCases.filter { isReceipt || $0 != .transparent }
                        CompactOptionPopover(rowCount: modes.count, dividerCount: isReceipt ? 1 : 0) {
                            ForEach(modes, id: \.self) { mode in
                                if mode == .transparent { CompactOptionDivider() }
                                CompactOptionRow(title: mode.rawValue, selected: false) {
                                    pendingExport = mode
                                    showingExportOptions = false
                                }
                            }
                        }
                        .onDisappear {
                            guard let mode = pendingExport else { return }
                            pendingExport = nil
                            export(mode)
                        }
                    }
            }
        }
        .safeAreaPadding(.bottom, bottomClearance)
        .overlay {
            if preparingPreview { ProgressView().padding(adaptive.visual(16)).background(.regularMaterial, in: .rect(cornerRadius: adaptive.visual(12))) }
        }
        .alert("Repo 海报", isPresented: statusBinding(inPreview: true)) {
            Button("好") { status = nil }
        } message: { Text(status ?? "") }
    }

    private func statusBinding(inPreview: Bool) -> Binding<Bool> {
        Binding(get: { previewing == inPreview && status != nil }, set: { if !$0 { status = nil } })
    }

    private func followingWorks(after slot: RepoPickSlot) -> [RepoPickSlot] {
        let writingOrder = slots.filter { !$0.hasWrittenContent } + slots.filter(\.hasWrittenContent)
        guard let index = writingOrder.firstIndex(where: { $0.id == slot.id }) else { return [] }
        return Array(writingOrder.dropFirst(index + 1))
    }

    private func addWorks(_ additions: [RepoPickSlot]) {
        if isReceipt, let entry = additions.first {
            if slots.first?.id != entry.id {
                slots = [entry]
                let purchase = entry.work.purchaseFields
                upperReceiptFields = [
                    WorkInfoRow(name: "购入日期", value: purchase["购入日期"] ?? entry.work.purchaseDay ?? ""),
                    WorkInfoRow(name: "发售日期", value: entry.work.releaseDay ?? ""),
                    WorkInfoRow(name: "折扣", value: purchase["折扣"] ?? "")
                ]
                lowerReceiptFields = [
                    WorkInfoRow(name: "购入价", value: purchase["购入价"] ?? "")
                ]
                receiptEditMode = .inactive
            }
            adding = false
            composing = true
            return
        }
        var positions = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($0.element.id, $0.offset) })
        var includedCount = includedSlots.count
        for entry in additions {
            if let index = positions[entry.id] {
                if slots[index].review.isEmpty { slots[index].review = entry.review }
            } else if includedCount < format.maxWorks {
                positions[entry.id] = slots.count
                var draft = entry
                if format == .listeningTimeline,
                   let id = UUID(uuidString: entry.id),
                   let work = timelineWork(id: id) {
                    let history = WorkListeningStore.history(work)
                    let recordedDay = history.lastListened.map { ListeningHistory.key($0) }
                    let listeningDays = history.days.lazy
                        .filter { $0.value.isFinite && $0.value > 0 }.map(\.key)
                    draft.lastListeningDay = [recordedDay, listeningDays.max()].compactMap { $0 }.max()
                    draft.firstListeningOrImportDay = [recordedDay, listeningDays.min()].compactMap { $0 }.min()
                        ?? ListeningHistory.key(work.importedAt)
                }
                slots.append(draft)
                includedCount += 1
            }
        }
        adding = false
        composing = true
    }

    private func timelineWork(id: UUID) -> Work? {
        var request = FetchDescriptor<Work>(predicate: #Predicate {
            $0.id == id && !$0.isHidden && $0.trashedAt == nil
        })
        request.fetchLimit = 1
        return (try? modelContext.fetch(request))?.first
    }

    private func makePreview() {
        guard canPreview else { return }
        receiptEditMode = .inactive
        listEditMode = .inactive
        preparingPreview = true
        let content = includedSlots
        let defaults = display
        let exportTitle = title
        let exportSignature = signature
        let upperFields = upperReceiptFields
        let lowerFields = lowerReceiptFields
        let receiptDate = ListeningHistory.key(Date())
        let exportTheme = theme
        previewTask = Task {
            defer { preparingPreview = false }
            var entries: [RepoPickSlot] = []
            for var entry in content {
                guard !Task.isCancelled else { return }
                if entry.work.cover == nil, let url = entry.work.coverURL,
                   let request = await ArtworkLoadInput(url: url, pixels: 384, crop: entry.work.portraitCrop).request(),
                   let thumbnail = await ArtworkThumbnailCache.load(request) {
                    entry.work.cover = thumbnail.image
                }
                if entry.work.cover == nil, let person = entry.work.person {
                    let asset = entry.work.builtinPortrait ?? PickSilhouette.short.rawValue
                    if let image = UIImage(named: asset)?.cgImage {
                        let crop = ArtworkCrop(turns: 0, zoom: 1, horizontal: 0.5, vertical: 0,
                                               layout: .square, adjustment: person.builtinAdjustment)
                        entry.work.cover = crop.render(image) ?? image
                    }
                }
                entries.append(entry)
            }
            guard !Task.isCancelled else { return }
            let poster = RepoPickPoster(title: exportTitle, signature: exportSignature,
                slots: entries, display: defaults, format: format,
                upperReceiptFields: upperFields, lowerReceiptFields: lowerFields, receiptDate: receiptDate)
            guard let page = render(poster, theme: exportTheme) else {
                status = "无法生成海报，请重试。"
                return
            }
            previewPage = page
            previewing = true
        }
    }

    private func render(_ poster: RepoPickPoster, theme: AppTheme, transparent: Bool = false) -> PreviewPage? {
        let renderer = ImageRenderer(content: poster
            .environment(\.repoPickExporting, true)
            .environment(\.repoReceiptTransparent, transparent)
            .environment(\.appTheme, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.dynamicTypeSize, .medium)
            .frame(width: transparent ? RepoPickPoster.receiptWidth : RepoPickPoster.width)
            .fixedSize(horizontal: false, vertical: true))
        renderer.scale = transparent ? 2 : 3
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        return PreviewPage(poster: poster, size: image.size, png: png, theme: theme)
    }

    private func export(_ mode: RepoPickExportMode) {
        guard !saving, let page = previewPage else { return }
        let transparent = mode == .transparent
        saving = true
        Task {
            defer { saving = false }
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                status = "请在系统设置中允许 CherryBox 添加照片。"
                return
            }
            let images = mode.themes.compactMap { variant -> Data? in
                if variant == page.theme && !transparent { return page.png }
                return render(page.poster, theme: variant, transparent: transparent)?.png
            }
            guard images.count == mode.themes.count else {
                status = "无法生成所选主题的海报，请重试。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for png in images {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
                    }
                }
                status = "已保存 \(images.count) 张海报到相册。"
            } catch {
                status = "保存失败，请重试。"
            }
        }
    }
}

private struct RepoPickEntryEditor: View {
    @Environment(\.appLayout) private var adaptive
    @State var slot: RepoPickSlot
    let following: [RepoPickSlot]
    let timelineDateSource: RepoTimelineDateSource?
    let reviewLines: Int?
    let save: (RepoPickSlot) -> Void
    @State private var nextIndex = 0
    @State private var editingCustomDate = false
    @State private var dateDraft = Date()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if slot.work.person == nil {
                Section("作品名") {
                    TextField("作品名", text: $slot.editableWorkTitle, axis: .vertical)
                        .lineLimit(1...4)
                }
            }
            Section {
                RepoPickWorkRow(work: slot.work)
                VStack(spacing: adaptive.visual(4)) {
                    TextField("这个格子的题头（选填）", text: $slot.heading)
                    RepoPickLimit.counter(slot.heading, limit: RepoPickLimit.heading)
                }
            }
            if let timelineDateSource {
                Section("时间线日期") {
                    if timelineDateSource == .custom {
                        Button {
                            dateDraft = slot.customDate
                                ?? slot.lastListeningDay.flatMap { ListeningHistory.date($0) }
                                ?? Date()
                            editingCustomDate = true
                        } label: {
                            LabeledContent("选择日期", value:
                                slot.timelineDay(using: .custom) ?? timelineDateSource.missingLabel)
                        }
                        if slot.customDate != nil {
                            Button("清除日期") { slot.customDate = nil }
                        }
                    } else {
                        LabeledContent(timelineDateSource.rawValue, value:
                            slot.timelineDay(using: timelineDateSource) ?? timelineDateSource.missingLabel)
                    }
                }
            }
            Section {
                TextField(slot.work.person == nil ? "想写的话（选填）" : "人物简介（选填）",
                          text: $slot.review, axis: .vertical)
                    .lineLimit(5...12)
                if let person = slot.work.person, !person.introduction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   slot.review != person.introduction {
                    Button("引用档案简介", systemImage: "quote.opening") {
                        slot.review = person.introduction
                    }
                }
            } header: {
                Text(slot.work.person == nil ? "感想" : "简介")
            } footer: {
                Text(reviewLines.map { "草稿保留全文，海报最多显示 \($0) 行。" }
                     ?? "草稿保留全文，海报按卡片剩余空间显示感想。")
            }
            Section("封面") {
                Picker("模糊设置", selection: $slot.coverOverride) {
                    Text("跟随统一设置").tag(nil as RepoPickDisplay.Cover?)
                    Text("原图").tag(Optional(RepoPickDisplay.Cover.original))
                    Text("模糊").tag(Optional(RepoPickDisplay.Cover.blurred))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { HomeAtmosphere() }
        .listSectionSpacing(repoPickSectionSpacing)
        .contentMargins(.top, 12, for: .scrollContent)
        .styledNavigationTitle(slot.work.person == nil ? "编辑作品" : "编辑人物")
        .sheet(isPresented: $editingCustomDate) {
            LibraryNavigationStack {
                DatePicker("日期", selection: $dateDraft, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .styledNavigationTitle("自定义日期")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { editingCustomDate = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("确认") {
                                slot.customDate = dateDraft
                                editingCustomDate = false
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: { dismiss() }) { PageActionSymbol(symbol: "xmark") }
                    .accessibilityLabel("取消")
            }
            ToolbarItemGroup(placement: .confirmationAction) {
                if following.indices.contains(nextIndex) {
                    Button(slot.work.person == nil ? "下一部" : "下一位") {
                        save(slot)
                        slot = following[nextIndex]
                        nextIndex += 1
                    }
                    .disabled(!slot.headingFits)
                }
                Button {
                    save(slot)
                    dismiss()
                } label: {
                    PageActionSymbol(symbol: "checkmark")
                }
                .accessibilityLabel("完成")
                .disabled(!slot.headingFits)
            }
        }
    }
}

private struct RepoPickPeoplePicker: View {
    @Environment(\.appLayout) private var adaptive
    let people: [PickEntry]
    let loading: Bool
    let existing: Set<String>
    let capacity: Int
    let add: ([RepoPickSlot]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: [RepoPickSlot] = []
    @State private var quotesIntroductions = true

    private var matches: [PickEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return people.filter { person in
            query.isEmpty || [person.name, person.leadingActors.joined(separator: "、"), person.circle]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let matches = self.matches
        List {
            Section { Toggle("引用人物简介", isOn: $quotesIntroductions) }
            if loading && people.isEmpty {
                ProgressView("读取人物档案…")
            } else if matches.isEmpty {
                Text(search.isEmpty ? "暂无人物档案" : "没有匹配的人物")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(matches) { person in
                    let alreadyAdded = existing.contains(person.id)
                    let checked = selected.contains { $0.id == person.id }
                    let source = RepoPickSource(id: person.id, title: person.name, code: "",
                                                cv: person.leadingActors.joined(separator: "、"), circle: person.circle,
                                                coverURL: person.photoURL ?? (person.silhouette == nil ? person.cover : nil),
                                                person: person)
                    Button {
                        if checked { selected.removeAll { $0.id == person.id } }
                        else { selected.append(RepoPickSlot(work: source)) }
                    } label: {
                        HStack(spacing: adaptive.visual(8)) {
                            RepoPickWorkRow(work: source)
                            Image(systemName: checked || alreadyAdded ? "checkmark.circle.fill" : "circle")
                                .accessibilityHidden(true)
                        }
                    }
                    .disabled(alreadyAdded || (!checked && selected.count >= capacity))
                    .accessibilityAddTraits(checked || alreadyAdded ? .isSelected : [])
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { HomeAtmosphere() }
        .listSectionSpacing(repoPickSectionSpacing)
        .searchable(text: $search, prompt: "搜索人物、CV 或社团")
        .styledNavigationTitle("选择人物")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("添加（\(selected.count)）") {
                    add(selected.map { slot in
                        var draft = slot
                        if quotesIntroductions { draft.review = slot.work.person?.introduction ?? "" }
                        return draft
                    })
                }
                .disabled(selected.isEmpty)
            }
        }
    }
}

private struct RepoPickSourcePicker: View {
    @Environment(\.appLayout) private var adaptive
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil }, sort: \Work.importedAt, order: .reverse)
    private var works: [Work]
    let existing: Set<String>
    let includedCount: Int
    let maxWorks: Int
    let add: ([RepoPickSlot]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchaseUnit) private var purchaseUnit
    @Environment(\.appTheme) private var theme
    @Query(sort: \WorkList.position) private var folders: [WorkList]

    private enum Source: String, CaseIterable {
        case code = "RJ／BJ 码"
        case archive = "档案"
        case folder = "收藏夹"
    }

    private struct ArchiveEntry: Identifiable {
        let work: RepoPickSource
        let searchText: String
        var id: String { work.id }
    }

    private struct FolderChoice: Identifiable {
        let id: UUID
        let name: String
        let slots: [RepoPickSlot]
    }

    @State private var source = Source.archive
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var folderQuery = ""
    @State private var folderWorkQuery = ""
    @State private var codeInput = ""
    @State private var codeResults: [RepoPickSource] = []
    @State private var failures: [String] = []
    @State private var workingCode: String?
    @State private var importTask: Task<Void, Never>?
    @State private var preparingSources = true
    @State private var archive: [ArchiveEntry] = []
    @State private var archiveByCode: [String: RepoPickSource] = [:]
    @State private var folderChoices: [FolderChoice] = []
    @State private var folderID: UUID?
    @State private var quotesReviews = true
    @State private var selected: [RepoPickSlot] = []

    private var openFolder: FolderChoice? {
        guard source == .folder, let folderID else { return nil }
        return folderChoices.first { $0.id == folderID }
    }

    private var workCount: Int {
        includedCount + selected.count(where: { !existing.contains($0.id) })
    }

    private var isFull: Bool { workCount >= maxWorks }

    private var pending: [RepoPickSlot] {
        selected.compactMap { entry in
            var entry = entry
            if !quotesReviews { entry.review = "" }
            return existing.contains(entry.id) && entry.review.isEmpty ? nil : entry
        }
    }

    private var archiveMatches: [ArchiveEntry] {
        let terms = LibraryWorkInfo.searchText(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return archive }
        return archive.filter { entry in terms.allSatisfy { entry.searchText.contains($0) } }
    }

    var body: some View {
        List {
            Section {
                Picker("作品来源", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled((maxWorks > 1 && !selected.isEmpty) || workingCode != nil)
                .accessibilityHint(maxWorks == 1 || selected.isEmpty ? "" : "点下一步后重新打开，即可从其他来源添加")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            switch source {
            case .code: codes
            case .archive: archiveRows
            case .folder: folderRows
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.horizontal, repoPickListInset, for: .scrollContent)
        .listSectionSpacing(adaptive.visual(HomeSectionMetrics.spacing))
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background { HomeAtmosphere() }
        .tint(theme.palette.accent)
        .styledNavigationTitle(openFolder?.name ?? "加入作品")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if openFolder != nil {
                    Button {
                        folderID = nil
                        folderWorkQuery = ""
                    } label: {
                        PageActionSymbol(symbol: "chevron.left")
                    }
                    .accessibilityLabel("返回收藏夹列表")
                } else {
                    Button(action: { dismiss() }) { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("下一步") { add(pending) }
                    .disabled(pending.isEmpty || workingCode != nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text("已选 \(workCount) / \(maxWorks) 部")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(theme.palette.primaryText)
                Spacer()
                Button("取消选择") { selected.removeAll() }
                    .buttonStyle(.bordered)
                    .disabled(selected.isEmpty || workingCode != nil)
            }
            .padding(.horizontal, repoPickListInset)
            .padding(.vertical, adaptive.visual(10))
            .background(.bar)
        }
        .onChange(of: source) { searchFocused = false }
        .onChange(of: folderID) { searchFocused = false }
        .task { await prepareSources() }
        .onDisappear { importTask?.cancel() }
    }

    @ViewBuilder
    private var archiveRows: some View {
        let matches = archiveMatches
        Section {
            searchRow("搜索标题、CV、社团或 RJ／BJ 码", text: $query)
        }
        Section {
            if preparingSources {
                ProgressView("正在读取档案…")
            } else if matches.isEmpty {
                Text("没有匹配的作品").foregroundStyle(.secondary)
            } else {
                ForEach(matches) { choice in selectionRow(choice.work) }
            }
        } header: {
            if maxWorks > 1 && !preparingSources && !matches.isEmpty {
                resultHeader(matches.map { RepoPickSlot(work: $0.work) })
            }
        }
    }

    private func searchRow(_ prompt: String, text: Binding<String>) -> some View {
        CollectionSearchField(prompt: prompt, query: text, focus: $searchFocused)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private var codes: some View {
        Group {
            Section {
                TextField("输入 RJ／BJ 码", text: $codeInput, axis: .vertical)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .lineLimit(3...7)
                    .disabled(workingCode != nil)
            } footer: {
                Text(maxWorks == 1 ? "填写一个 RJ 或 BJ 码。读取本地没有的作品时会连接 DLsite。" : "每行可填一个 RJ 或 BJ 码，也可用空格或逗号分隔。读取本地没有的作品时会连接 DLsite。")
            }
            Section {
                Button("读取作品", systemImage: "arrow.down.circle") { importCodes() }
                    .buttonStyle(.borderedProminent)
                    .disabled(preparingSources || codeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || workingCode != nil)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                if let workingCode {
                    HStack(spacing: adaptive.visual(10)) {
                        ProgressView()
                        Text("正在读取 \(workingCode)").font(.footnote).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(failures, id: \.self) { failure in
                    Text(failure).font(.footnote).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }
            if !codeResults.isEmpty {
                Section {
                    ForEach(codeResults) { selectionRow($0) }
                } header: {
                    resultHeader(codeResults.map { RepoPickSlot(work: $0) }, title: "读取结果")
                }
            }
        }
    }

    @ViewBuilder
    private var folderRows: some View {
        if preparingSources {
            Section { ProgressView("正在读取收藏夹…") }
        } else if let folder = openFolder {
            let terms = LibraryWorkInfo.searchText(folderWorkQuery).split(whereSeparator: \.isWhitespace)
            let matches = terms.isEmpty ? folder.slots : folder.slots.filter { entry in
                let text = entry.work.searchText
                return terms.allSatisfy { text.contains($0) }
            }

            Section {
                searchRow("搜索夹内作品", text: $folderWorkQuery)
            }
            Section {
                HStack {
                    selectionActionButton(quotesReviews ? "取消引用" : "引用短评") {
                        quotesReviews.toggle()
                    }
                    Spacer()
                    if maxWorks > 1 && !matches.isEmpty {
                        bulkSelectionButton(matches)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                if matches.isEmpty {
                    Text("没有匹配的作品").foregroundStyle(.secondary)
                } else {
                    ForEach(matches) { entry in
                        selectionRow(entry.work, review: entry.review)
                    }
                }
            }
        } else {
            let terms = LibraryWorkInfo.searchText(folderQuery).split(whereSeparator: \.isWhitespace)
            let matches = terms.isEmpty ? folderChoices : folderChoices.filter { folder in
                let name = LibraryWorkInfo.searchText(folder.name)
                return terms.allSatisfy { name.contains($0) }
            }

            Section {
                searchRow("搜索收藏夹名称", text: $folderQuery)
            }
            Section {
                if matches.isEmpty {
                    Text("没有匹配的收藏夹").foregroundStyle(.secondary)
                }
                ForEach(matches) { folder in
                    Button { folderID = folder.id } label: {
                        HStack {
                            Text(folder.name)
                            Spacer()
                            Text("\(folder.slots.count) 部").font(.subheadline).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func resultHeader(_ entries: [RepoPickSlot], title: String? = nil) -> some View {
        HStack {
            if let title { Text(title) }
            Spacer()
            if maxWorks > 1 { bulkSelectionButton(entries) }
        }
        .padding(.bottom, adaptive.visual(8))
    }

    private func bulkSelectionButton(_ entries: [RepoPickSlot]) -> some View {
        let resultIDs = Set(entries.map(\.id))
        let checked = Set(selected.map(\.id))
        let hasCheckedResults = !resultIDs.isDisjoint(with: checked)
        let canSelectMore = entries.contains { entry in
            guard !checked.contains(entry.id) else { return false }
            if existing.contains(entry.id) {
                return quotesReviews && !entry.review.isEmpty
            }
            return !isFull
        }
        let clearsSelection = hasCheckedResults && !canSelectMore

        return selectionActionButton(clearsSelection ? "取消全选" : "全选") {
            if clearsSelection {
                selected.removeAll { resultIDs.contains($0.id) }
            } else {
                for entry in entries { stage(entry.work, review: entry.review) }
            }
        }
        .disabled(workingCode != nil || (!canSelectMore && !clearsSelection))
    }

    private func selectionActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline)
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    private func selectionRow(_ work: RepoPickSource, review: String = "") -> some View {
        let checked = selected.contains { $0.id == work.id }
        let alreadyAdded = existing.contains(work.id)
        return Button {
            if checked { selected.removeAll { $0.id == work.id } }
            else { stage(work, review: review) }
        } label: {
            HStack(spacing: adaptive.visual(12)) {
                let subtitle = alreadyAdded && !checked ? "已加入 Repo" : nil
                if source == .code {
                    RepoPickWorkRow(work: work, subtitle: subtitle)
                } else {
                    CollectionWorkLabel(title: work.title, cover: work.coverURL, actors: subtitle ?? work.details)
                }
                CollectionSelectionMark(selected: checked || alreadyAdded)
                    .font(.title3)
                    .foregroundStyle(checked ? theme.palette.accent : theme.palette.secondaryText.opacity(0.6))
            }
        }
        .buttonStyle(.plain)
        .disabled(!checked && (alreadyAdded ? (!quotesReviews || review.isEmpty) : (isFull && maxWorks > 1)))
        .accessibilityAddTraits(checked || alreadyAdded ? .isSelected : [])
    }

    private func stage(_ work: RepoPickSource, review: String = "") {
        let alreadyAdded = existing.contains(work.id)
        guard !alreadyAdded || (quotesReviews && !review.isEmpty) else { return }
        if let index = selected.firstIndex(where: { $0.id == work.id }) {
            if selected[index].review.isEmpty { selected[index].review = review }
        } else if maxWorks == 1 {
            selected = [RepoPickSlot(work: work, review: review)]
        } else if alreadyAdded || !isFull {
            selected.append(RepoPickSlot(work: work, review: review))
        }
    }

    private func prepareSources() async {
        let visible = works
        let result = await HomeGreetingCatalog.shared.load(
            HomeGreetingCatalog.Snapshot.unique(visible), includingPeople: false, includingInformation: true
        )
        guard !Task.isCancelled else { return }
        let summaries = result.information
        var byWork: [UUID: RepoPickSource] = [:]
        var byCode: [String: RepoPickSource] = [:]
        archive = visible.map { work in
            let info = summaries[work.id]
            let code = WorkSalesIdentityStore.identity(for: work)?.code ?? ""
            let name = work.displayTitle
            var item = RepoPickSource(id: work.id.uuidString,
                                      title: name.isEmpty ? (code.isEmpty ? "未命名作品" : code) : name,
                                      code: code, cv: info?.actors ?? work.customCV ?? "", circle: info?.circle ?? "",
                                      coverURL: info?.cover)
            var archiveCalendar = Calendar(identifier: .gregorian)
            archiveCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
            item.purchaseDay = info?.purchased.map { ListeningHistory.key($0, calendar: archiveCalendar) }
            item.releaseDay = info?.released.map { ListeningHistory.key($0, calendar: archiveCalendar) }
            if maxWorks == 1 {
                item.purchaseFields["购入日期"] = info?.purchased.map { ListeningHistory.key($0) }
                item.purchaseFields["购入价"] = info?.price.map { purchaseUnit.money($0) }
                let fields = WorkSalesIdentity.archivedFields(work.overviewArchive)
                item.purchaseFields["折扣"] = fields?["折扣"] ?? fields?["购入折扣"]
            }
            byWork[work.id] = item
            if !code.isEmpty, byCode[code] == nil { byCode[code] = item }
            return ArchiveEntry(work: item, searchText: item.searchText)
        }
        archiveByCode = byCode
        folderChoices = folders.map { folder in
            var seen: Set<String> = []
            let entries = folder.visibleItems.compactMap { item -> RepoPickSlot? in
                guard let id = item.work?.id, let work = byWork[id], seen.insert(work.id).inserted else { return nil }
                return RepoPickSlot(work: work, review: item.review)
            }
            return FolderChoice(id: folder.id, name: folder.name, slots: entries)
        }
        preparingSources = false
    }

    private func importCodes() {
        let normalized = codeInput.precomposedStringWithCompatibilityMapping
        let tokens = normalized.split { $0.isWhitespace || ",，、;；".contains($0) }
        if maxWorks == 1 && tokens.count != 1 {
            failures = ["请填写一个 RJ 或 BJ 码。"]
            return
        }
        var seen: Set<String> = []
        var requested: [String] = []
        failures = []
        for token in tokens {
            guard let code = DLsiteMetadataClient.code(from: String(token)) else {
                failures.append("无法识别 \(token)")
                continue
            }
            if seen.insert(code).inserted { requested.append(code) }
        }
        failures = Array(Set(failures)).sorted()
        guard let first = requested.first else { return }
        workingCode = first
        importTask = Task {
            defer { workingCode = nil }
            let client = DLsiteMetadataClient()
            for code in requested {
                guard !Task.isCancelled else { return }
                workingCode = code
                if let match = codeResults.first(where: { $0.code == code }) {
                    stage(match)
                } else if let local = archiveByCode[code] {
                    codeResults.append(local)
                    stage(local)
                } else {
                    do {
                        let draft = try await client.fetch(code)
                        let prepared = try? await client.fetchCover(for: draft)
                        defer { WorkArtworkUpdateStore.discard(prepared) }
                        let url = prepared?.file
                        let cover = await Task.detached(priority: .utility) {
                            guard let url, let image = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                            return CGImageSourceCreateThumbnailAtIndex(image, 0, [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceThumbnailMaxPixelSize: 384
                            ] as CFDictionary)
                        }.value
                        guard !Task.isCancelled else { return }
                        let work = RepoPickSource(id: code, title: draft.title ?? code, code: code,
                                                  cv: draft.voiceActors.joined(separator: "、"), circle: draft.circle ?? "", cover: cover,
                                                  releaseDay: draft.releaseDate)
                        codeResults.append(work)
                        stage(work)
                    } catch {
                        if !Task.isCancelled { failures.append("无法读取 \(code)，可重试。") }
                    }
                }
            }
        }
    }
}

private struct RepoPickExportingKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    @Entry var repoReceiptTransparent = false

    var repoPickExporting: Bool {
        get { self[RepoPickExportingKey.self] }
        set { self[RepoPickExportingKey.self] = newValue }
    }
}

private struct RepoPickPoster: View {
    static let width: CGFloat = 426
    static let receiptWidth: CGFloat = 300
    let title: String
    let signature: String
    let slots: [RepoPickSlot]
    let display: RepoPickDisplay
    let format: RepoPickFormat

    let upperReceiptFields: [WorkInfoRow]
    let lowerReceiptFields: [WorkInfoRow]
    let receiptDate: String

    @Environment(\.appTheme) private var theme
    @Environment(\.repoPickExporting) private var exporting
    @Environment(\.repoReceiptTransparent) private var transparentReceipt

    var body: some View {
        Group {
            if format == .receipt, let slot = slots.first {
                receipt(slot)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    switch format {
                    case .reviewCollection: reviewCollection
                    case .listeningTimeline: listeningTimeline
                    case .grid, .receipt, .people: grid
                    }
                }
                .foregroundStyle(theme.palette.primaryText)
                .padding(16)
                .background { MonthlySummaryAtmosphere(exporting: exporting) }
            }
        }
    }

    private func receipt(_ slot: RepoPickSlot) -> some View {
        let review = slot.posterReview
        let showsCover = slot.cover(using: display) != .hidden
        let showsWorkTitle = display.title && hasText(slot.posterTitle)
        let upperFields = upperReceiptFields.filter { hasText($0.name) && hasText($0.value) }
        var lowerFields: [WorkInfoRow] = []
        if display.code { lowerFields.append(WorkInfoRow(name: "编号", value: slot.work.code)) }
        if display.cv { lowerFields.append(WorkInfoRow(name: "CV", value: slot.work.cv)) }
        if display.circle { lowerFields.append(WorkInfoRow(name: "社团", value: slot.work.circle)) }
        lowerFields = (lowerFields + lowerReceiptFields).filter { hasText($0.name) && hasText($0.value) }

        return VStack(alignment: .leading, spacing: 14) {
            if hasText(title) {
                Text(title)
                    .font(.system(size: 24, weight: .black, design: .monospaced))
                    .foregroundStyle(display.receiptColor.headingInk)
                    .lineLimit(1, reservesSpace: true)
                    .minimumScaleFactor(0.53)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                receiptDivider
            }
            if !upperFields.isEmpty {
                receiptInfoRows(upperFields)
                receiptDivider
            }
            if showsCover {
                ZStack {
                    Color.primary.opacity(0.08)
                    if let cover = slot.work.cover {
                        Image(decorative: cover, scale: 1)
                            .resizable().scaledToFill()
                            .frame(width: Self.receiptWidth - 44, height: 165)
                            .grayscale(1)
                            .modifier(RepoCoverFrost(enabled: slot.cover(using: display) == .blurred))
                            .overlay { receiptGrain(opacity: 0.045, areaPerGrain: 16) }
                            .clipped()
                    }
                }
                .frame(width: Self.receiptWidth - 44, height: 165)
                .clipped()
            }
            if showsWorkTitle { Text(slot.posterTitle).font(.subheadline.weight(.semibold)) }
            if showsCover || showsWorkTitle { receiptDivider }
            if !lowerFields.isEmpty {
                receiptInfoRows(lowerFields)
                receiptDivider
            }
            if display.showsReviews && hasText(review) {
                Text(review)
                    .font(.caption)
                    .lineLimit(display.receiptReviewLines, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                receiptDivider
            }
            VStack(spacing: 6) {
                decorativeBarcode
                Text(receiptDate)
                    .font(.system(.caption, design: .monospaced))
                if hasText(signature) {
                    Text("by \(signature.trimmingCharacters(in: .whitespacesAndNewlines))")
                        .font(.system(.caption2, design: .monospaced))
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)

        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 24)
        .padding(.horizontal, 22)
        .frame(width: Self.receiptWidth)
        .environment(\.colorScheme, .light)
        .foregroundStyle(Color(red: 0.22, green: 0.15, blue: 0.18))
        .overlay(alignment: .bottomTrailing) {
            Text("CherryBox")
                .font(.system(size: 7, weight: .medium, design: .monospaced))
                .tracking(0.5)
                .opacity(0.30)
                .padding(.trailing, 22)
                .padding(.bottom, 11)
                .accessibilityHidden(true)
        }
        .background {
            let paper = RepoReceiptPaper()
            paper.fill(display.receiptColor.paper)
                .overlay {
                    receiptGrain(opacity: 0.075, areaPerGrain: 8)
                    .clipShape(paper)
                    .accessibilityHidden(true)
                }
        }
        .padding(transparentReceipt ? 0 : 22)
        .frame(maxWidth: .infinity)
        .background {
            if !transparentReceipt { MonthlySummaryAtmosphere(exporting: exporting) }
        }
    }

    private func receiptGrain(opacity: Double, areaPerGrain: CGFloat) -> some View {
        Canvas { context, size in
            var state: UInt32 = 93
            for _ in 0..<Int(size.width * size.height / areaPerGrain) {
                state = state &* 1_664_525 &+ 1_013_904_223
                let x = CGFloat(state >> 8) / 16_777_216 * size.width
                state = state &* 1_664_525 &+ 1_013_904_223
                let y = CGFloat(state >> 8) / 16_777_216 * size.height
                let tone = state & 0x100 == 0 ? Color.black : Color.white
                context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)),
                             with: .color(tone.opacity(opacity)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var decorativeBarcode: some View {
        HStack(spacing: 0) {
            ForEach(0..<44) { index in
                Rectangle()
                    .frame(width: CGFloat(1 + (index * 17 % 5) % 3), height: 29)
                    .padding(.trailing, index == 43 ? 0 : CGFloat(1 + index * 11 % 3))
            }
        }
        .accessibilityHidden(true)
    }

    private var receiptDivider: some View {
        Color.clear.frame(height: 1)
            .overlay {
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }
                    .stroke(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
    }

    private func receiptInfoRows(_ fields: [WorkInfoRow]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(fields) { field in
                receiptField(field.name, field.value)
            }
        }
    }

    private func receiptField(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).fontWeight(.semibold)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private var listeningTimeline: some View {
        let source = display.timelineDateSource
        let groups = Dictionary(grouping: slots) { $0.timelineDay(using: source) ?? "" }
        return VStack(alignment: .leading, spacing: 28) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                VStack(alignment: .leading, spacing: 12) {
                    Label(day.isEmpty ? source.missingLabel : day, systemImage: "calendar")
                        .font(.system(size: display.timelineTextSize == .large ? 16 : 13, weight: .semibold))
                        .foregroundStyle(theme.palette.secondaryText)
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(groups[day, default: []]) { slot in
                            timelineRow(slot)
                        }
                    }
                    .background(alignment: .leading) {
                        Rectangle()
                            .fill(theme.palette.accent.opacity(0.24))
                            .frame(width: 1)
                            .padding(.leading, 3)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timelineRow(_ slot: RepoPickSlot) -> some View {
        let large = display.timelineTextSize == .large
        let height: CGFloat = large ? 120 : 96
        let coverWidth: CGFloat = large ? 108 : 88
        let details: [(title: String, value: String, color: Color)] = [
            ("CV", display.cv ? slot.work.cv : "", PickTagColor.rose.ink(for: theme)),
            ("编号", display.code ? slot.work.code : "", theme.palette.secondaryText),
            ("社团", display.circle ? slot.work.circle : "", PickTagColor.blue.ink(for: theme))
        ].filter { hasText($0.value) }
        let review = slot.posterReview
        let heading = [slot.heading, display.title ? slot.posterTitle : ""]
            .filter { hasText($0) }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(theme.palette.accent)
                .frame(width: 7, height: 7)
                .padding(.top, 14)
            HStack(alignment: .center, spacing: 0) {
                ZStack {
                    Rectangle().fill(theme.palette.border.opacity(0.5))
                    if let cover = slot.work.cover {
                        Image(decorative: cover, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: coverWidth, height: height)
                            .modifier(RepoCoverFrost(enabled: slot.cover(using: display) == .blurred))
                    }
                }
                .frame(width: coverWidth, height: height)
                .clipped()
                VStack(alignment: .leading, spacing: 4) {
                    if hasText(heading) {
                        Text(heading)
                            .font(.system(size: large ? 17 : 12, weight: .semibold))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    if !details.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(details.indices, id: \.self) { index in
                                let detail = details[index]
                                WorkDetailMetadataChip(title: detail.title, value: detail.value, color: detail.color,
                                                       compactFontSize: large ? 12 : 10)
                                    .layoutPriority(detail.title == "编号" ? 1 : 0)
                            }
                        }
                        .layoutPriority(1)
                    }
                    if display.showsReviews && hasText(review) {
                        Text(review)
                            .font(.system(size: large ? 15 : 11))
                            .truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: height)
            .clipShape(.rect(cornerRadius: 10))
            .background { MonthlyListeningSummary.RepoCardSurface(isReview: true) }
        }
    }

    private var reviewCollection: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: slots.count, by: 2)), id: \.self) { row in
                GridRow {
                    ForEach(slots[row..<min(row + 2, slots.count)]) { slot in
                        collectionCard(slot)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func collectionCard(_ slot: RepoPickSlot) -> some View {
        let review = slot.posterReview
        let cardWidth = (Self.width - 32 - 8) / 2
        let coverWidth: CGFloat = 66
        let padding: CGFloat = 8
        let columnSpacing: CGFloat = 8
        let textWidth = cardWidth - padding * 2 - coverWidth - columnSpacing
        return HStack(alignment: .top, spacing: columnSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(theme.palette.border.opacity(0.5))
                    if let cover = slot.work.cover {
                        Image(decorative: cover, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: coverWidth, height: coverWidth)
                            .modifier(RepoCoverFrost(enabled: slot.cover(using: display) == .blurred))
                    }
                }
                .frame(width: coverWidth, height: coverWidth)
                .clipShape(.rect(cornerRadius: 6))
                if hasText(slot.heading) {
                    Text(slot.heading)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.palette.accent)
                        .lineLimit(1)
                }
                if display.cv && hasText(slot.work.cv) {
                    metadata(slot.work.cv)
                }
                if display.code && hasText(slot.work.code) {
                    metadata(slot.work.code).monospaced()
                }
                if display.circle && hasText(slot.work.circle) {
                    metadata(slot.work.circle)
                }
            }
            .frame(width: coverWidth, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                if display.title {
                    Text(slot.posterTitle)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                }
                if display.showsReviews {
                    Text(hasText(review) ? review : " ")
                        .font(.system(size: 10))
                        .lineLimit(RepoPickDisplay.collectionReviewLines, reservesSpace: true)
                }
            }
            .frame(width: textWidth, alignment: .topLeading)
        }
        .padding(padding)
        .frame(width: cardWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background { MonthlyListeningSummary.RepoCardSurface(isReview: true) }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(stride(from: 0, to: slots.count, by: 3)), id: \.self) { row in
                let entries = slots[row..<min(row + 3, slots.count)]
                Grid(alignment: .top, horizontalSpacing: 8, verticalSpacing: 4) {
                    if entries.contains(where: { hasText($0.heading) }) {
                        GridRow {
                            ForEach(entries) { slot in
                                Group {
                                    if hasText(slot.heading) {
                                        MonthlyListeningSummary.PeriodTitlePill(
                                            title: Text(slot.heading), compact: true
                                        )
                                    } else {
                                        Color.clear
                                    }
                                }
                                .frame(width: 126, height: 27, alignment: .bottom)
                            }
                        }
                    }
                    GridRow(alignment: .top) {
                        ForEach(entries) { workCard($0) }
                    }
                    if display.showsReviews,
                       entries.contains(where: { hasText($0.posterReview) }) {
                        GridRow(alignment: .top) {
                            ForEach(entries) { reviewCard($0.posterReview) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(hasText(title) ? title.trimmingCharacters(in: .whitespacesAndNewlines) : " ")
                .font(.system(size: 29, weight: .semibold))
                .lineLimit(1, reservesSpace: true)
                .minimumScaleFactor(0.53)
            if hasText(signature) {
                Text("填表人 · \(signature.trimmingCharacters(in: .whitespacesAndNewlines))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private func workCard(_ slot: RepoPickSlot) -> some View {
        let coverMode = slot.cover(using: display)
        return VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(theme.palette.border.opacity(0.5))
                if let cover = slot.work.cover {
                    Image(decorative: cover, scale: 1)
                        .resizable().scaledToFill().frame(width: 112, height: 82)
                        .modifier(RepoCoverFrost(enabled: coverMode == .blurred))
                }
            }
            .frame(width: 112, height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            if display.title || (format != .people && display.code) || display.cv || display.circle {
                VStack(alignment: .leading, spacing: 4) {
                    if display.title {
                        Text(slot.posterTitle).font(.system(size: 10, weight: .semibold))
                            .lineLimit(2, reservesSpace: true)
                    }
                    if format != .people && display.code { metadata(slot.work.code).monospaced() }
                    if display.cv { metadata(slot.work.cv, label: "CV") }
                    if display.circle { metadata(slot.work.circle, label: "社团") }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.top, 2)
            }
        }
        .frame(width: 112, alignment: .top)
        .padding(7)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { MonthlyListeningSummary.RepoCardSurface() }
    }

    private func metadata(_ value: String?, label: String? = nil) -> some View {
        let value = value ?? ""
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if !value.isEmpty, let label {
                Text(label).fontWeight(.semibold)
            }
            Text(value.isEmpty ? " " : value)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.system(size: 9))
        .foregroundStyle(theme.palette.secondaryText)
    }

    private func reviewCard(_ review: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if hasText(review) {
                Text(review)
                    .font(.system(size: 10))
                    .lineLimit(display.gridReviewLines, reservesSpace: true)
            }
        }
        .frame(width: 112, alignment: .topLeading)
        .padding(7)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background {
            if hasText(review) {
                MonthlyListeningSummary.RepoCardSurface(isReview: true)
            }
        }
    }

    private func hasText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private struct RepoCoverFrost: ViewModifier {
    let enabled: Bool
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .blur(radius: enabled ? ArtworkPrivacy.backgroundBlurRadius : 0)
            .overlay {
                if enabled { theme.palette.surface.opacity(0.28) }
            }
            .clipped()
    }
}

private struct RepoReceiptPaper: Shape {
    func path(in rect: CGRect) -> Path {
        let teeth = max(1, Int(rect.width / 8))
        let step = rect.width / CGFloat(teeth)
        let depth: CGFloat = 4
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            for tooth in 0..<teeth {
                let x = rect.minX + CGFloat(tooth) * step
                path.addLine(to: CGPoint(x: x + step / 2, y: rect.minY + depth))
                path.addLine(to: CGPoint(x: x + step, y: rect.minY))
            }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            for tooth in (0..<teeth).reversed() {
                let x = rect.minX + CGFloat(tooth) * step
                path.addLine(to: CGPoint(x: x + step / 2, y: rect.maxY - depth))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            path.closeSubpath()
        }
    }
}
