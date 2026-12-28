import SwiftUI
import SwiftData
import CoreImage
import UIKit

extension PickedCategory {

    var title: String {
        switch self {
        case .love: "爱听"
        case .later: "待听"
        case .skip: "跳过"
        }
    }

    var icon: String {
        switch self {
        case .love: "heart"
        case .later: "clock"
        case .skip: "arrow.up"
        }
    }

    var direction: String {
        switch self {
        case .love: "右滑"
        case .later: "左滑"
        case .skip: "上滑"
        }
    }

    static func swipe(_ offset: CGSize, minimum: CGFloat) -> Self? {
        let x = offset.width, y = offset.height
        if abs(x) >= minimum, abs(x) > abs(y) * 1.15 { return x > 0 ? .love : .later }
        if y <= -minimum, -y > abs(x) * 1.15 { return .skip }
        return nil
    }
}

// 固定散列保证同一随机种子跨启动也保留原顺序。
func boxPickRank(_ id: String, seed: UInt64) -> UInt64 {
    var hash = seed ^ 0xcbf29ce484222325
    for byte in id.utf8 {
        hash = (hash ^ UInt64(byte)) &* 0x100000001b3
    }
    hash ^= hash >> 30
    hash = hash &* 0xbf58476d1ce4e5b9
    hash ^= hash >> 27
    hash = hash &* 0x94d049bb133111eb
    return hash ^ (hash >> 31)
}

struct BoxPickCategoryButton: View {
    let category: PickedCategory?
    let changeCategory: (PickedCategory?) -> Void
    @State private var showingCategories = false

    var body: some View {
        Button { showingCategories = true } label: {
            RosterToolIcon(symbol: "tag")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更换分类")
        .popover(isPresented: $showingCategories.transaction(playerPopupTransaction)) {
            CompactOptionPopover(rowCount: PickedCategory.allCases.count + 1) {
                ForEach(PickedCategory.allCases, id: \.self) { choice in
                    CompactOptionRow(title: choice.title, symbol: choice.icon, selected: category == choice) {
                        select(choice)
                    }
                }
                CompactOptionRow(title: "取消", symbol: "xmark") {
                    select(nil)
                }
                .disabled(category == nil)
                .accessibilityLabel("取消分类")
            }
        }
    }

    private func select(_ choice: PickedCategory?) {
        showingCategories = false
        changeCategory(choice)
    }
}

struct BoxPickToolIcon: View {
    let symbol: String
    var outlined = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        RosterToolIcon(symbol: symbol, active: outlined, subdued: outlined,
                       symbolColor: theme == .day ? .white : (outlined ? theme.palette.secondaryText : nil),
                       outlineColor: outlined && theme == .day ? DaytimePlayerColors.toolOutline : nil)
    }
}

enum PickedFilter: String, CaseIterable {
    case all = "全部", love = "爱听", later = "待听", skip = "跳过", unheard = "未听"

    var category: PickedCategory? {
        switch self {
        case .love: .love
        case .later: .later
        case .skip: .skip
        case .all, .unheard: nil
        }
    }

    func includes(category: PickedCategory?, unheard: @autoclosure () -> Bool) -> Bool {
        switch self {
        case .all: true
        case .love: category == .love
        case .later: category == .later
        case .skip: category == .skip
        case .unheard: unheard()
        }
    }
}

private struct PickedArtworkInput: Equatable {
    let id: UUID
    let folder: String
    let archive: Data?
    let revision: UInt64

    init(_ work: Work) {
        id = work.id
        folder = work.mediaDirectory
        archive = work.overviewArchive
        revision = MediaContentChanges.shared.version(for: id).presentation
    }
}

private struct PickedArtwork {
    let input: PickedArtworkInput
    let overview: WorkOverview
    let thumbnail: DecodedArtworkThumbnail?
    let tint: Color?
    let frostedCover: DecodedArtworkThumbnail?

    static func load(_ input: PickedArtworkInput, staged: Bool, publish: (Self) -> Void) async {
        let overview = await Task.detached(priority: .userInitiated) {
            (try? WorkPresentation.overview(relativePath: input.folder, archivedData: input.archive))
                ?? WorkMetadataArchive.read(input.archive)?.applying(to: WorkOverview())
                ?? WorkOverview()
        }.value
        guard !Task.isCancelled else { return }

        let request = overview.cover.flatMap { ArtworkThumbnailRequest(url: $0, maximumPixels: 768) }
        let cached = request.flatMap { ArtworkThumbnailCache.displayed($0) }
        guard let request else {
            publish(Self(input: input, overview: overview, thumbnail: nil, tint: nil, frostedCover: nil))
            return
        }
        if staged {
            publish(Self(input: input, overview: overview, thumbnail: cached, tint: nil, frostedCover: nil))
        }

        let decoded = await ArtworkThumbnailCache.load(request)
        guard !Task.isCancelled else { return }
        guard let thumbnail = decoded else {
            if !staged { publish(Self(input: input, overview: overview, thumbnail: nil, tint: nil, frostedCover: nil)) }
            return
        }
        if staged && thumbnail !== cached {
            publish(Self(input: input, overview: overview, thumbnail: thumbnail, tint: nil, frostedCover: nil))
        }

        // Dinder 的待换卡已经在牌组中预备，封面与磨砂底板一次发布。
        let glass = await BoxPickArtworkGlass.make(from: thumbnail)
        guard !Task.isCancelled else { return }
        publish(Self(input: input, overview: overview, thumbnail: thumbnail, tint: glass.tint, frostedCover: glass.cover))
    }
}

struct BoxPickArtworkGlass {
    let tint: Color?
    let cover: DecodedArtworkThumbnail?

