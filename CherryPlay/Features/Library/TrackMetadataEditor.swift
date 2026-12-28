import SwiftUI
import SwiftData

struct TrackMetadataEditor: View {
    let record: Track
    let originalTags: [String]
    let onSaved: () -> Void
    private let expectedArchive: Data?
    private let expectedPath: String
    @State private var title: String
    @State private var content: String
    @State private var restoresOriginal = false
    @State private var error: String?
    @Environment(\.modelContext) private var context
    @Environment(PlaybackStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.appLayout) private var adaptive

    init(record: Track, presented: PresentedTrack, originalTags: [String], onSaved: @escaping () -> Void) {
        self.record = record; self.originalTags = originalTags; self.onSaved = onSaved
        expectedArchive = record.work?.overviewArchive; expectedPath = record.relativePath
        _title = State(initialValue: presented.title)
        _content = State(initialValue: presented.tags.joined(separator: "\n"))
    }

    var body: some View {
        LibraryNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("音频文件") {
                        Text(expectedPath)
                            .font(.caption)
                            .foregroundStyle(theme.palette.secondaryText)
                            .textSelection(.enabled)
                    }
                    field("曲目名称") {
                        TextField("名称", text: $title, axis: .vertical)
                            .lineLimit(1...3)
                            .accessibilityLabel("曲目名称")
                    }
                    field("内容要素") {
                        TextEditor(text: $content)
                            .frame(minHeight: 120)
                            .scrollContentBackground(.hidden)
                            .accessibilityLabel("内容要素")
                    }
                    Button {
                        title = ((expectedPath as NSString).lastPathComponent as NSString).deletingPathExtension
                        content = originalTags.joined(separator: "\n")
                        restoresOriginal = true
                    } label: {
                        card {
                            Label("恢复原始曲目信息", systemImage: "arrow.counterclockwise.circle")
                        }
                        .contentShape(RoundedRectangle(cornerRadius: adaptive.visual(16)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.palette.accent)
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .padding(.horizontal, adaptive.pageInset)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .font(.subheadline)
            .modifier(PlayerSheetBackground())
            .foregroundStyle(theme.palette.primaryText)
            .styledNavigationTitle("编辑曲目信息")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { PageActionSymbol(symbol: "xmark") }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { PageActionSymbol(symbol: "checkmark") }
                        .accessibilityLabel("保存")
                }
            }
        }
        .tint(theme.palette.accent)
        .onChange(of: title) { invalidateRestore() }
        .onChange(of: content) { invalidateRestore() }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: adaptive.visual(6)) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            card(content: content)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, adaptive.visual(16))
            .padding(.vertical, adaptive.visual(4))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: adaptive.visual(16))
                    .fill(PlayerSheetBackground.rowFill(for: theme))
            }
    }

    private func invalidateRestore() {
        let original = ((expectedPath as NSString).lastPathComponent as NSString).deletingPathExtension
        if title != original || TrackMetadataStore.tags(content) != originalTags { restoresOriginal = false }
    }

    private func save() {
        do {
            let tags = TrackMetadataStore.tags(content)
            try TrackMetadataStore.save(title: title, tags: tags,
                restoresOriginal: restoresOriginal, track: record, expectedArchive: expectedArchive,
                expectedPath: expectedPath, context: context)
            player.refreshTrackTitle(for: record, tags: restoresOriginal ? originalTags : tags)
            onSaved(); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct MetadataEditingForm<Content: View>: View {
    let title: String
    let save: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    var body: some View {
        LibraryNavigationStack {
            Form { content() }
                .font(.caption).scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively).background { AppAtmosphere() }
                .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
                .styledNavigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
                }
        }
    }
}
