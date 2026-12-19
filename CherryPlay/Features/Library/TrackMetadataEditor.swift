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

    init(record: Track, presented: PresentedTrack, originalTags: [String], onSaved: @escaping () -> Void) {
        self.record = record; self.originalTags = originalTags; self.onSaved = onSaved
        expectedArchive = record.work?.overviewArchive; expectedPath = record.relativePath
        _title = State(initialValue: presented.title)
        _content = State(initialValue: presented.tags.joined(separator: "\n"))
    }

    var body: some View {
        MetadataEditingForm(title: "编辑曲目信息", save: save) {
            Section {
                TextField("名称", text: $title, axis: .vertical).lineLimit(1...3)
            } header: { Text("曲目名称").font(.headline.weight(.semibold)) }
            Section {
                TextEditor(text: $content).frame(minHeight: 120)
                    .scrollContentBackground(.hidden).accessibilityLabel("内容要素")
            } header: { Text("内容要素").font(.headline.weight(.semibold)) }
            Section {
                Button {
                    title = ((expectedPath as NSString).lastPathComponent as NSString).deletingPathExtension
                    content = originalTags.joined(separator: "\n"); restoresOriginal = true
                } label: { Label("恢复原始曲目信息", systemImage: "arrow.counterclockwise.circle") }
                    .foregroundStyle(theme.palette.accent)
            } footer: { Text("保存后生效，取消放弃修改。文件名、播放进度和播放列表关系保持原样。") }
            Section {
                Text(expectedPath).font(.caption).foregroundStyle(theme.palette.secondaryText).textSelection(.enabled)
            } header: { Text("音频文件").font(.headline.weight(.semibold)) }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .onChange(of: title) { invalidateRestore() }
        .onChange(of: content) { invalidateRestore() }
    }

    private func invalidateRestore() {
        let original = ((expectedPath as NSString).lastPathComponent as NSString).deletingPathExtension
        if title != original || TrackMetadataStore.tags(content) != originalTags { restoresOriginal = false }
    }

    private func save() {
        do {
            try TrackMetadataStore.save(title: title, tags: TrackMetadataStore.tags(content),
                restoresOriginal: restoresOriginal, track: record, expectedArchive: expectedArchive,
                expectedPath: expectedPath, context: context)
            player.refreshTrackTitle(for: record)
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