    static func load(_ url: URL) async -> Self? {
        guard let request = ArtworkThumbnailRequest(url: url, maximumPixels: 768),
              let thumbnail = await ArtworkThumbnailCache.load(request),
              !Task.isCancelled else { return nil }
        return await make(from: thumbnail)
    }

    static func make(from thumbnail: DecodedArtworkThumbnail?) async -> Self {
        let effects = await Task.detached(priority: .utility) { glassEffects(thumbnail) }.value
        let tint = effects.tint.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
        return Self(tint: tint, cover: effects.frosted)
    }

    static func tint(from thumbnail: DecodedArtworkThumbnail) async -> Color? {
        let sample = await Task.detached(priority: .utility) {
            let original = CIImage(cgImage: thumbnail.image)
            return averageTint(samplingImage(original))
        }.value
        return sample.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
    }

    static func spatialColors(_ url: URL) async -> [Color] {
        guard let glass = await load(url), let cover = glass.cover, !Task.isCancelled else { return [] }
        let samples = await Task.detached(priority: .utility) { spatialSamples(cover) }.value
        return samples.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
    }

    nonisolated private static func spatialSamples(_ cover: DecodedArtworkThumbnail) -> [(Double, Double, Double)] {
        let image = CIImage(cgImage: cover.image)
        let bounds = image.extent
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let positions = [0.10, 0.50, 0.90]
        let side = min(bounds.width, bounds.height) * 0.16
        let pigment = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: frostedSaturation])
        return positions.reversed().flatMap { y in
            positions.map { x in
                let region = CGRect(x: bounds.minX + bounds.width * x - side / 2,
                                    y: bounds.minY + bounds.height * y - side / 2,
                                    width: side, height: side)
                let average = pigment.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: region)])
                var pixel = [UInt8](repeating: 0, count: 4)
                colorContext.render(average, toBitmap: &pixel, rowBytes: 4,
                                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: space)
                return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
            }
        }
    }

    nonisolated static let frostedSaturation = 1.55

    nonisolated private static let colorContext = CIContext()

    nonisolated private static func glassEffects(_ thumbnail: DecodedArtworkThumbnail?)
        -> (tint: (Double, Double, Double)?, frosted: DecodedArtworkThumbnail?) {
        guard let thumbnail else { return (nil, nil) }
        let image = samplingImage(CIImage(cgImage: thumbnail.image))
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: 8).cropped(to: image.extent)
        let frosted = colorContext.createCGImage(blurred, from: image.extent).map(DecodedArtworkThumbnail.init)
        return (averageTint(image), frosted)
    }

    nonisolated private static func samplingImage(_ image: CIImage) -> CIImage {
        let scale = 80 / max(image.extent.width, image.extent.height)
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    nonisolated private static func averageTint(_ image: CIImage) -> (Double, Double, Double)? {
        let output = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let pigment = output.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.65])
        colorContext.render(pigment, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: space)
        guard pixel[3] > 0 else { return nil }
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }
}

