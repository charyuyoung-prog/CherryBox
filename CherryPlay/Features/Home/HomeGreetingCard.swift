import SwiftUI

/// 首页和编辑预览共用版式，照片贴齐边框，台词以轻薄玻璃承托。
struct HomeGreetingCard: View {
    let person: PickEntry
    let message: String
    let layout: HomeGreetingPreferences.Layout
    var image: HomeGreetingImage? = nil
    var fontSize = HomeGreetingPreferences.defaultFontSize
    var position: HomeGreetingPreferences.Position? = nil
    var messageAlignment = HomeGreetingPreferences.TextAlignment.left
    var adaptiveDialogueSize = false
    var editsImage = false
    var editingAdjustment: Binding<ArtworkAdjustment?>? = nil
    var defaultEditingAdjustment: Binding<ArtworkAdjustment?>? = nil
    var showsBorder = true
    var cardHeight: CGFloat = 218
    var cornerRadius: CGFloat = 12
    var counter: HomeGreetingPreferences.DayCounter? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var metrics
    @ScaledMetric(relativeTo: .body) private var dialogueScale: CGFloat = 1
    private var renderedHeight: CGFloat { metrics.visual(cardHeight) }
    private var dialoguePointSize: CGFloat {
        metrics.text(fontSize, minimum: 12, dynamicScale: dialogueScale)
    }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder private var portrait: some View {
        if let image { HomeGreetingImageView(image: image, livePreview: editsImage, editingAdjustment: editingAdjustment).accessibilityHidden(!editsImage) }
        else if editsImage, let defaultEditingAdjustment {
            ArtworkGestureEditor(url: person.photoURL ?? (person.silhouette == nil ? person.cover : nil),
                                 builtinAsset: person.photoURL == nil && (person.silhouette != nil || person.cover == nil)
                                    ? (person.silhouette ?? PickSilhouette.short.rawValue) : nil,
                                 turns: person.photo?.turns ?? 0, zoom: person.photo?.zoom ?? 1,
                                 horizontal: person.photo?.horizontal ?? 0.5, vertical: person.photo?.vertical ?? 0,
                                 adjustment: defaultEditingAdjustment)
        } else {
            PickPortrait(cover: person.cover, silhouette: person.silhouette,
                         photo: person.photo, photoURL: person.photoURL, builtinAdjustment: person.builtinAdjustment).accessibilityHidden(true)
        }
    }
    @ViewBuilder private func words(message: String, days: Int?, size: Double, panelWidth: CGFloat) -> some View {
        if let days, self.message.contains(HomeGreetingPreferences.DayCounter.placeholder) {
            HomeGreetingCounterText(template: self.message, days: days, size: size,
                                    availableWidth: max(0, panelWidth - metrics.visual(20)), alignment: messageAlignment,
                                    placementAlignment: counterPlacementAlignment,
                                    centersDigits: placement.horizontal == .center)
                .padding(.vertical, metrics.visual(10))
                .frame(width: panelWidth)
        } else {
            let text = HomeGreetingText(
                text: String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(HomeGreetingPreferences.messageLimit)),
                size: size, alignment: messageAlignment, color: UIColor(theme.palette.primaryText),
                fitsTextWidth: adaptiveDialogueSize
            )
            .fixedSize(horizontal: false, vertical: true)
            Group {
                if adaptiveDialogueSize {
                    text.padding(.horizontal, metrics.visual(12)).padding(.vertical, metrics.visual(10))
                } else {
                    text.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, metrics.visual(12)).padding(.vertical, metrics.visual(10))
                        .frame(width: max(0, panelWidth - metrics.visual(20)), alignment: .leading)
                }
            }
            .modifier(HomeGreetingWordsGlass(radius: metrics.visual(12)))
            .padding(metrics.visual(10))
        }
    }
    private var placement: HomeGreetingPreferences.Position {
        position ?? (layout == .horizontal ? .right : .bottom)
    }
    private var counterPlacementAlignment: Alignment {
        switch placement.horizontal {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }
    private var usesAdaptiveWidth: Bool { counter == nil && adaptiveDialogueSize }
    var body: some View {
        if let counter {
            TimelineView(.everyMinute) { context in
                card(message: counter.render(message, at: context.date), days: counter.dayCount(at: context.date))
            }
        } else {
            card(message: message)
        }
    }

    private func card(message: String, days: Int? = nil) -> some View {
        GeometryReader { geometry in
            let layout = HomeGreetingUnifiedLayout(position: placement, height: renderedHeight,
                                                   adaptiveWidth: usesAdaptiveWidth, fullWidth: counter != nil)
            let width = layout.panelWidth(in: geometry.size.width)
            layout {
                words(message: message, days: days, size: dialoguePointSize, panelWidth: width).hidden().accessibilityHidden(true)
                ScrollView {
                    words(message: message, days: days, size: dialoguePointSize, panelWidth: width)
                }
                .frame(width: usesAdaptiveWidth ? nil : width)
                .scrollBounceBehavior(.basedOnSize)
                .scrollClipDisabled(counter != nil)
            }
        }
        .frame(height: renderedHeight)
        .background {
            GeometryReader { geometry in
                portrait.frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: metrics.visual(cornerRadius)))
        .overlay { if showsBorder { RoundedRectangle(cornerRadius: metrics.visual(cornerRadius)).strokeBorder(.white.opacity(0.35), lineWidth: metrics.stroke(1)).allowsHitTesting(false) } }
        .accessibilityElement(children: editsImage ? .contain : .ignore).accessibilityLabel(message)
    }
}
/// 天数保留两至四位数字，文案与数字按同一比例缩放。
private struct HomeGreetingCounterText: View {
    let template: String
    let days: Int
    let size: Double
    let availableWidth: CGFloat
    let alignment: HomeGreetingPreferences.TextAlignment
    let placementAlignment: Alignment
    let centersDigits: Bool
    @Environment(\.appTheme) private var theme

