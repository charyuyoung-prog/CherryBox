import SwiftUI
import UIKit

/// 混排长标题使用原生两端对齐排版；末行自然结束，不改变实际标题。
struct WorkDetailTitle: UIViewRepresentable {
    let text: String
    @Environment(\.appTheme) private var theme
    private let serif: Bool
    private let secondary: Bool
    private let lineLimit: Int?
    @ScaledMetric private var fontSize: CGFloat

    init(text: String, fontSize: CGFloat = 20, serif: Bool = true, secondary: Bool = false,
         lineLimit: Int? = nil) {
        self.text = text
        self.serif = serif
        self.secondary = secondary
        self.lineLimit = lineLimit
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
        let base = UIFont.systemFont(ofSize: fontSize, weight: secondary ? .regular : .semibold)
        let font = serif ? UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: fontSize) : base
        label.font = font
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        label.lineBreakMode = paragraph.lineBreakMode
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor(secondary ? theme.palette.secondaryText : theme.palette.primaryText), .paragraphStyle: paragraph
        ])
        label.accessibilityLabel = text
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        uiView.preferredMaxLayoutWidth = width
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(measured))
    }
}

/// 花名册作品详情与DLsite关注详情共用同一组资料胶囊。
struct WorkDetailMetadataTags: View {
    let title: String
    let values: [String]
    let color: Color
    @Environment(\.appTheme) private var theme
    var body: some View {
        PickTagLayout(spacing: 6) {
            ForEach(values.isEmpty ? ["未填写"] : values, id: \.self) { value in
                WorkDetailMetadataChip(title: title, value: value, color: color)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkDetailMetadataChip: View {
    let title: String
    let value: String
    let color: Color
    var compactFontSize: CGFloat? = nil
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(value)
            .font(compactFontSize.map { .system(size: $0, weight: .medium) } ?? .caption.weight(.medium))
            .foregroundStyle(color)
            .accessibilityLabel("\(title)：\(value)")
            .lineLimit(compactFontSize == nil ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, compactFontSize == nil ? 10 : 6)
            .padding(.vertical, compactFontSize == nil ? 6 : 2)
            .background(color.opacity(theme == .day ? 0.12 : 0.18), in: Capsule())
            .overlay {
                if theme == .night { Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.5) }
            }
    }
}
