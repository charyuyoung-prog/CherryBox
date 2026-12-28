import SwiftUI

/// 打开时直接预览人物原图；只有实际修改并保存时才生成问候图片副本。
struct HomeGreetingImageEditor: View {
    let people: [PickEntry]
    let works: [Work]
    private let styleID: String?
    private let layout: HomeGreetingPreferences.Layout
    @State private var personID: String
    @State private var position: HomeGreetingPreferences.Position
    @State private var message: String
    @State private var countUpMessage: String
    @State private var countDownMessage: String
    @State private var contentMode: HomeGreetingPreferences.ContentMode
    @State private var counterDate: Date
    @State private var fontSize: Double
    @State private var adaptiveDialogueSize: Bool
    @State private var alignment: HomeGreetingPreferences.TextAlignment
    @State private var image: HomeGreetingImage?
    @State private var defaultAdjustment: ArtworkAdjustment?
    @State private var adjustedDefault = false
    @State private var choosingPerson = false
    @State private var choosingWorkImage = false
    @State private var busy = false
    @State private var error: String?
    @State private var imageEditing = HomeGreetingImageEditing()
    @State private var created = Set<String>()
    @State private var confirmedFilename: String?
    @State private var active = true
    @FocusState private var editingMessage: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    let onSave: (HomeGreetingPreferences.Entry, HomeGreetingPreferences.Layout) -> Void

