import SwiftUI
import SwiftData

/// 设置沿用设定页分组；显示选项与金额草稿均在保存后生效。
struct DLsiteWatchBudgetSettings: View {
    @Environment(\.appLayout) private var adaptive
    @Binding var showsMonthly: Bool
    @Binding var showsBudget: Bool
    @Binding var carrySince: Double
    let date: Date
    let currentDate: Date
    let unit: String
    var showsAverage: Binding<Bool>?
    var showsCompletion: Binding<Bool>?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var budgetText = ""
    @State private var spendingText = ""
    @State private var originalBudget = ""
    @State private var originalSpending = ""
    @State private var future = false
    @State private var showingRange = false
    @State private var draftShowsMonthly = true
    @State private var draftShowsBudget = true
    @State private var draftCarry = false
    @State private var draftShowsAverage = true
    @State private var draftShowsCompletion = true
    @State private var ready = false
    @State private var error: String?
    enum AmountField: String, Identifiable { case budget, spending; var id: String { rawValue } }
    @State private var editing: AmountField?
    @ScaledMetric(relativeTo: .body) private var rowHeight = 52.0
    private var title: String { date.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))) }
    private var isCurrent: Bool { ListeningHistory.calendar.isDate(date, equalTo: currentDate, toGranularity: .month) }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: adaptive.visual(32)) {
                    if showsAverage != nil {
                        section("购入与收听", symbol: "rectangle.stack") {
                            Toggle(isOn: $draftShowsCompletion) { rowLabel("显示目标完成率", symbol: "target") }
                                .frame(minHeight: rowHeight).toggleStyle(SettingsCompactToggleStyle())
                            Divider()
                            Toggle(isOn: $draftShowsAverage) { rowLabel("显示小时均价", symbol: "clock") }
                                .frame(minHeight: rowHeight).toggleStyle(SettingsCompactToggleStyle())
                        }
                    }
                    section("月度模块", symbol: "chart.pie") {
                        Toggle(isOn: $draftShowsMonthly) { rowLabel("显示月度预算与支出", symbol: "chart.bar") }
                            .frame(minHeight: rowHeight).toggleStyle(SettingsCompactToggleStyle())
                        if draftShowsMonthly {
                            Divider()
                            Toggle(isOn: $draftShowsBudget) { rowLabel("显示预算", symbol: "chart.pie") }
                                .frame(minHeight: rowHeight).toggleStyle(SettingsCompactToggleStyle())
                        }
                    }
                    if draftShowsMonthly {
                        if draftShowsBudget {
                            section(title + "预算", symbol: "creditcard") {
                                amountEntry(.budget, text: budgetText, placeholder: "未设置预算")
                                    .padding(.vertical, adaptive.visual(16))
                                if isCurrent {
                                    Divider()
                                    HStack(spacing: adaptive.visual(8)) {
                                        rowLabel("应用范围", symbol: "calendar")
                                        Spacer(minLength: 8)
                                        Button { showingRange.toggle() } label: {
                                            HStack(spacing: adaptive.visual(6)) {
                                                Text(future ? "本月及以后" : "仅本月")
                                                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                                            }.font(.subheadline).foregroundStyle(theme.palette.accent)
                                        }.buttonStyle(.plain)
                                            .popover(isPresented: $showingRange, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                                                CompactOptionPopover(rowCount: 2, width: 180) {
                                                    CompactOptionRow(title: "仅本月", selected: !future) { future = false; showingRange = false }
                                                    CompactOptionRow(title: "本月及以后", selected: future) { future = true; showingRange = false }
                                                }
                                            }
                                    }.frame(minHeight: rowHeight)
                                }
                                Divider()
                                Toggle(isOn: $draftCarry) {
                                    rowLabel("剩余预算自动结转", symbol: "arrow.turn.down.right")
                                }.frame(minHeight: rowHeight).toggleStyle(SettingsCompactToggleStyle())
                            }
                        }
                        section(title + "支出", symbol: "bag") {
                            amountEntry(.spending, text: spendingText, placeholder: "自动统计")
                                .padding(.top, adaptive.visual(16)).padding(.bottom, adaptive.visual(12))
                            Text("留空采用购入资料；填写后采用手动金额。")
                                .font(.system(size: 13)).foregroundStyle(theme.palette.secondaryText).padding(.bottom, adaptive.visual(16))
                        }
                    }
                }.padding(.horizontal, adaptive.visual(20)).padding(.vertical, adaptive.visual(20))
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle(showsAverage == nil ? "题头与预算" : "预算设置")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消") }
                    ToolbarItem(placement: .confirmationAction) {
                        Button { save() } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("保存").disabled(!ready)
                    }
                }
                .task { load() }
                .sheet(item: $editing) { field in
                    DLsiteWatchAmountPad(title: field == .budget ? title + "预算" : title + "支出", unit: unit,
                                         initial: field == .budget ? budgetText : spendingText,
                                         emptyHint: field == .budget ? "清空取消本月预算" : "清空恢复自动统计") { value in
                        if field == .budget { budgetText = value } else { spendingText = value }
                    }.presentationDetents([.height(480), .large]).presentationDragIndicator(.visible)
                }
                .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsSection(title, symbol: symbol, titleFont: .system(size: 13), titleSpacing: 8, contentInset: 20,
                        showsTitleSymbol: false, contentVerticalInset: 0, titleHorizontalInset: 0, titleMinHeight: 16, radius: 12, content: content)
    }
    private func rowLabel(_ text: String, symbol: String) -> some View {
        SettingsIconLabel(text, symbol: symbol, spacing: 12, columnWidth: 18, iconSize: 18, iconWeight: .medium)
            .font(.system(size: 16))
    }
    private func amountEntry(_ field: AmountField, text: String, placeholder: String) -> some View {
        Button { editing = field } label: {
            HStack(spacing: adaptive.visual(8)) {
                Text(text.isEmpty ? placeholder : text).foregroundStyle(text.isEmpty ? theme.palette.secondaryText : theme.palette.primaryText)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                Text(unit).foregroundStyle(theme.palette.secondaryText)
            }.font(.system(size: 16)).padding(.horizontal, adaptive.visual(20)).frame(minHeight: 52)
                .background {
                    if theme == .day { RoundedRectangle(cornerRadius: adaptive.visual(14)).fill(.white) }
                    else { HomeSettingsCardSurface(radius: 14) }
                }
        }.buttonStyle(.plain).accessibilityLabel(field == .budget ? "填写月预算" : "填写月支出")
            .accessibilityValue(text.isEmpty ? placeholder : text + " " + unit).disabled(!ready)
    }
    @MainActor private func load() {
        do {
            draftShowsAverage = showsAverage?.wrappedValue ?? true
            draftShowsCompletion = showsCompletion?.wrappedValue ?? true
            draftShowsMonthly = showsMonthly; draftShowsBudget = showsBudget; draftCarry = carrySince > 0
            let isolated = ModelContext(context.container)
            budgetText = try DLsiteWatchBudgetStore.effective(at: date, unit: unit, context: isolated).map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            let key = DLsiteWatchBudgetValues.key(yearly: false, at: date, unit: unit)
            spendingText = try DLsiteWatchBudgetStore.read(key: "spending|" + key, context: isolated).map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            originalBudget = budgetText; originalSpending = spendingText; ready = true
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        do {
            let changesBudget = draftShowsMonthly && draftShowsBudget && (budgetText != originalBudget || (future && isCurrent))
            let changesSpending = draftShowsMonthly && spendingText != originalSpending
            let nextCarry = draftCarry ? (carrySince > 0 ? carrySince : currentDate.timeIntervalSince1970) : 0
            if changesBudget || changesSpending {
                try DLsiteWatchBudgetStore.saveMonth(at: date, unit: unit, budget: budgetText, spending: spendingText,
                    future: future && isCurrent, updatesBudget: changesBudget, updatesSpending: changesSpending,
                    carryStart: nextCarry > 0 ? Date(timeIntervalSince1970: nextCarry) : nil,
                    context: ModelContext(context.container))
            }
            showsMonthly = draftShowsMonthly; showsBudget = draftShowsBudget; carrySince = nextCarry
            showsAverage?.wrappedValue = draftShowsAverage
            showsCompletion?.wrappedValue = draftShowsCompletion
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
