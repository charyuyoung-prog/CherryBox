import SwiftData
import SwiftUI

struct DLsiteWatchImportSheet: View {
    @Environment(\.appLayout) private var adaptive
    enum Destination {
        case watch(([String]) -> Void)
        case archive
    }

    let destination: Destination
    @Environment(\.modelContext) private var context
    @State private var worker: Task<Void, Never>?
    @State private var completed = 0
    @State private var report: String?

    private var title: String {
        switch destination {
        case .watch: "添加关注作品"
        case .archive: "批量添加作品档案（无媒体）"
        }
    }

    @State private var text = ""
    @State private var parsed = DLsiteWatchImport("")
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(HomeSectionMetrics.spacing)) {
                    VStack(alignment: .leading, spacing: adaptive.visual(12)) {
                        Text("作品编号或链接").font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        TextEditor(text: $text)
                            .disabled(worker != nil)
                            .frame(minHeight: 180).scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("每行一个 RJ／BJ 编号或 DLsite 作品链接")
                            .padding(adaptive.visual(16)).homeGlass(radius: adaptive.visual(18), showsFlowers: false)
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
                    if case .archive = destination {
                        Text("自动采集 DLsite 公开资料和封面。重复编号和已有档案将跳过。")
                            .font(.caption).foregroundStyle(theme.palette.secondaryText)
                    }
                    Button(action: startImport) {
                        Text(worker == nil ? "批量导入\(parsed.codes.isEmpty ? "" : "（\(parsed.codes.count) 部）")" : "正在建档 \(completed) / \(parsed.codes.count)")
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .homeGlass(radius: adaptive.visual(18), showsFlowers: false)
                    }.buttonStyle(.plain).disabled(!parsed.canImport || worker != nil)
                }.padding(adaptive.visual(20))
            }
            .scrollDismissesKeyboard(.interactively)
            .background { HomeAtmosphere() }
            .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
            .styledNavigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { worker?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
            }
            .interactiveDismissDisabled(worker != nil)
            .onDisappear { worker?.cancel() }
            .alert("批量建档结果", isPresented: Binding(
                get: { report != nil }, set: { if !$0 { report = nil } }
            )) {
                Button("确认") { dismiss() }
            } message: { Text(report ?? "") }
            .onChange(of: text) { parsed = DLsiteWatchImport(text) }
        }
    }

    private func startImport() {
        guard parsed.canImport, worker == nil else { return }
        switch destination {
        case .watch(let onImport):
            onImport(parsed.codes)
        case .archive:
            completed = 0
            worker = Task { @MainActor [parsed] in
                defer { worker = nil }
                var succeeded = 0
                var skipped = parsed.duplicateCount
                var failures: [String] = []
                for code in parsed.codes {
                    guard !Task.isCancelled else { return }
                    do {
                        if try await PendingWorkImport.archiveDLsite(code, context: context) {
                            succeeded += 1
                        } else {
                            skipped += 1
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        failures.append(code)
                    }
                    completed += 1
                }
                let summary = "成功 \(succeeded) 部，失败 \(failures.count) 部，跳过 \(skipped) 部。"
                report = failures.isEmpty ? summary : summary + "\n失败编号：" + failures.joined(separator: "、")
            }
        }
    }
}