struct BoxPickFrostedCover: View {
    let cover: DecodedArtworkThumbnail
    let width: CGFloat
    let height: CGFloat
    let lightWash: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        let scrim: Color = lightWash ? theme.palette.surface : .black
        Image(uiImage: UIImage(cgImage: cover.image))
            .resizable()
            .frame(width: width, height: height)
            .saturation(BoxPickArtworkGlass.frostedSaturation)
            .artworkPrivacy()
            .opacity(0.95)
            .overlay {
                LinearGradient(stops: [
                    .init(color: scrim.opacity(lightWash ? 0.35 : 0.22), location: 0),
                    .init(color: scrim.opacity(lightWash ? 0.53 : 0.47), location: 0.44),
                    .init(color: scrim.opacity(lightWash ? 0.72 : 0.69), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
    }
}

struct BoxPickInformationOverlay<Item: Equatable, Information: View>: ViewModifier {
    @Environment(\.appLayout) private var adaptive
    @Binding var item: Item?
    @ViewBuilder let information: (Item, @escaping () -> Void) -> Information
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(item != nil)
            .overlay {
                if let item {
                    GeometryReader { geometry in
                        ZStack {
                            Color.black.opacity(0.32)
                                .ignoresSafeArea()
                                .onTapGesture { self.item = nil }
                                .accessibilityHidden(true)
                            information(item) { self.item = nil }
                                .frame(width: min(520, max(0, geometry.size.width - adaptive.visual(32))),
                                       height: min(680, geometry.size.height * 0.82))
                                .background { AppAtmosphere() }
                                .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(26)))
                                .overlay { RoundedRectangle(cornerRadius: adaptive.visual(26)).strokeBorder(theme.palette.border.opacity(0.55)) }
                                .accessibilityAddTraits(.isModal)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: item)
    }
}

struct BoxPickedForYouView: View {
    @Environment(\.boxPageSelection) private var boxPageSelection
    @Binding var filter: PickedFilter
    let classification: PickListeningClassification
    let works: [Work]
    let heardWorkIDs: Set<UUID>?
    let classificationReady: Bool
    let saveCategory: (PickedCategory?, Work) throws -> () throws -> Void
    private var categories: [UUID: PickedCategory] { classification.works }
    @AppStorage("pick.stories.shuffleSeed") private var shuffleSeed = 0
    @State private var selectedID: UUID?
    @State private var classifying = false
    @State private var informationWorkID: UUID?
    @ScaledMetric(relativeTo: .subheadline) private var synopsisLineHeight = 18.0

    var body: some View {
        let matching = works.filter {
            filter.includes(category: categories[$0.id], unheard: heardWorkIDs?.contains($0.id) == false)
        }
        let shown = matching.sorted {
            boxPickRank($0.id.uuidString, seed: UInt64(shuffleSeed)) < boxPickRank($1.id.uuidString, seed: UInt64(shuffleSeed))
        }
        BoxPickCarousel(items: shown, selectedID: $selectedID, filterID: filter.rawValue, shuffleSeed: UInt64(shuffleSeed),
                        extraCardHeight: synopsisLineHeight + 2) {
            header(shown: shown)
        } filters: {
            BoxPickFilters(selection: $filter)
                .onChange(of: filter) { selectedID = nil }
        } empty: {
            if filter == .unheard && heardWorkIDs == nil {
                ProgressView("正在读取收听记录…")
            } else {
                ContentUnavailableView(filter == .all ? "还没有故事" : "没有符合筛选的故事",
                                       systemImage: "rectangle.on.rectangle")
            }
        } card: { work, width, height in
            PickedStoryCard(work: work, width: width, height: height, compact: false, visibleCategory: categories[work.id],
                            openInformation: { informationWorkID = work.id },
                            saveCategory: classificationReady ? { category in
                                try saveCategory(category, work)
                            } : nil)
        }
        .onAppear { if shuffleSeed == 0 { shuffleSeed = Int.random(in: 1 ... Int.max) } }
        .modifier(BoxPickInformationOverlay(item: $informationWorkID) { workID, close in
            WorkInformationSheet(workID: workID, showsUnifiedBackground: true, onClose: close)
        })
        .modifier(BoxPickDinderOverlay(isPresented: $classifying) { close in
            PickedClassificationView(classification: classification, saveCategory: saveCategory, close: close)
        })
    }

    @ViewBuilder private func header(shown: [Work]) -> some View {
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
                .disabled(!classificationReady)
                .accessibilityLabel("打开 Dinder")
            }
        }
    }
}

private struct PickedClassificationView: View {
    let classification: PickListeningClassification
    let saveCategory: (PickedCategory?, Work) throws -> () throws -> Void
    private var categories: [UUID: PickedCategory] { classification.works }
    let close: () -> Void
    @Query(filter: #Predicate<Work> { !$0.isHidden && $0.trashedAt == nil },
           sort: \Work.importedAt, order: .reverse)
    private var works: [Work]
    var body: some View {
        BoxPickClassificationDeck(items: works, unit: "部",
                                  effectiveCategory: { categories[$0.id] }, save: { try saveCategory($0, $1) }, close: close, waitsForArtwork: true) { work, width, height, dragCategory, setReady in
            PickedStoryCard(work: work, width: width, height: height, compact: true,
                            visibleCategory: categories[work.id], dragCategory: dragCategory,
                            artworkReady: setReady)
        }
    }

}

extension EnvironmentValues {
    @Entry var boxPickViewportInsets = EdgeInsets()
}

struct BoxPickDinderVisible: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct BoxPickDinderOverlay<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder let panel: (@escaping () -> Void) -> Panel
    @Environment(\.boxPickViewportInsets) private var insets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ZStack {
            content
                .opacity(isPresented ? 0 : 1)
                .allowsHitTesting(!isPresented)
                .accessibilityHidden(isPresented)
            if isPresented {
                PlayerBackdrop(style: .normal)
                    .transition(.opacity)
                    .zIndex(1)
                panel { isPresented = false }
                    .padding(insets)
                    .padding(EdgeInsets(top: -insets.top, leading: -insets.leading,
                                        bottom: -insets.bottom, trailing: -insets.trailing))
                    .contentShape(Rectangle())
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { isPresented = false }
                    .transition(reduceMotion ? .opacity : .offset(y: 28).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: isPresented)
        .preference(key: BoxPickDinderVisible.self, value: isPresented)
    }
}

struct BoxPickClassificationDeck<Item: Identifiable, Card: View>: View {
    @Environment(\.appLayout) private var adaptive
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [Item]
    let unit: String
    let effectiveCategory: (Item) -> PickedCategory?
    let save: (PickedCategory, Item) throws -> () throws -> Void
    let close: () -> Void
    var waitsForArtwork = false
    @ViewBuilder let card: (Item, CGFloat, CGFloat, PickedCategory?, @escaping (Bool) -> Void) -> Card

    @GestureState private var drag: CGSize = .zero
    @State private var departing: Item?
    @State private var exitOffset: CGSize = .zero
    @State private var promotion: CGFloat = 0
    @State private var exitCategory: PickedCategory?
    @State private var lastClassified: (item: Item, undo: () throws -> Void)?
    @State private var review: (ids: Set<Item.ID>, title: String)?
    @State private var reviewed: Set<Item.ID> = []
    @State private var readyCards: Set<Item.ID> = []

    private var pending: [Item] {
        items.filter { item in
            !reviewed.contains(item.id) &&
                (review?.ids.contains(item.id) ?? (effectiveCategory(item) == nil))
        }
    }
    @State private var error: String?

