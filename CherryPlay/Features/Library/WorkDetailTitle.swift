import SwiftUI
import UIKit

/// 混排长标题使用原生两端对齐排版；末行自然结束，不改变实际标题。
struct WorkDetailTitle: UIViewRepresentable {
    @Environment(\.appLayout) private var adaptive
    let text: String
    @Environment(\.appTheme) private var theme
    private let serif: Bool
    private let secondary: Bool
    private let lineLimit: Int?
    private let fitsHeaderHeight: Bool
    private let ink: Color?
    @ScaledMetric private var fontSize: CGFloat

    init(text: String, fontSize: CGFloat = 20, serif: Bool = true, secondary: Bool = false,
         lineLimit: Int? = nil, fitsHeaderHeight: Bool = false, ink: Color? = nil) {
        self.text = text
        self.serif = serif
        self.secondary = secondary
        self.lineLimit = lineLimit
        self.fitsHeaderHeight = fitsHeaderHeight
        self.ink = ink
        _fontSize = ScaledMetric(wrappedValue: fontSize,
                                relativeTo: serif ? .title3 : (secondary ? .caption2 : .subheadline))
    }
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = lineLimit ?? 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = true
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let size = adaptive.text(fontSize, minimum: min(12, fontSize))
        let base = UIFont.systemFont(ofSize: size, weight: secondary ? .regular : (adaptive.prefersLighterInk ? .medium : .semibold))
        let font = serif ? UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: size) : base
        label.font = font
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineBreakMode = lineLimit == nil && !fitsHeaderHeight ? .byWordWrapping : .byTruncatingTail
        label.lineBreakMode = paragraph.lineBreakMode
        let textColor = ink ?? (secondary ? theme.palette.secondaryText : theme.palette.primaryText)
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor(textColor), .paragraphStyle: paragraph
        ])
        label.accessibilityLabel = text
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        uiView.preferredMaxLayoutWidth = width
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        if fitsHeaderHeight, let height = proposal.height {
            let twoLines = ceil(uiView.font.lineHeight * 2)
            return CGSize(width: width, height: height == 0 ? twoLines : height)
        }
        return CGSize(width: width, height: ceil(measured))
    }
}

/// 花名册作品详情与DLsite关注详情共用同一组资料胶囊。
struct WorkDetailMetadataTags: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let values: [String]
    let color: Color
    var supportingValues: Set<String> = []
    var fitsHeaderHeight = false
    @Environment(\.appTheme) private var theme
    var body: some View {
        PickTagLayout(spacing: adaptive.visual(6), fitsProposedHeight: fitsHeaderHeight,
                      overflowChipPadding: fitsHeaderHeight ? adaptive.visual(20) : nil) {
            ForEach(values.isEmpty ? ["未填写"] : values, id: \.self) { value in
                let supporting = supportingValues.contains(value)
                WorkDetailMetadataChip(title: supporting ? "\(title)助演" : title, value: value,
                                       color: supporting ? theme.supportingCreditInk : color, singleLine: fitsHeaderHeight)
            }
            if fitsHeaderHeight {
                Text("…").font(.caption.weight(.medium)).foregroundStyle(color)
                    .accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkAppearanceHeading: View {
    let supporting: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(supporting ? "助演" : "主演")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.palette.primaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

struct WorkDetailMetadataChip: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let value: String
    let color: Color
    var compactFontSize: CGFloat? = nil
    var singleLine = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(value)
            .font(compactFontSize.map { .system(size: $0, weight: .medium) } ?? .caption.weight(.medium))
            .foregroundStyle(color)
            .accessibilityLabel("\(title)：\(value)")
            .lineLimit(compactFontSize != nil || singleLine ? 1 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, adaptive.visual(compactFontSize == nil ? 10 : 6))
            .padding(.vertical, adaptive.visual(compactFontSize == nil ? 6 : 2))
            .background(color.opacity(theme == .day ? 0.12 : 0.18), in: Capsule())
            .overlay {
                if theme == .night { Capsule().strokeBorder(color.opacity(0.22), lineWidth: adaptive.stroke(0.5)) }
            }
    }
}

extension AppTheme {
    var supportingCreditInk: Color {
        (self == .day ? PickTagColor.lavender : .gray).ink(for: self)
    }
}
