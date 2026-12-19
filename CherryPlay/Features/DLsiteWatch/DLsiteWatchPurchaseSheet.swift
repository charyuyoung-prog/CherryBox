import SwiftUI
import SwiftData

struct DLsiteWatchPurchaseSelection: Identifiable { let id: String; let title: String }

struct DLsiteWatchPurchaseSheet: View {
    let selection: DLsiteWatchPurchaseSelection
    @State private var title = ""
    @State private var date = Date()
    @State private var amount = ""
    @State private var busy = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.purchaseUnit) private var unit
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HomeSection(title: "作品名称", showsFlowers: false, titleStyle: .headline, accessory: { EmptyView() }) {
                        TextField("标题", text: $title, axis: .vertical).font(.subheadline)
                    }
                    HomeSection(title: "购入资料", showsFlowers: false, titleStyle: .headline, accessory: { Text(unit.code).font(.caption).foregroundStyle(theme.palette.secondaryText) }) {
                        VStack(spacing: 12) {
                            DatePicker("购入日期", selection: $date, displayedComponents: .date).environment(\.locale, Locale(identifier: "zh_CN"))
                            Divider()
                            TextField("实付金额，选填", text: $amount).keyboardType(.decimalPad)
                        }.font(.subheadline)
                    }
                    Text("建档成功后移出关注；保存作品资料与已采用封面，音频可稍后关联。购入金额沿用当前消费统计单位。").font(.caption).foregroundStyle(theme.palette.secondaryText)
                    if busy { ProgressView("正在建档…") }
                }.padding(20).disabled(busy)
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle("已购买并建档")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { task?.cancel(); dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消").disabled(busy) }
                    ToolbarItem(placement: .confirmationAction) { Button { save() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("建档并移出关注").disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
                .interactiveDismissDisabled(busy)
                .task { title = selection.title }
                .alert("未能建档", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
                .onDisappear { task?.cancel() }
        }
    }
    @MainActor private func save() {
        guard !busy else { return }; busy = true
        let code = selection.id
        task = Task { @MainActor in
            defer { busy = false; task = nil }
            do {
                _ = try await DLsiteWatchLifecycle.purchase(code: code, title: title, date: date, amountText: amount, context: ModelContext(context.container))
                dismiss()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
