import SwiftUI

/// 直接复用花名册作品详情标题下方的字号、字重、换行及胶囊。
struct DLsiteWatchMetadataText: View {
    let creators: String
    let circle: String?
    let code: String
    let language: String?
    @Environment(\.appTheme) private var theme

    var body: some View {
        let voices = WorkCV.split(creators)
        let circles = circle.map { WorkCV.split($0) } ?? []
        VStack(alignment: .leading, spacing: 6) {
            PickTagLayout(spacing: 6) {
                ForEach(voices.isEmpty ? ["未填写"] : voices, id: \.self) { name in
                    WorkDetailMetadataChip(title: "CV", value: name, color: theme == .day ? PickTagColor.rose.ink(for: theme) : PickTagColor.lavender.ink(for: theme))
                }
                ForEach(circles.isEmpty ? ["未填写"] : circles, id: \.self) { name in
                    WorkDetailMetadataChip(title: "社团", value: name, color: PickTagColor.blue.ink(for: theme))
                }
            }
            PickTagLayout(spacing: 6) {
                WorkDetailMetadataChip(title: "编号", value: code, color: theme.palette.secondaryText)
                WorkDetailMetadataChip(title: "语言", value: language ?? "语言未提供", color: theme.palette.accent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