    var body: some View {
        let pending = pending
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                HStack {
                    Button(action: close) {
                        BoxPickToolIcon(symbol: "chevron.left")
                    }
                    .accessibilityLabel("完成并退出")
                    classificationProgress(remaining: pending.count)
                    Button {
                        guard let lastClassified else { return }
                        do {
                            try lastClassified.undo()
                            reviewed.remove(lastClassified.item.id)
                            self.lastClassified = nil
                        } catch { self.error = error.localizedDescription }
                    } label: {
                        BoxPickToolIcon(symbol: "arrow.uturn.backward")
                    }
                    .accessibilityLabel("撤销")
                    .disabled(departing != nil || lastClassified == nil)
                }
                .buttonStyle(.plain)

                if let work = departing ?? pending.first {
                    GeometryReader { stage in
                        deck(work, pending: pending, size: stage.size)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    HStack(spacing: adaptive.visual(8)) {
                        classificationButton(.later, work: work, size: geometry.size)
                        classificationButton(.skip, work: work, size: geometry.size)
                        classificationButton(.love, work: work, size: geometry.size)
                    }
                    .disabled(departing != nil || !isReady(work))
                } else {
                    completionActions
                }

            }
            .padding(.horizontal, adaptive.visual(20))
            .padding(.top, adaptive.visual(10))
            .padding(.bottom, adaptive.visual(18))
            .frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .foregroundStyle(classificationInk)
        .alert("分类未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func classificationProgress(remaining: Int) -> some View {
        let completed = reviewed.count
        let total = completed + remaining
        let fraction = total == 0 ? 1 : CGFloat(completed) / CGFloat(total)

        return Text("\(review?.title ?? "待分类") \(remaining) \(unit)")
            .font(.subheadline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(classificationInk)
            .padding(.horizontal, adaptive.visual(14))
            .padding(.vertical, adaptive.visual(7))
            .frame(maxWidth: .infinity)
            .background {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(theme == .day ? 0.18 : 0.10))
                        Rectangle()
                            .fill(theme.palette.accent.opacity(theme == .day ? 0.32 : 0.38))
                            .frame(width: geometry.size.width * fraction)
                    }
                    .clipShape(Capsule())
                }
            }
            .accessibilityValue("已完成 \(completed)，共 \(total) \(unit)")
    }

    private var classificationInk: Color {
        theme == .day ? DaytimePlayerColors.primary : theme.palette.primaryText
    }