    init(person: PickEntry?, entry: HomeGreetingPreferences.Entry, layout: HomeGreetingPreferences.Layout,
         works: [Work], people: [PickEntry] = [],
         onSave: @escaping (HomeGreetingPreferences.Entry, HomeGreetingPreferences.Layout) -> Void) {
        self.people = people.isEmpty ? person.map { [$0] } ?? [] : people
        self.works = works; self.layout = layout; self.onSave = onSave; styleID = entry.styleID ?? entry.id
        _personID = State(initialValue: person?.id ?? entry.personID)
        _position = State(initialValue: entry.resolvedPosition)
        _contentMode = State(initialValue: entry.contentMode)
        _counterDate = State(initialValue: entry.counter?.date ?? .now)
        _message = State(initialValue: entry.contentMode == .dialogue ? entry.message : "")
        _countUpMessage = State(initialValue: entry.contentMode == .countUp ? entry.message : HomeGreetingPreferences.ContentMode.countUp.defaultMessage)
        _countDownMessage = State(initialValue: entry.contentMode == .countDown ? entry.message : HomeGreetingPreferences.ContentMode.countDown.defaultMessage)
        _fontSize = State(initialValue: entry.resolvedFontSize)
        _alignment = State(initialValue: entry.resolvedAlignment)
        _adaptiveDialogueSize = State(initialValue: entry.resizesDialogue)
        _image = State(initialValue: entry.image)
        _defaultAdjustment = State(initialValue: person?.photo?.adjustment ?? person?.builtinAdjustment)
    }
    private var person: PickEntry? { people.first { $0.id == personID } }
    private var workTitles: [UUID: String] { Dictionary(uniqueKeysWithValues: works.map { ($0.id, $0.displayTitle) }) }
    private var activeMessage: Binding<String> {
        switch contentMode {
        case .dialogue: $message
        case .countUp: $countUpMessage
        case .countDown: $countDownMessage
        }
    }
    private var counter: HomeGreetingPreferences.DayCounter? {
        contentMode == .dialogue ? nil : .init(mode: contentMode, date: counterDate)
    }
    private func sizeLabel(_ value: Double) -> String {
        if contentMode == .dialogue { return "\(Int(value.rounded()))pt" }
        return "\(Int((value / HomeGreetingPreferences.defaultFontSize * 100).rounded()))%"
    }
    private var hasValidContent: Bool {
        counter == nil || activeMessage.wrappedValue.contains(HomeGreetingPreferences.DayCounter.placeholder)
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        preview.padding(metrics.visual(8)).background {
                            RoundedRectangle(cornerRadius: 12).fill(.ultraThinMaterial).opacity(0.08)
                            RoundedRectangle(cornerRadius: 12).fill(theme.palette.accent.opacity(0.045))
                        }
                        HStack(spacing: 8) {
                            Button { editingMessage = false; choosingPerson = true } label: {
                                HStack(spacing: 4) {
                                    Text(person?.name ?? "人物选择").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.accessibilityLabel("更换人物")
                            Button { editingMessage = false; choosingWorkImage = true } label: {
                                HStack(spacing: 4) {
                                    Text("作品图片").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.disabled(person == nil)
                            Button {
                                if let image { self.image = HomeGreetingImage(filename: image.filename) }
                                else { defaultAdjustment = person?.photo?.adjustment ?? person?.builtinAdjustment; adjustedDefault = false }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("重置调整").lineLimit(1).minimumScaleFactor(0.8)
                                }.frame(maxWidth: .infinity)
                            }.disabled(image == nil && !adjustedDefault)
                        }.buttonStyle(DetailCategoryActionStyle(height: 40)).disabled(busy)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("内容类型")
                        SettingsSegmentedControl(selection: $contentMode, values: HomeGreetingPreferences.ContentMode.allCases,
                            title: { $0.title }, accessibilityTitle: { $0.title }, label: "内容类型", fontSize: 14)
                            .frame(maxWidth: .infinity)
                    }
                    if contentMode != .dialogue {
                        DatePicker(contentMode == .countUp ? "起始日期" : "目标日期",
                                   selection: $counterDate, displayedComponents: .date)
                            .environment(\.calendar, HomeGreetingPreferences.DayCounter.calendar)
                            .environment(\.locale, Locale(identifier: "zh_CN"))
                            .appFormFont(.body).frame(minHeight: 52)
                            .padding(.horizontal, 20).homeGlass(radius: 12, showsFlowers: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("\(contentMode == .dialogue ? "台词" : "计时文案") · \(activeMessage.wrappedValue.count)/50")
                        TextField(contentMode == .dialogue ? "问候语或台词" : "自定义计时文案", text: activeMessage, axis: .vertical)
                            .focused($editingMessage).textFieldStyle(.plain).lineLimit(1...3)
                            .appFormFont(.body).padding(.horizontal, 20).padding(.vertical, 16)
                            .frame(minHeight: 52, alignment: .leading)
                            .background {
                                if theme == .day { RoundedRectangle(cornerRadius: 12).fill(.white) }
                                else { HomeSettingsCardSurface(radius: 12) }
                            }
                            .onChange(of: activeMessage.wrappedValue) { _, value in
                                activeMessage.wrappedValue = String(value.prefix(HomeGreetingPreferences.messageLimit))
                            }
                        if contentMode != .dialogue {
                            Text("保留 {天数}，系统每天自动更新数字。")
                                .appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("样式")
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Text(contentMode == .dialogue ? "字号" : "整体缩放")
                                Spacer(minLength: 0)
                                InlineProgressSlider(value: Binding(get: { fontSize - 12 }, set: { fontSize = min(28, max(12, ($0 + 12).rounded())) }),
                                    upperBound: 16, color: UIColor(theme.palette.accent),
                                    onEditingChanged: { if $0 { editingMessage = false } }, onEditingCancelled: {}, valueLabel: { sizeLabel($0 + 12) })
                                    .frame(maxWidth: 240).frame(height: 32)
                                    .accessibilityLabel(contentMode == .dialogue ? "台词字号" : "整体缩放")
                                    .accessibilityValue(sizeLabel(fontSize))
                            }.appFormFont(.body).frame(minHeight: 52)
                            Divider()
                            HStack(spacing: 12) {
                                Text("水平位置")
                                Spacer(minLength: 0)
                                SettingsSegmentedControl(
                                    selection: Binding(get: { position.horizontal }, set: {
                                        position = .init(horizontal: $0, vertical: position.vertical)
                                    }), values: HomeGreetingPreferences.Position.Horizontal.allCases,
                                    title: { $0.rawValue }, accessibilityTitle: { $0.rawValue },
                                    label: contentMode == .dialogue ? "台词水平位置" : "计时水平位置", fontSize: 14
                                )
                                .frame(maxWidth: 240)
                            }.frame(minHeight: 52)
                            Divider()
                            HStack(spacing: 12) {
                                Text("垂直位置")
                                Spacer(minLength: 0)
                                SettingsSegmentedControl(
                                    selection: Binding(get: { position.vertical }, set: {
                                        position = .init(horizontal: position.horizontal, vertical: $0)
                                    }), values: HomeGreetingPreferences.Position.Vertical.allCases,
                                    title: { $0.rawValue }, accessibilityTitle: { $0.rawValue },
                                    label: contentMode == .dialogue ? "台词垂直位置" : "计时垂直位置", fontSize: 14
                                )
                                .frame(maxWidth: 240)
                            }.frame(minHeight: 52)
                            Divider()
                            HStack(spacing: 12) {
                                Text("对齐")
                                Spacer(minLength: 0)
                                SettingsSegmentedControl(selection: $alignment, values: HomeGreetingPreferences.TextAlignment.allCases,
                                    title: { contentMode != .dialogue && $0 == .justified ? "横向排列" : $0.title },
                                    accessibilityTitle: { contentMode != .dialogue && $0 == .justified ? "横向排列" : $0.title },
                                    label: contentMode == .dialogue ? "台词对齐" : "计时对齐", fontSize: 14,
                                    symbol: { contentMode != .dialogue && $0 == .justified ? "rectangle.split.3x1" : $0.symbol })
                                    .frame(maxWidth: 240)
                            }.frame(minHeight: 52)
                            if contentMode == .dialogue {
                                Divider()
                                Toggle("对话框自适应大小", isOn: $adaptiveDialogueSize)
                                    .frame(minHeight: 52)
                            }
                        }.appFormFont(.body).padding(.horizontal, 20).homeGlass(radius: 12, showsFlowers: false)
                    }
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                }.padding(metrics.pageInset).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent).buttonStyle(.plain)
            .styledNavigationTitle("编辑问候")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { PageActionSymbol(symbol: "checkmark", nightColor: .primary).frame(width: 44, height: 44) }
                        .accessibilityLabel("保存").disabled(busy || person == nil || !hasValidContent)
                }
            }
            .sheet(isPresented: $choosingPerson) {
                HomeGreetingPersonPicker(people: people, workTitles: workTitles, selection: $personID)
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
            .onChange(of: personID) {
                image = nil; defaultAdjustment = person?.photo?.adjustment ?? person?.builtinAdjustment; adjustedDefault = false
            }
            .sheet(isPresented: $choosingWorkImage) {
                GreetingWorkImages(works: works.filter { person?.workIDs.contains($0.id) == true }) { url in
                    Task {
                        busy = true
                        defer { busy = false }
                        do {
                            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
                            image = try await store(data)
                            adjustedDefault = false
                        } catch { self.error = "未能读取作品图片，请选择其他图片。" }
                    }
                }
            }
            .onAppear {
                active = true
                if imageEditing.isClosed { imageEditing = HomeGreetingImageEditing() }
                if let image { imageEditing.protect(image.filename) }
            }
            .onDisappear {
                active = false
                imageEditing.close()
                for filename in created where filename != confirmedFilename {
                    if let url = try? HomeGreetingImage(filename: filename).url() { try? FileManager.default.removeItem(at: url) }
                }
            }
            .alert("未能保存图片", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    @ViewBuilder private var preview: some View {
        if let person {
            HomeGreetingCard(person: person, message: activeMessage.wrappedValue.isEmpty ? "在这里预览你的台词" : activeMessage.wrappedValue,
                layout: layout, image: image, fontSize: fontSize, position: position, messageAlignment: alignment, adaptiveDialogueSize: adaptiveDialogueSize, editsImage: true,
                editingAdjustment: Binding(get: { image?.adjustment }, set: { image?.adjustment = $0 }),
                defaultEditingAdjustment: Binding(get: { defaultAdjustment }, set: { defaultAdjustment = $0; adjustedDefault = true }), showsBorder: false, cornerRadius: 6, counter: counter)
                .disabled(busy)
        } else {
            Text("选择人物后预览问候").appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                .frame(maxWidth: .infinity).frame(height: metrics.visual(218)).homeGlass(radius: metrics.visual(12), showsFlowers: false)
        }
    }
    private func caption(_ title: String) -> some View {
        Text(title).appFormFont(.note).foregroundStyle(theme.palette.secondaryText).frame(minHeight: 16)
    }
    private func store(_ data: Data) async throws -> HomeGreetingImage {
        let editing = imageEditing
        let result = try await Task.detached(priority: .userInitiated) { try HomeGreetingImage.store(data, editing: editing) }.value
        guard active && !Task.isCancelled else {
            if let url = try? result.url() { try? FileManager.default.removeItem(at: url) }
            throw CancellationError()
        }
        created.insert(result.filename)
        return result
    }
    private func save() async {
        guard let person, !busy, hasValidContent else { return }
        busy = true
        defer { busy = false }
        do {
            if image == nil && adjustedDefault {
                let sourceURL = person.photoURL ?? (person.silhouette == nil ? person.cover : nil)
                let asset = person.silhouette ?? PickSilhouette.short.rawValue
                let data = try await Task.detached(priority: .userInitiated) {
                    if let sourceURL { return try Data(contentsOf: sourceURL) }
                    guard let data = UIImage(named: asset)?.pngData() else { throw CocoaError(.fileReadCorruptFile) }
                    return data
                }.value
                var stored = try await store(data); stored.adjustment = defaultAdjustment; image = stored
            }
            guard active else { return }
            confirmedFilename = image?.filename
            onSave(.init(personID: person.id, message: activeMessage.wrappedValue, image: image, fontSize: fontSize, styleID: styleID, position: position, alignment: alignment,
                         adaptiveDialogueSize: adaptiveDialogueSize, counter: counter), layout)
            dismiss()
        } catch { self.error = "未能保存图片调整，请重试。" }
    }
}

private struct GreetingWorkImages: View {
    let works: [Work]
    let select: (URL) -> Void
    @State private var images: [HomeGreetingWorkImage] = []
    @State private var loading = true
    var body: some View {
        Group {
            if loading { ProgressView("正在查找作品图片") }
            else { HomeGreetingWorkImagePicker(images: images, select: select) }
        }.task {
            let folders = works.map { ($0.displayTitle, $0.mediaDirectory) }
            let result = await Task.detached(priority: .userInitiated) { HomeGreetingWorkImage.collect(folders) }.value
            guard !Task.isCancelled else { return }
            images = result; loading = false
        }
    }
}
