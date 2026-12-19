import SwiftUI

struct DLsiteWatchImportSheet: View {
    let onImport: ([String]) -> Void
    @State private var text = ""
    @State private var parsed = DLsiteWatchImport("")
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: HomeSectionMetrics.spacing) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("作品编号或链接").font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        TextEditor(text: $text)
                            .frame(minHeight: 180).scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("每行一个 RJ／BJ 编号或 DLsite 作品链接")
                            .padding(16).homeGlass(radius: 18, showsFlowers: false)
                    }
                    Text("每行一部，支持 RJ／BJ 编号或 DLsite 作品链接。每次最多 \(DLsiteWatchImport.limit) 部。")
                        .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    if !text.isEmpty {
                        Text("已识别 \(parsed.codes.count) 部 · 重复 \(parsed.duplicateCount) 部")
                            .font(.subheadline)
                        if !parsed.invalidLines.isEmpty {
                            Text("第 \(parsed.invalidLines.map(String.init).joined(separator: "、")) 行无法识别，请检查。")
                                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }
                        if parsed.codes.count > DLsiteWatchImport.limit {
                            Text("超过单次上限，请拆成每批最多 \(DLsiteWatchImport.limit) 部。")
                                .font(.caption).foregroundStyle(theme.palette.secondaryText)
                        }
                    }
                    Button { onImport(parsed.codes) } label: {
                        Text("批量导入\(parsed.codes.isEmpty ? "" : "（\(parsed.codes.count) 部）")")
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .homeGlass(radius: 18, showsFlowers: false)
                    }.buttonStyle(.plain).disabled(!parsed.canImport)
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle("添加关注作品")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
            }
            .onChange(of: text) { parsed = DLsiteWatchImport(text) }
        }
    }
}