    private var displayDays: String { HomeGreetingPreferences.DayCounter.formattedDays(days) }
    private var characters: [Character] { Array(displayDays.prefix(4)).filter { $0.isNumber } }
    private var isOverflow: Bool { days > 9999 }
    private var countWidth: CGFloat {
        CGFloat(characters.count) * 32 + CGFloat(max(0, characters.count - 1)) * 4
            + (isOverflow ? 14 : 0)
    }
    private var messageParts: [String] {
        template.components(separatedBy: HomeGreetingPreferences.DayCounter.placeholder)
    }
    private var prefix: String {
        (messageParts.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var suffix: String {
        messageParts.dropFirst().joined(separator: displayDays).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func labelWidth(_ text: String, weight: UIFont.Weight) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = UIFont.systemFont(ofSize: 11, weight: weight)
        let widestLine = text.split(whereSeparator: \.isNewline).map {
            (String($0) as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        return min(48, ceil(widestLine) + 1)
    }
    private var prefixWidth: CGFloat { labelWidth(prefix, weight: .medium) }
    private var suffixWidth: CGFloat { CGFloat(min(4, suffix.count)) * 12 }
    private var horizontalSuffixWidth: CGFloat { labelWidth(suffix, weight: .regular) }
    private var prefixSpan: CGFloat { prefix.isEmpty ? 0 : prefixWidth + 4 }
    private var suffixSpan: CGFloat { suffix.isEmpty ? 0 : horizontalSuffixWidth + 4 }
    private var layoutWidth: CGFloat {
        switch alignment {
        case .left: countWidth + (suffix.isEmpty ? 0 : suffixWidth + 4)
        case .center, .right: countWidth
        case .justified:
            countWidth + (centersDigits ? 2 * max(prefixSpan, suffixSpan) : prefixSpan + suffixSpan)
        }
    }
    /// 只在水平居中时补偿文案与单位的宽度差，让数字对准卡片中线。
    private var digitCenterOffset: CGFloat {
        alignment == .justified && centersDigits ? (suffixSpan - prefixSpan) * scale / 2 : 0
    }
    private var scale: CGFloat {
        let requested = CGFloat(size / HomeGreetingPreferences.defaultFontSize)
        let maximum = CGFloat(HomeGreetingPreferences.fontSizeRange.upperBound / HomeGreetingPreferences.defaultFontSize)
        let fit = availableWidth / max(1, layoutWidth)
        // 先确定完整滑块范围的可用比例，避免超过宽度上限后滑块不再改变尺寸。
        return min(fit, requested * min(1, fit / maximum))
    }
    private var labelSize: CGFloat { 11 * scale }

    var body: some View {
        Group {
            switch alignment {
            case .left:
                VStack(alignment: .leading, spacing: 5 * scale) {
                    if !prefix.isEmpty { title }
                    HStack(alignment: .bottom, spacing: 4 * scale) {
                        digits
                        if !suffix.isEmpty {
                            unit.frame(width: suffixWidth * scale, alignment: .leading)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
            case .center:
                VStack(alignment: .center, spacing: 5 * scale) {
                    if !prefix.isEmpty { title }
                    digits
                    if !suffix.isEmpty { unit }
                }
                .multilineTextAlignment(.center)
            case .right:
                VStack(alignment: .trailing, spacing: 5 * scale) {
                    if !prefix.isEmpty { title }
                    digits
                    if !suffix.isEmpty { unit }
                }
                .multilineTextAlignment(.trailing)
            case .justified:
                HStack(alignment: .center, spacing: 4 * scale) {
                    if !prefix.isEmpty {
                        title.multilineTextAlignment(.trailing)
                            .frame(width: prefixWidth * scale, alignment: .trailing)
                    }
                    digits
                    if !suffix.isEmpty {
                        unit.multilineTextAlignment(.leading)
                            .frame(width: horizontalSuffixWidth * scale, alignment: .leading)
                    }
                }
            }
        }
        .foregroundStyle(theme.palette.primaryText)
        .background { counterGlow }
        .offset(x: digitCenterOffset)
        .frame(width: availableWidth, alignment: placementAlignment)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 让整组文案与数字都处于均匀衬光内，预留完整的模糊范围后再渐隐。
    private var counterGlow: some View {
        GeometryReader { content in
            let horizontalCoverage = 14 * scale
            let verticalCoverage = 18 * scale
            let blurRadius = 12 * scale
            let blurMargin = blurRadius * 3
            let width = content.size.width + 2 * (horizontalCoverage + blurMargin)
            let height = content.size.height + 2 * (verticalCoverage + blurMargin)
            let glow = theme == .day ? theme.palette.surface : Color(red: 64 / 255, green: 59 / 255, blue: 75 / 255)
            Canvas { context, size in
                let area = CGRect(x: blurMargin, y: blurMargin,
                                  width: size.width - 2 * blurMargin, height: size.height - 2 * blurMargin)
                let shape = RoundedRectangle(cornerRadius: 16 * scale).path(in: area)
                var softened = context
                softened.addFilter(.blur(radius: blurRadius))
                softened.fill(shape, with: .color(glow.opacity(theme == .day ? 0.58 : 0.72)))
            }
            .frame(width: width, height: height)
            .position(x: content.size.width / 2, y: content.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    private var title: some View {
        Text(prefix)
            .font(.system(size: labelSize, weight: .medium))
            .foregroundStyle(theme.palette.primaryText.opacity(0.80))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var unit: some View {
        Text(suffix)
            .font(.system(size: labelSize))
            .foregroundStyle(theme.palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var digits: some View {
        HStack(spacing: 4 * scale) {
            ForEach(Array(characters.enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .font(.system(size: 34 * scale, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .frame(width: 32 * scale, height: 44 * scale)
                    .background {
                        RoundedRectangle(cornerRadius: 6 * scale)
                            .fill(theme == .day ? theme.palette.surface.opacity(0.50)
                                                : theme.palette.primaryText.opacity(0.16))
                            .blur(radius: 1.5 * scale)
                    }
                    .overlay {
                        Rectangle().fill(theme.palette.primaryText.opacity(0.10))
                            .frame(height: 0.5)
                            .allowsHitTesting(false)
                    }
            }
            if isOverflow {
                Text("+").font(.system(size: labelSize, weight: .medium))
            }
        }
        .fixedSize()
    }
}

/// 台词按水平和垂直位置对齐；长台词在卡片内滚动。
private struct HomeGreetingUnifiedLayout: Layout {
    var position: HomeGreetingPreferences.Position
    var height: CGFloat
    var adaptiveWidth: Bool
    var fullWidth = false
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 335)
        return CGSize(width: width, height: height)
    }
    func panelWidth(in width: CGFloat) -> CGFloat {
        fullWidth || position.horizontal == .center ? width : width / 2
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let limit = panelWidth(in: bounds.width)
        let size = ProposedViewSize(width: limit, height: nil)
        let measured = subviews[0].sizeThatFits(size)
        let width = adaptiveWidth ? min(limit, measured.width) : limit
        let height = min(bounds.height, measured.height)
        let x = switch position.horizontal {
        case .left: bounds.minX
        case .center: bounds.midX - width / 2
        case .right: bounds.maxX - width
        }
        let y = switch position.vertical {
        case .top: bounds.minY
        case .center: bounds.midY - height / 2
        case .bottom: bounds.maxY - height
        }
        subviews[0].place(at: bounds.origin, proposal: size)
        subviews[1].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: width, height: height))
    }
}

/// 人物问候原有轻薄玻璃，供模块管理卡片复用；默认参数保持原页面效果。
struct HomeGreetingWordsGlass: ViewModifier {
    var radius: CGFloat = 16
    @Environment(\.appLayout) private var metrics
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: radius)
                if reduceTransparency { shape.fill(theme.palette.surface) }
                else {
                    shape.fill(.ultraThinMaterial).opacity(0.38)
                    shape.fill(theme.palette.surface.opacity(theme == .day ? 0.16 : 0.28))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.12), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                if theme == .night { shape.fill(NightReferenceGlass.violetTint) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.55), theme.palette.accent.opacity(0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: metrics.stroke(0.8))
                    .allowsHitTesting(false)
            }
    }
}

/// 原生段落排版支持两端对齐，编辑预览与首页共用。
private struct HomeGreetingText: UIViewRepresentable {
    let text: String
    let size: Double
    let alignment: HomeGreetingPreferences.TextAlignment
    let color: UIColor
    let fitsTextWidth: Bool
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        switch alignment {
        case .left: style.alignment = .left
        case .center: style.alignment = .center
        case .right: style.alignment = .right
        case .justified: style.alignment = .justified
        }
        style.lineBreakMode = .byWordWrapping
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color, .paragraphStyle: style])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let limit = max(1, proposal.width ?? 335)
        let measured = uiView.sizeThatFits(CGSize(width: limit, height: .greatestFiniteMagnitude))
        let width = fitsTextWidth ? min(limit, max(1, ceil(measured.width))) : limit
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: height)
    }
}