    private func deck(_ work: Item, pending: [Item], size: CGSize) -> some View {
        let standbyCount = 2
        // 保留前卡尺寸，将叠卡的整体高度居中。
        // 仅压缩短屏的装饰留白，叠卡向上的偏移量仍由实际卡宽决定。
        let reserve = min(adaptive.visual(160), max(adaptive.visual(72), size.height * 0.32))
        let height = max(1, size.height - reserve)
        let width = min(size.width * 0.88, max(1, height / 1.55))
        let cardCenter = size.height / 2 + width * 0.145 / 2 - adaptive.visual(12)
        let next = isReady(work) ? Array(pending.lazy.filter { $0.id != work.id }.prefix(standbyCount)) : []
        let cards = [work] + next
        let movement = departing == nil ? drag : exitOffset
        return ZStack {
            if !isReady(work) {
                ProgressView()
                    .accessibilityLabel("正在准备卡片")
                    .zIndex(Double(standbyCount + 2))
            }
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, item in
                let isFront = index == 0
                let isLast = index == standbyCount
                let depth = isFront ? 0 : CGFloat(index) - promotion
                let rearOffset = width * (0.09 * min(depth, 1) + 0.055 * max(0, depth - 1))
                let offset = isFront ? movement : CGSize(width: 0, height: -rearOffset)
                card(item, width, height,
                     isFront ? (exitCategory ?? PickedCategory.swipe(drag, minimum: 10)) : nil) { ready in
                    if isLast && !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.24)) {
                            if ready { readyCards.insert(item.id) }
                            else { readyCards.remove(item.id) }
                        }
                    } else {
                        if ready { readyCards.insert(item.id) }
                        else { readyCards.remove(item.id) }
                    }
                }
                    .overlay {
                        RoundedRectangle(cornerRadius: adaptive.visual(26))
                            .fill(theme.palette.accent.opacity(min(0.32, 0.15 * Double(depth))))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .scaleEffect(1 - depth * 0.125, anchor: .top)
                    .opacity(isReady(item) ? 1 - Double(depth) * 0.10 : 0)
                    .allowsHitTesting(isFront && departing == nil && isReady(item))
                    .transition(isLast && !reduceMotion ? .opacity.animation(.easeInOut(duration: 0.24)) : .identity)
                    .offset(x: offset.width, y: offset.height)
                    .zIndex(Double(standbyCount + 1 - index))
                    .accessibilityHidden(!isFront || !isReady(item))
                    .onDisappear { readyCards.remove(item.id) }
            }
        }
            .frame(width: size.width, height: height)
            .position(x: size.width / 2, y: cardCenter)
            .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($drag) { value, state, _ in
                    if departing == nil, isReady(work) { state = value.translation }
                }
                .onEnded { value in
                    let projected = value.predictedEndTranslation
                    guard let category = PickedCategory.swipe(value.translation, minimum: 68)
                        ?? (max(abs(value.translation.width), abs(value.translation.height)) >= 28
                            ? PickedCategory.swipe(projected, minimum: 115) : nil) else { return }
                    classify(work, as: category, size: size, from: value.translation)
                })
            .animation(reduceMotion || drag != .zero ? nil : .easeOut(duration: 0.18), value: drag)
    }

    private func isReady(_ item: Item) -> Bool {
        !waitsForArtwork || readyCards.contains(item.id)
    }

    private func classificationButton(_ category: PickedCategory, work: Item, size: CGSize) -> some View {
        let active = (exitCategory ?? PickedCategory.swipe(drag, minimum: 68)) == category
        return Button { classify(work, as: category, size: size) } label: {
            VStack(spacing: adaptive.visual(4)) {
                Label(category.title, systemImage: category.icon)
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(active ? theme.palette.surface : classificationInk)
                Text(category.direction)
                    .font(.caption2)
                    .foregroundStyle(active ? theme.palette.surface : DaytimePlayerColors.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: max(AppLayout.interactionHeight, adaptive.visual(48)))
            .background {
                if active {
                    Capsule().fill(LinearGradient(
                        colors: [theme.palette.accent.opacity(theme == .day ? 0.85 : 1), theme.palette.accent],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(DetailCategorySurface())
        .accessibilityLabel(category.title)
    }

    private var completionActions: some View {
        let later = items.filter { effectiveCategory($0) == .later }
        let love = items.filter { effectiveCategory($0) == .love }
        let skipped = items.filter { effectiveCategory($0) == .skip }
        return VStack(spacing: adaptive.visual(10)) {
            reviewButton("重分跳过（\(skipped.count)）", items: skipped, title: "跳过", prominent: true)
            HStack(spacing: adaptive.visual(8)) {
                reviewButton("重分待听", items: later, title: "待听")
                reviewButton("重分爱听", items: love, title: "爱听")
                reviewButton("全部重来", items: items, title: "全部重分")
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reviewButton(_ label: String, items: [Item], title: String, prominent: Bool = false) -> some View {
        let primaryFill = theme == .day ? theme.palette.bloomLeading : theme.palette.accent
        let primaryInk = theme == .day ? theme.palette.primaryText : theme.palette.surface
        return Button { restart(with: items, title: title) } label: {
            Text(label)
                .font((prominent ? Font.headline : .subheadline).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(prominent ? primaryInk : Color.white)
                .frame(maxWidth: .infinity, minHeight: prominent ? max(AppLayout.interactionHeight, adaptive.visual(50)) : AppLayout.interactionHeight)
                .background {
                    RoundedRectangle(cornerRadius: adaptive.visual(16))
                        .fill(prominent ? primaryFill : Color.white.opacity(theme == .day ? 0.18 : 0.10))
                }
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: adaptive.visual(16))
                            .strokeBorder(.white.opacity(theme == .day ? 0.32 : 0.20), lineWidth: adaptive.stroke(1))
                    }
                }
                .opacity(items.isEmpty ? 0.62 : 1)
                .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
        }
        .buttonStyle(.plain)
        .disabled(items.isEmpty)
    }

    private func restart(with items: [Item], title: String) {
        review = (Set(items.map(\.id)), title)
        reviewed.removeAll()
        lastClassified = nil
    }

    private func classify(_ work: Item, as category: PickedCategory, size: CGSize, from translation: CGSize = .zero) {
        guard departing == nil, isReady(work), work.id == pending.first?.id else { return }
        if reduceMotion {
            if let undo = apply(category, for: work) {
                reviewed.insert(work.id)
                lastClassified = (work, undo)
            }
            return
        }
        departing = work
        exitOffset = translation
        exitCategory = category
        withAnimation(.timingCurve(0.19, 0.72, 0.32, 1, duration: 0.32)) {
            promotion = 1
            switch category {
            case .later: exitOffset = CGSize(width: -size.width * 1.25, height: translation.height)
            case .love: exitOffset = CGSize(width: size.width * 1.25, height: translation.height)
            case .skip: exitOffset = CGSize(width: translation.width, height: -size.height * 1.35)
            }
        } completion: {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if let undo = apply(category, for: work) {
                    reviewed.insert(work.id)
                    lastClassified = (work, undo)
                }
                departing = nil
                exitOffset = .zero
                exitCategory = nil
                promotion = 0
            }
        }
    }

    private func apply(_ category: PickedCategory, for item: Item) -> (() throws -> Void)? {
        do { return try save(category, item) }
        catch {
            self.error = error.localizedDescription
            return nil
        }
    }

}

private struct PickedStoryCard: View {
    @Environment(\.appLayout) private var adaptive
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 16
    let work: Work
    let width: CGFloat
    let height: CGFloat
    let compact: Bool
    var visibleCategory: PickedCategory?
    var dragCategory: PickedCategory?
    var openInformation: (() -> Void)?
    var artworkReady: ((Bool) -> Void)?
    var saveCategory: ((PickedCategory?) throws -> () throws -> Void)?

    @Environment(\.appTheme) private var theme
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @AppStorage(PlaybackStore.resumePlaybackKey) private var resumePlayback = true
    @State private var loadedArtwork: PickedArtwork?
    @State private var leadingActors: [String] = []
    @State private var loadingPlayback = false
    @State private var playRequest = 0
    @State private var playError: String?
    @State private var categoryError: String?
    @AppStorage(WorkSalesIdentityStore.titlePreferenceKey) private var showWorkCodes = false

    private var artworkData: PickedArtwork? { loadedArtwork }
    private var overview: WorkOverview? { artworkData?.overview }

    var body: some View {
        let request = PickedArtworkInput(work)
        VStack(alignment: .leading, spacing: compact ? 10 : 6) {
            artwork
            information
            synopsisPanel
            if !compact {
                cardActions
            }
        }
        .padding(adaptive.visual(12))
        .frame(width: width, height: height, alignment: .topLeading)
        .foregroundStyle(cardInk)
        .background {
            BoxPickCardBackplate(width: width, height: height, compact: compact,
                                 tintColor: artworkData?.tint, frostedCover: artworkData?.frostedCover)
        }
        .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(26)))
        .onChange(of: loadedArtwork?.input == request, initial: true) { _, ready in
            artworkReady?(ready)
        }
        .task(id: HomeGreetingCatalog.Snapshot(work)) {
            let result = await HomeGreetingCatalog.shared.load([.init(work)], includingPeople: false, includingInformation: true)
            guard !Task.isCancelled else { return }
            leadingActors = result.information[work.id]?.names(for: .actors) ?? []
        }
        .task(id: request) {
            await PickedArtwork.load(request, staged: !compact) { artwork in
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { loadedArtwork = artwork }
            }
        }
        .task(id: playRequest) {
            guard loadingPlayback else { return }
            await play()
        }
        .alert("暂时无法播放", isPresented: Binding(get: { playError != nil }, set: { if !$0 { playError = nil } })) {
            Button("好", role: .cancel) { playError = nil }
        } message: {
            Text(playError ?? "")
        }
        .alert("分类未保存", isPresented: Binding(get: { categoryError != nil }, set: { if !$0 { categoryError = nil } })) {
            Button("好", role: .cancel) { categoryError = nil }
        } message: {
            Text(categoryError ?? "")
        }
    }

    private var cardInk: Color {
        theme == .day ? Color(red: 0.25, green: 0.17, blue: 0.22) : Color(red: 0.98, green: 0.94, blue: 0.93)
    }

    private func coverImage(_ thumbnail: DecodedArtworkThumbnail) -> some View {
        Image(uiImage: UIImage(cgImage: thumbnail.image)).resizable().scaledToFill()
    }

    private var artwork: some View {
        GeometryReader { geometry in
            if let thumbnail = artworkData?.thumbnail {
                coverImage(thumbnail)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            } else {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(cardInk.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.white.opacity(0.08))
        .artworkPrivacy()
        .accessibilityHidden(true)
        .frame(height: compact ? min(height, width * 1.55) * 0.45 : min(height, width * boxPickCardAspectRatio) * 0.40)
        .clipShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
        .overlay(alignment: .topLeading) {
            if let dragCategory {
                BoxPickCategoryBadge(category: dragCategory, compact: compact, ink: cardInk)
            } else if let visibleCategory {
                BoxPickCategoryBadge(category: visibleCategory, compact: compact, ink: cardInk)
            }
        }
    }

    private var information: some View {
        let details = overview ?? WorkOverview()
        let names = leadingActors
        let circles = LibraryWorkInfo.circleNames(in: details)
        return VStack(alignment: .leading, spacing: compact ? 10 : 6) {
            Text(work.presentedTitle(showCode: showWorkCodes, fallback: details.importFallbackTitle ?? "未命名故事"))
                .font(.system(size: titleSize, weight: .semibold, design: .serif))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .workNamePrivacy()
                .accessibilityAddTraits(.isHeader)
            if !names.isEmpty || !circles.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: adaptive.visual(6)) {
                        ForEach(names, id: \.self) { name in
                            WorkDetailMetadataChip(title: "CV", value: name, color: PickTagColor.rose.ink(for: theme))
                        }
                        ForEach(circles, id: \.self) { circle in
                            WorkDetailMetadataChip(title: "社团", value: circle, color: PickTagColor.blue.ink(for: theme))
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var synopsis: String {
        (work.customSynopsis ?? overview?.synopsis ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var synopsisPanel: some View {
        BoxPickIntroduction(text: synopsis.isEmpty ? (overview == nil ? "" : "暂无故事简介") : synopsis,
                            ink: cardInk)
    }

    private var cardActions: some View {
        HStack(spacing: adaptive.visual(8)) {
            playbackButton
            Button { openInformation?() } label: {
                RosterToolIcon(symbol: "book.closed")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看作品资料")
            BoxPickCategoryButton(category: visibleCategory) { choice in
                changeCategory(choice)
            }
            .disabled(saveCategory == nil)
        }
    }

    private func changeCategory(_ category: PickedCategory?) {
        do { _ = try saveCategory?(category) }
        catch { categoryError = error.localizedDescription }
    }

    private var playbackButton: some View {
        let playingThis = player.currentTrack?.workID == work.id && player.isPlaying
        return Button {
            if playingThis { player.togglePlayback() }
            else {
                loadingPlayback = true
                playRequest += 1
            }
        } label: {
            if loadingPlayback {
                ProgressView().tint(theme.palette.surface).accessibilityLabel("正在准备播放")
            } else {
                Label(playingThis ? "暂停收听" : "快速收听",
                      systemImage: playingThis ? "pause.fill" : "play.fill")
            }
        }
        .buttonStyle(DetailCategoryActionStyle(height: 44))
        .disabled(loadingPlayback)
    }

    private func play() async {
        defer { loadingPlayback = false }
        do {
            let content = try await TrackStore.loadPresentation(for: work, context: context)
            guard !Task.isCancelled else { return }
            guard let start = WorkQuickListening.start(in: content, for: work, resume: resumePlayback),
                  let record = work.tracks.first(where: { $0.id == start.track.id }) else {
                playError = "这部故事暂无可播放的音轨。"
                return
            }
            if !player.play(track: record, cover: content.overview.cover, subtitle: start.track.subtitle,
                            queue: PlaybackQueueItem.items(for: work, presentation: content)) {
                playError = player.error ?? "请稍后再试。"
            }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { playError = error.localizedDescription }
        }
    }
}

struct BoxPickIntroduction: View {
    @Environment(\.appLayout) private var adaptive
    let text: String
    let ink: Color
    @Environment(\.appTheme) private var theme

    var body: some View {
        let paragraphs = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
        BoxPickParagraphLabel(text: paragraphs, ink: ink.opacity(0.90), paragraphSpacing: adaptive.visual(8))
            .padding(adaptive.visual(8))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.white.opacity(theme == .day ? 0.18 : 0.07), in: RoundedRectangle(cornerRadius: adaptive.visual(14)))
    }
}

/// 正文两端对齐，段末自然收尾，并按卡片可用高度在末行截断。
private struct BoxPickParagraphLabel: UIViewRepresentable {
    let text: String
    let ink: Color
    let paragraphSpacing: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = true
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.lineBreakStrategy = []
        paragraph.paragraphSpacing = paragraphSpacing
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits),
            .foregroundColor: UIColor(ink),
            .paragraphStyle: paragraph
        ])
        label.accessibilityLabel = text
        label.isAccessibilityElement = !text.isEmpty
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let naturalHeight = ceil(uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        return CGSize(width: width, height: min(naturalHeight, proposal.height ?? naturalHeight))
    }
}

struct BoxPickFilters: View {
    @Binding var selection: PickedFilter
    @Environment(\.appTheme) private var theme

    var body: some View {
        ReviewSectionControls(options: PickedFilter.allCases, section: selection,
                              centered: true,
                              selectedInk: theme == .day ? DaytimePlayerColors.primary : nil,
                              unselectedInk: theme == .day ? DaytimePlayerColors.secondary : nil,
                              selectionFill: theme == .day ? Color.white.opacity(0.16) : nil,
                              underline: theme == .day ? DaytimePlayerColors.primary.opacity(0.85) : nil) { filter in
            selection = filter
        }
    }
}

private let boxPickCardAspectRatio: CGFloat = 1.62

struct BoxPickCarousel<Item: Identifiable, Header: View, Filters: View, EmptyState: View, Card: View>: View {
    @Environment(\.appLayout) private var adaptive
    let items: [Item]
    @Binding var selectedID: Item.ID?
    let filterID: String
    let shuffleSeed: UInt64
    var extraCardHeight: CGFloat = 0
    @ViewBuilder let header: () -> Header
    @ViewBuilder let filters: () -> Filters
    @ViewBuilder let empty: () -> EmptyState
    @ViewBuilder let card: (Item, CGFloat, CGFloat) -> Card
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.playbackContentClearance) private var playbackClearance

    var body: some View {
        GeometryReader { viewport in
            let width = viewport.size.width

            VStack(spacing: 0) {
                header()
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, adaptive.visual(20))

                filters()
                    .padding(.horizontal, adaptive.visual(20))
                    .padding(.top, adaptive.visual(AppLayout.browserRowSpacing))
                    .padding(.bottom, adaptive.visual(12))

                ZStack(alignment: .top) {
                    Group {
                        if items.isEmpty {
                            empty()
                                .frame(maxWidth: .infinity)
                        } else {
                            VStack(spacing: adaptive.visual(12)) {
                                GeometryReader { available in
                                    let widthOfCard = cardWidth(in: width)
                                    BoxPickCarouselTrack(items: items, selectedID: $selectedID,
                                                         width: widthOfCard,
                                                         height: min(widthOfCard * boxPickCardAspectRatio + extraCardHeight + adaptive.visual(32),
                                                                     max(0, available.size.height - adaptive.visual(6))),
                                                         inset: (width - widthOfCard) / 2, card: card)
                                        .id(shuffleSeed)
                                }
                                .frame(maxHeight: cardWidth(in: width) * boxPickCardAspectRatio + extraCardHeight + adaptive.visual(38))

                                position
                            }
                        }
                    }
                    .id(filterID)
                    .transition(reduceMotion ? .identity : .opacity)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: filterID)
            }
            .padding(.top, adaptive.visual(16))
            .padding(.bottom, playbackClearance + adaptive.visual(HomeSectionMetrics.spacing))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .foregroundStyle(theme == .day ? DaytimePlayerColors.primary : theme.palette.primaryText)
    }

    private func cardWidth(in width: CGFloat) -> CGFloat {
        min(410, width * 0.76)
    }

    private var position: some View {
        let index = items.firstIndex { $0.id == selectedID } ?? 0
        return Text("\(index + 1) / \(items.count)")
        .font(.caption)
        .foregroundStyle(theme == .day ? Color.white : theme.palette.secondaryText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(index + 1) 张，共 \(items.count) 张")
        .accessibilityAdjustableAction { direction in
            guard items.count > 1 else { return }
            switch direction {
            case .increment: selectedID = items[(index + 1) % items.count].id
            case .decrement: selectedID = items[(index + items.count - 1) % items.count].id
            @unknown default: break
            }
        }
    }
}

private struct BoxPickCarouselTrack<Item: Identifiable, Card: View>: View {
    private struct Slot: Hashable {
        let itemID: Item.ID
        let copy: Int
    }

    let items: [Item]
    @Binding var selectedID: Item.ID?
    let width: CGFloat
    let height: CGFloat
    let inset: CGFloat
    @ViewBuilder let card: (Item, CGFloat, CGFloat) -> Card
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var slot: Slot?

    private var copies: Range<Int> { items.count > 1 ? 0..<5 : 2..<3 }
    private var preferredID: Item.ID? {
        selectedID.flatMap { id in items.contains(where: { $0.id == id }) ? id : nil }
            ?? (items.isEmpty ? nil : items[items.count / 2].id)
    }

    init(items: [Item], selectedID: Binding<Item.ID?>, width: CGFloat, height: CGFloat, inset: CGFloat,
         @ViewBuilder card: @escaping (Item, CGFloat, CGFloat) -> Card) {
        self.items = items
        _selectedID = selectedID
        self.width = width
        self.height = height
        self.inset = inset
        self.card = card
        let initial = items.first { $0.id == selectedID.wrappedValue }
            ?? (items.isEmpty ? nil : items[items.count / 2])
        _slot = State(initialValue: initial.map { Slot(itemID: $0.id, copy: 2) })
    }

    @ViewBuilder var body: some View {
        if #available(iOS 18.0, *) {
            track.onScrollPhaseChange { _, phase in
                if phase == .idle { recenter() }
            }
        } else {
            track.task(id: slot) {
                guard let slot, slot.copy == 0 || slot.copy == 4 else { return }
                // iOS 17 没有滚动阶段回调，等中心位置停止变化后再归位。
                try? await Task.sleep(for: .milliseconds(420))
                if !Task.isCancelled { recenter() }
            }
        }
    }

    private var track: some View {
        let reduceMotion = reduceMotion
        let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let slots = copies.flatMap { copy in items.map { Slot(itemID: $0.id, copy: copy) } }
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .center, spacing: -14) {
                ForEach(slots, id: \.self) { position in
                    if let item = itemsByID[position.itemID] {
                        card(item, width, height)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1 : 0.89)
                                    .rotation3DEffect(.degrees(reduceMotion ? 0 : phase.value * -22),
                                                      axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                                    .opacity(phase.isIdentity ? 1 : 0.64)
                            }
                            .accessibilityHidden(position.copy != 2 && position != slot)
                            .id(position)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 6)
        }
        .contentMargins(.horizontal, inset, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $slot, anchor: .center)
        .onAppear { synchronizeItems() }
        .onChange(of: items.map(\.id)) { synchronizeItems() }
        .onChange(of: slot) { _, current in
            if let current, itemsByID[current.itemID] != nil { selectedID = current.itemID }
        }
        .onChange(of: selectedID) { _, id in
            guard let id, id != slot?.itemID, let target = items.firstIndex(where: { $0.id == id }) else { return }
            let current = slot.flatMap { slot in
                items.firstIndex(where: { $0.id == slot.itemID }).map { slot.copy * items.count + $0 }
            } ?? 2 * items.count + target
            let nearest = copies.min { abs($0 * items.count + target - current) < abs($1 * items.count + target - current) } ?? 2
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { slot = Slot(itemID: id, copy: nearest) }
        }
    }

    private func synchronizeItems() {
        guard let id = preferredID else { return }
        if slot?.itemID != id || items.count == 1 && slot?.copy != 2 {
            slot = Slot(itemID: id, copy: 2)
        }
        selectedID = id
    }

    private func recenter() {
        guard let slot, slot.copy == 0 || slot.copy == 4 else { return }
        // 保留同一张卡及两侧邻卡，只把滚动位置移回中间那组。
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.slot = Slot(itemID: slot.itemID, copy: 2) }
    }
}

struct BoxPickCardBackplate: View {
    @Environment(\.appLayout) private var adaptive
    let width: CGFloat
    let height: CGFloat
    var compact = false
    var tintColor: Color? = nil
    var frostedCover: DecodedArtworkThumbnail? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: adaptive.visual(26))
        let day = theme == .day
        let themeTint = day ? theme.palette.accent : Color(red: 0.60, green: 0.46, blue: 0.76)
        let tint = tintColor ?? themeTint
        let coverOpacity = compact ? (day ? 0.40 : 0.48) : (day ? 0.30 : 0.32)
        let middleTintOpacity = compact ? (day ? 0.34 : 0.42) : 0.24
        let endTintOpacity = compact ? (day ? 0.48 : 0.54) : 0.32
        let wash = compact
            ? [(day ? theme.palette.surface : .white).opacity(day ? 0.34 : 0.10),
               (day ? theme.palette.surface : .black).opacity(day ? 0.23 : 0.27)]
            : [(day ? theme.palette.glow : theme.palette.backgroundTop).opacity(day ? 0.52 : 0.40),
               theme.palette.backgroundBottom.opacity(day ? 0.27 : 0.59)]
        return ZStack {
            if reduceTransparency {
                shape.fill(day ? theme.palette.surface : Color(red: 0.25, green: 0.18, blue: 0.34))
            } else {
                if compact {
                    // 分类卡在拖动时持续变换位置，预生成的磨砂封面随卡移动。
                    shape.fill((day ? theme.palette.surface : Color(red: 0.20, green: 0.14, blue: 0.28))
                        .opacity(day ? 0.84 : 0.80))
                } else {
                    shape.fill(.regularMaterial)
                        .environment(\.colorScheme, day ? .light : .dark)
                        .opacity(day ? 0.63 : 0.54)
                }
                if !compact, let thumbnail = frostedCover {
                    BoxPickFrostedCover(cover: thumbnail, width: width, height: height,
                                        lightWash: day)
                } else {
                    if let thumbnail = frostedCover {
                        coverImage(thumbnail)
                            .frame(width: width, height: height)
                            .clipped()
                            .opacity(coverOpacity)
                            .artworkPrivacy()
                    }
                    shape.fill(LinearGradient(stops: [
                        .init(color: themeTint.opacity(0.12), location: 0),
                        .init(color: tint.opacity(middleTintOpacity), location: 0.50),
                        .init(color: tint.opacity(endTintOpacity), location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.fill(LinearGradient(colors: wash, startPoint: .top, endPoint: .bottom))
                }
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(day ? 0.85 : 0.60),
                                                       .white.opacity(0.15), .white.opacity(0.46)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: adaptive.stroke(0.7))
        }
        .allowsHitTesting(false)
    }

    private func coverImage(_ thumbnail: DecodedArtworkThumbnail) -> some View {
        Image(uiImage: UIImage(cgImage: thumbnail.image)).resizable().scaledToFill()
    }
}


struct BoxPickCategoryBadge: View {
    @Environment(\.appLayout) private var adaptive
    let category: PickedCategory
    let compact: Bool
    let ink: Color
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Label(category.title, systemImage: category.icon)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, adaptive.visual(8)).padding(.vertical, adaptive.visual(4))
            .foregroundStyle(ink)
            .background {
                let tint = theme == .day ? theme.palette.accent : Color(red: 0.25, green: 0.22, blue: 0.39)
                if compact {
                    Capsule().fill(reduceTransparency && theme == .day ? theme.palette.surface :
                        (theme == .day ? theme.palette.surface : tint).opacity(reduceTransparency ? 1 : 0.78))
                } else if reduceTransparency {
                    Capsule().fill(theme == .day ? theme.palette.surface : tint)
                } else {
                    let day = theme == .day
                    let glassTint = day ? theme.palette.surface : Color(red: 0.30, green: 0.25, blue: 0.44)
                    Capsule().fill(.ultraThinMaterial)
                        .environment(\.colorScheme, day ? .light : .dark)
                        .opacity(0.55)
                        .overlay {
                            Capsule().fill(glassTint.opacity(day ? 0.54 : 0.57))
                        }
                }
            }
            .overlay { Capsule().strokeBorder(.white.opacity(theme == .day ? 0.32 : 0.18), lineWidth: adaptive.stroke(0.5)) }
            .padding(adaptive.visual(8))
    }
}
