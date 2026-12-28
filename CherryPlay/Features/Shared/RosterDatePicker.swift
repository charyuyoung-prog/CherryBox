import SwiftUI

/// 只限定展示范围，不写入档案或改变累计历史。
nonisolated struct RosterDateRange: Equatable, Hashable, Sendable {
    var year: Int?
    var month: Int?
    var isActive: Bool { year != nil }
    var title: String {
        guard let year else { return "全部日期" }
        return month.map { "\(year)年\($0)月" } ?? "\(year)年"
    }
    func matches(_ date: Date?) -> Bool {
        guard let year else { return true }
        guard let date else { return false }
        let parts = ListeningHistory.calendar.dateComponents([.year, .month], from: date)
        return parts.year == year && (month == nil || parts.month == month)
    }
    func seconds(in days: [String: Double]) -> Double {
        days.reduce(0) { total, day in
            total + (matches(ListeningHistory.date(day.key)) ? day.value : 0)
        }
    }
}

/// 沿用月总结双滚轮；框体直接使用首页玻璃，应用前仅编辑本地草稿。
struct RosterDatePicker: View {
    @Environment(\.appLayout) private var adaptive
    let selection: RosterDateRange
    let title: String
    let availableDates: ClosedRange<Date>?
    let dismiss: () -> Void
    let apply: (RosterDateRange) -> Void
    @State private var year: Int
    @State private var month: Int
    @Environment(\.appTheme) private var theme

    init(selection: RosterDateRange, title: String, availableDates: ClosedRange<Date>? = nil, dismiss: @escaping () -> Void,
         apply: @escaping (RosterDateRange) -> Void) {
        self.selection = selection; self.title = title; self.availableDates = availableDates
        self.dismiss = dismiss; self.apply = apply
        _year = State(initialValue: selection.year ?? ListeningHistory.calendar.component(.year, from: .now))
        _month = State(initialValue: selection.month ?? 0)
    }

    private var years: ClosedRange<Int> {
        let calendar = ListeningHistory.calendar
        guard let availableDates else { return 1900...max(calendar.component(.year, from: .now) + 10, year) }
        return calendar.component(.year, from: availableDates.lowerBound)...calendar.component(.year, from: availableDates.upperBound)
    }

    private var months: ClosedRange<Int> {
        guard let availableDates else { return 1...12 }
        let calendar = ListeningHistory.calendar
        let lower = year == years.lowerBound ? calendar.component(.month, from: availableDates.lowerBound) : 1
        let upper = year == years.upperBound ? calendar.component(.month, from: availableDates.upperBound) : 12
        return lower...upper
    }

    var body: some View {
        ZStack {
            Color.black.opacity(theme == .day ? 0.20 : 0.42)
                .ignoresSafeArea().onTapGesture(perform: dismiss).accessibilityHidden(true)
            VStack(spacing: adaptive.visual(12)) {
                HStack(spacing: adaptive.visual(8)) {
                    Button(action: dismiss) { RosterToolIcon(symbol: "xmark", subdued: true, pageAction: true) }
                        .accessibilityLabel("取消日期筛选")
                    Spacer(minLength: 0)
                    Text(title).font(.headline).foregroundStyle(theme.palette.primaryText)
                    Spacer(minLength: 0)
                    Button { apply(RosterDateRange(year: year, month: months.contains(month) ? month : nil)) } label: {
                        RosterToolIcon(symbol: "checkmark", subdued: true, pageAction: true)
                    }.accessibilityLabel("应用日期筛选")
                }
                HStack(spacing: 0) {
                    Picker("年份", selection: $year) {
                        ForEach(years, id: \.self) {
                            Text(String($0) + " 年").tag($0)
                        }
                    }
                    Picker("月份", selection: $month) {
                        Text("全年").tag(0)
                        ForEach(months, id: \.self) { Text("\($0) 月").tag($0) }
                    }
                }
                .pickerStyle(.wheel).frame(height: 135).clipped()
                .onChange(of: year) { if month != 0 && !months.contains(month) { month = 0 } }
                Button { apply(RosterDateRange()) } label: {
                    Text("清除日期筛选").font(.subheadline)
                        .foregroundStyle(theme.palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .modifier(RosterSummaryFrame())
                }
            }
            .padding(adaptive.visual(20)).frame(maxWidth: 320)
            .homeGlass(radius: adaptive.visual(24), showsFlowers: false)
            .background {
                if theme == .day { HomeSettingsCardSurface(radius: 24) }
                else { RoundedRectangle(cornerRadius: adaptive.visual(24)).fill(theme.palette.backgroundBottom) }
            }
            .padding(.horizontal, adaptive.visual(24))
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, dismiss)
        }
    }
}

/// 月度、年度总结和统计日期共用的居中选择框。
struct SummaryDatePickerPanel<Content: View>: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    let dismissLabel: String
    let applyLabel: String
    var canApply = true
    let dismiss: () -> Void
    let apply: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: adaptive.visual(12)) {
            HStack(spacing: adaptive.visual(8)) {
                Button(action: dismiss) { RosterToolIcon(symbol: "xmark", subdued: true, pageAction: true) }
                    .accessibilityLabel(dismissLabel)
                Spacer(minLength: 0)
                Text(title).font(.headline).foregroundStyle(theme.palette.primaryText)
                Spacer(minLength: 0)
                Button(action: apply) { RosterToolIcon(symbol: "checkmark", subdued: true, pageAction: true) }
                    .accessibilityLabel(applyLabel)
                    .opacity(canApply ? 1 : 0.52)
                    .disabled(!canApply)
            }
            content()
        }
        .padding(adaptive.visual(20))
        .frame(maxWidth: 320)
        .homeGlass(radius: adaptive.visual(24), showsFlowers: false)
        .background {
            if theme == .day { HomeSettingsCardSurface(radius: 24) }
            else { RoundedRectangle(cornerRadius: adaptive.visual(24)).fill(theme.palette.backgroundBottom) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, adaptive.visual(24))
    }
}
