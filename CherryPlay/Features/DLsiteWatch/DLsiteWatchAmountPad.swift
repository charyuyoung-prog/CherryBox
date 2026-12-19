import SwiftUI
import Foundation

/// 金额输入的小型加减草稿；不记录消费明细，不参与优惠试算。
nonisolated struct DLsiteAmountDraft {
    var text: String
    private(set) var left: Decimal?
    private(set) var operation: String?
    private var replacesNext = false
    init(text: String) { self.text = text }
    var expression: String {
        guard let left, let operation else { return "" }
        return NSDecimalNumber(decimal: left).stringValue + " " + operation
    }
    enum EntryError: LocalizedError {
        case invalid
        var errorDescription: String? { "金额须为0至十亿之间，最多两位小数。" }
    }
    private func checked(_ value: Decimal) throws -> Decimal {
        guard value >= 0, value <= 1_000_000_000 else { throw EntryError.invalid }
        return value
    }
    private func number() throws -> Decimal {
        let value = text.hasSuffix(".") ? String(text.dropLast()) : text
        guard let amount = Decimal(string: value.isEmpty ? "0" : value, locale: Locale(identifier: "en_US_POSIX")) else { throw EntryError.invalid }
        return try checked(amount)
    }
    mutating func press(_ key: String) throws {
        if key == "清空" { self = .init(text: ""); return }
        if key == "⌫" {
            if replacesNext { left = nil; operation = nil; replacesNext = false }
            if !text.isEmpty { text.removeLast() }; return
        }
        if key == "+" || key == "−" {
            if left != nil && !replacesNext { try finish() }
            left = try number(); operation = key; replacesNext = true; return
        }
        if key == "=" { try finish(); return }
        guard key == "." || (key.count == 1 && key.first?.isNumber == true) else { return }
        var candidate = replacesNext ? "" : text
        if key == "." {
            if candidate.contains(".") { return }
            candidate = candidate.isEmpty ? "0." : candidate + "."
        } else {
            if let dot = candidate.firstIndex(of: "."), candidate.distance(from: dot, to: candidate.endIndex) > 2 { return }
            candidate = candidate == "0" ? key : candidate + key
        }
        let normalized = candidate.hasSuffix(".") ? String(candidate.dropLast()) : candidate
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { throw EntryError.invalid }
        _ = try checked(value)
        text = candidate; replacesNext = false
    }
    mutating func finish() throws {
        if text.isEmpty && left == nil { return }
        let value = try number()
        let result: Decimal
        if let left, !replacesNext { result = operation == "−" ? left - value : left + value }
        else { result = left ?? value }
        _ = try checked(result)
        text = NSDecimalNumber(decimal: result).stringValue
        left = nil; operation = nil; replacesNext = true
    }
}

struct DLsiteWatchAmountPad: View {
    let title: String
    let unit: String
    let emptyHint: String
    let onSave: (String) -> Void
    @State private var draft: DLsiteAmountDraft
    @State private var error: String?
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    private let keys = ["7", "8", "9", "⌫", "4", "5", "6", "−", "1", "2", "3", "+", "清空", "0", ".", "="]
    init(title: String, unit: String, initial: String, emptyHint: String, onSave: @escaping (String) -> Void) {
        self.title = title; self.unit = unit; self.emptyHint = emptyHint; self.onSave = onSave
        _draft = State(initialValue: DLsiteAmountDraft(text: initial))
    }
    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(draft.expression).font(.caption).foregroundStyle(theme.palette.secondaryText).frame(height: 16)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Spacer(minLength: 0)
                            Text(draft.text.isEmpty ? "0" : draft.text).font(.system(size: 30, weight: .medium, design: .rounded))
                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                            Text(unit).font(.subheadline).foregroundStyle(theme.palette.secondaryText)
                        }
                    }.padding(16).background { HomeSettingsCardSurface(radius: 14) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(keys, id: \.self) { key in
                            Button { do { try draft.press(key) } catch { self.error = error.localizedDescription } } label: {
                                Group {
                                    if key == "⌫" { Image(systemName: "delete.left") }
                                    else { Text(key).font(.system(size: key == "清空" ? 15 : 24, weight: .medium, design: .rounded)) }
                                }.frame(maxWidth: .infinity, minHeight: 48)
                                    .foregroundStyle(key == "=" ? (theme == .day ? Color.white : theme.palette.backgroundBottom) : theme.palette.primaryText)
                                    .background(key == "=" ? theme.palette.accent : theme.palette.accent.opacity(["+", "−", "⌫"].contains(key) ? 0.18 : 0.07), in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain).accessibilityLabel(key == "⌫" ? "退格" : key)
                        }
                    }
                    Text(emptyHint).font(.caption).foregroundStyle(theme.palette.secondaryText)
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }.background { HomeAtmosphere() }.foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }.accessibilityLabel("取消金额输入") }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            do { try draft.finish(); onSave(draft.text); dismiss() }
                            catch { self.error = error.localizedDescription }
                        } label: { PageActionSymbol(symbol: "checkmark") }.accessibilityLabel("采用金额")
                    }
                }
                .alert("金额无效", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }
}
