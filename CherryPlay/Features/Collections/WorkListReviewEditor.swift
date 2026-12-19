import SwiftUI
import SwiftData

/// 恢复和撤回只操作本次草稿，点保存时才更新收藏夹成员。
struct WorkListReviewEditor: View {
    let item: WorkListItem
    private let original: String
    @State private var text: String
    @State private var beforeRestore: String?
    @State private var inputRevision = 0
    @FocusState private var inputFocused: Bool
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    init(item: WorkListItem) {
        self.item = item
        original = item.review
        _text = State(initialValue: item.review)
    }

    var body: some View {
        let revision = inputRevision
        MetadataEditingForm(title: "编辑短评", save: save) {
            Section {
                TextEditor(text: Binding(get: { text }, set: {
                    guard inputRevision == revision, text != $0 else { return }
                    text = $0
                    beforeRestore = nil
                }))
                    .focused($inputFocused).id(revision).frame(minHeight: 120)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("短评")
                    .accessibilityIdentifier("collection.review.text")
            } header: { Text("短评").font(.headline.weight(.semibold)) }
            Section {
                if let beforeRestore {
                    Button("撤回恢复", systemImage: "arrow.uturn.backward.circle") {
                        replaceDraft(with: beforeRestore)
                        self.beforeRestore = nil
                    }
                } else {
                    Button("恢复到修改前", systemImage: "arrow.counterclockwise.circle") {
                        beforeRestore = text
                        replaceDraft(with: original)
                    }.disabled(text == original)
                }
            }.foregroundStyle(theme.palette.accent)
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
    }

    private func save() {
        do { try CollectionStore.editReview(item, text: text, context: context); dismiss() }
        catch { self.error = error.localizedDescription }
    }

    private func replaceDraft(with replacement: String) {
        inputRevision += 1
        inputFocused = false
        text = replacement
    }
}
