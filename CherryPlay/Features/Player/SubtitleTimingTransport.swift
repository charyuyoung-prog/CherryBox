import SwiftUI
import UIKit
import AVFoundation

struct SubtitleTimingTransport<Trailing: View>: View {
    @Environment(\.appLayout) private var adaptive
    let track: PlayingTrack
    @ViewBuilder let trailing: () -> Trailing
    @Environment(PlaybackStore.self) private var player
    @Environment(\.appTheme) private var theme
    @Environment(\.playerSecondaryInk) private var secondaryInk
    @Environment(\.playerControlAccent) private var controlAccent
    @State private var scrubPosition: Double?
    @State private var waveform: [Float] = []
    @State private var readingWaveform = true

    private var current: Bool {
        player.subtitleTimingTrack?.id == track.id && player.subtitleTimingTrack?.fileURL == track.fileURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: adaptive.visual(9)) {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                HStack(alignment: .firstTextBaseline, spacing: adaptive.visual(7)) {
                    Text(clockLabel(scrubPosition ?? player.currentTime))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.palette.primaryText)
                    Spacer(minLength: 0)
                    Text("/ " + clockLabel(player.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(secondaryInk)
                }
                HStack(spacing: adaptive.visual(6)) {
                    nudge("−1s", by: -1, label: "后退 1 秒")
                    nudge("−0.1s", by: -0.1, label: "后退 0.1 秒")
                    nudge("+0.1s", by: 0.1, label: "前进 0.1 秒")
                    nudge("+1s", by: 1, label: "前进 1 秒")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(controlAccent)
                waveformSeek
            }
            .padding(adaptive.visual(10))
            .homeGlass(radius: adaptive.visual(12), showsFlowers: false, softEdges: true)
            HStack(spacing: adaptive.visual(4)) {
                SubtitleTimingBoundaryButton(title: "开始", height: 36) { player.seek(to: 0) }
                    .accessibilityLabel("回到音轨开头")
                Button { movePosition(-5) } label: { transportIcon("gobackward.5") }
                    .accessibilityLabel("后退 5 秒")
                Button { player.togglePlayback() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.headline)
                        .foregroundStyle(theme.palette.primaryText)
                        .frame(width: 44, height: 44)
                        .background(controlAccent.opacity(0.24), in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                Button { movePosition(5) } label: { transportIcon("goforward.5") }
                    .accessibilityLabel("前进 5 秒")
                trailing()
            }
            .buttonStyle(.plain)
        }
        .disabled(!current)
        .task(id: track.fileURL) {
            let url = track.fileURL
            let worker = Task.detached(priority: .utility) { try Self.waveformPeaks(url) }
            let samples = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            waveform = samples ?? []
            readingWaveform = false
        }
    }

    @ViewBuilder private var waveformSeek: some View {
        if waveform.isEmpty {
            Slider(value: Binding(get: { scrubPosition ?? min(max(0, player.currentTime), player.duration) },
                                  set: { scrubPosition = $0 }),
                   in: 0...max(0.001, player.duration), onEditingChanged: { editing in
                if !editing, let position = scrubPosition {
                    scrubPosition = nil
                    player.seek(to: position)
                }
            })
            .tint(controlAccent)
            .accessibilityLabel("打轴播放位置")
            if readingWaveform { ProgressView("读取波形").font(.caption) }
        } else {
            GeometryReader { geometry in
                let progress = min(1, max(0, (scrubPosition ?? player.currentTime) / max(0.001, player.duration)))
                Canvas { context, size in
                    let step = size.width / CGFloat(waveform.count)
                    for (index, peak) in waveform.enumerated() {
                        let height = max(1, CGFloat(peak) * (size.height - 12))
                        let x = (CGFloat(index) + 0.5) * step
                        let rect = CGRect(x: x - step * 0.32, y: (size.height - height) / 2,
                                          width: max(0.5, step * 0.64), height: height)
                        let color = x <= size.width * progress ? controlAccent : secondaryInk.opacity(0.48)
                        context.fill(Path(rect), with: .color(color))
                    }
                    let x = min(max(1, size.width * progress), max(1, size.width - 1))
                    context.fill(Path(CGRect(x: x - 1, y: 3, width: 2, height: max(0, size.height - 6))),
                                 with: .color(theme.palette.primaryText))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        scrubPosition = min(1, max(0, value.location.x / max(1, geometry.size.width))) * player.duration
                    }
                    .onEnded { value in
                        let progress = min(1, max(0, value.location.x / max(1, geometry.size.width)))
                        scrubPosition = nil
                        player.seek(to: progress * player.duration)
                    })
            }
            .frame(height: 56)
            .padding(.horizontal, adaptive.visual(4))
            .background(PlayerSheetBackground.rowFill(for: theme), in: RoundedRectangle(cornerRadius: adaptive.visual(8)))
            .accessibilityElement()
            .accessibilityLabel("音频波形")
            .accessibilityValue(clockLabel(scrubPosition ?? player.currentTime))
            .accessibilityAdjustableAction { direction in
                if direction == .increment { movePosition(1) }
                if direction == .decrement { movePosition(-1) }
            }
        }
    }

    private func nudge(_ title: String, by offset: Double, label: String) -> some View {
        Button { movePosition(offset) } label: {
            Text(title)
                .font(.caption.monospacedDigit())
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(label)
    }

    private func transportIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(controlAccent)
            .frame(width: max(AppLayout.interactionHeight, adaptive.visual(56)), height: 44)
            .contentShape(Rectangle())
    }

    private func clockLabel(_ seconds: Double) -> String {
        SRTDocument.CueTiming.milliseconds(seconds).map { SRTDocument.CueTiming.label($0) } ?? "00:00:00.000"
    }

    private func movePosition(_ offset: Double) {
        guard let position = player.subtitleTimingPosition(trackID: track.id) else { return }
        player.seek(to: Double(position) / 1000 + offset)
    }

    nonisolated private static func waveformPeaks(_ url: URL) throws -> [Float] {
        guard url.isFileURL else { return [] }
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let length = file.length
        guard length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { return [] }
        let count = Int(min(280, length))
        let stride = length / Int64(count)
        let frames = AVAudioFrameCount(min(4096, stride))
        var peaks: [Float] = []
        peaks.reserveCapacity(count)
        for bin in 0..<count {
            try Task.checkCancellation()
            file.framePosition = stride * Int64(bin) + (stride - Int64(frames)) / 2
            try file.read(into: buffer, frameCount: frames)
            guard let channels = buffer.floatChannelData else { return [] }
            var peak: Float = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    peak = max(peak, abs(channels[channel][frame]))
                }
            }
            peaks.append(peak)
        }
        let scale = max(0.001, peaks.max() ?? 0)
        return peaks.map { sqrt($0 / scale) }
    }
}

struct SubtitleTimingBoundaryButton: View {
    @Environment(\.appLayout) private var adaptive
    let title: String
    var height: CGFloat = 44
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: height)
                .background(PlayerSheetBackground.rowFill(for: theme), in: .rect(cornerRadius: adaptive.visual(8)))
                .frame(minHeight: AppLayout.interactionHeight).contentShape(Rectangle())
        }
    }
}

struct SubtitleKeyboardDismissButton: View {
    let action: () -> Void
    @Environment(\.playerControlAccent) private var controlAccent

    var body: some View {
        Button(action: dismissKeyboard) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.body)
                .foregroundStyle(controlAccent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起键盘")
    }

    private func dismissKeyboard() {
        Self.endEditing()
        action()
    }

    static func endEditing() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }?
            .keyWindow
        window?.endEditing(true)
    }
}

/// 修改与打轴共用同一套播放器、列表和键盘布局。
struct SubtitleEditorPage<Row: Identifiable, Cue: View, Footer: View>: View {
    @Environment(\.appLayout) private var adaptive
    let track: PlayingTrack
    let rows: [Row]
    let focus: FocusState<Row.ID?>.Binding
    @Binding var scrollTarget: Row.ID?
    var playingCueID: Row.ID? = nil
    var initialCueID: Row.ID? = nil
    var followsPlayback = false
    var markingStatus: (text: String, cueID: Row.ID?)? = nil
    let current: Bool
    let saving: Bool
    let unavailableMessage: String
    let timingMessage: String?
    let captureTitle: String
    let canCapture: Bool
    let capture: () -> Void
    let canUndo: Bool
    let undo: () -> Void
    var redoAction: (enabled: Bool, perform: () -> Void)? = nil
    let resetTimingSelection: () -> Void
    let insertFirst: () -> Void
    @ViewBuilder let cue: (Int, Row) -> Cue
    @ViewBuilder let footer: () -> Footer
    @Environment(\.appTheme) private var theme
    @Environment(\.playerSecondaryInk) private var secondaryInk
    @Environment(\.playerControlAccent) private var controlAccent
    @State private var captionViewportHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SubtitleTimingTransport(track: track) {
                SubtitleTimingBoundaryButton(title: captureTitle, action: capture)
                    .disabled(!canCapture)
                    .accessibilityHint("将当前播放位置填入选中的时间")
            }
            .padding(.horizontal, adaptive.visual(16))
            .padding(.top, adaptive.visual(8))
            .disabled(!current || saving)

            if !current { message(unavailableMessage) }
            if let timingMessage { message(timingMessage) }

            HStack {
                if let markingStatus {
                    if let id = markingStatus.cueID {
                        Button {
                            focus.wrappedValue = nil
                            scrollTarget = id
                        } label: {
                            Text(markingStatus.text)
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(controlAccent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("定位到标记目标")
                    } else {
                        Text(markingStatus.text)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(secondaryInk)
                            .accessibilityAddTraits(.isHeader)
                    }
                } else if let playingCueID, let playingIndex = rows.firstIndex(where: { $0.id == playingCueID }) {
                    Button {
                        focus.wrappedValue = nil
                        resetTimingSelection()
                        scrollTarget = playingCueID
                    } label: {
                        Text("当前第 \(playingIndex + 1) / \(rows.count) 条")
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(controlAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("定位到当前字幕")
                } else {
                    Text(current && !rows.isEmpty ? "无当前字幕 · 共 \(rows.count) 条" : "共 \(rows.count) 条字幕")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(secondaryInk)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                if focus.wrappedValue != nil {
                    SubtitleKeyboardDismissButton { focus.wrappedValue = nil }
                }
                if rows.isEmpty {
                    Button("添加字幕", systemImage: "plus", action: insertFirst)
                }
                if let redoAction {
                    HStack(spacing: 4) {
                        historyButton("撤销", symbol: "arrow.uturn.backward", action: undo)
                            .disabled(!canUndo)
                        historyButton("重做", symbol: "arrow.uturn.forward", action: redoAction.perform)
                            .disabled(!redoAction.enabled)
                        historyButton("定位当前句", symbol: "scope") {
                            focus.wrappedValue = nil
                            resetTimingSelection()
                            scrollTarget = playingCueID
                        }
                        .disabled(!rows.contains { $0.id == playingCueID })
                    }
                    .disabled(!current || saving)
                } else {
                    Button("撤销", systemImage: "arrow.uturn.backward", action: undo)
                        .disabled(!canUndo || saving)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, adaptive.visual(16))
            .padding(.vertical, adaptive.visual(8))

            ScrollViewReader { proxy in
                List {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        cue(index, row)
                            .id(row.id)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .disabled(saving)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focus.wrappedValue) { _, id in
                    if let id {
                        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    let previousHeight = captionViewportHeight
                    captionViewportHeight = height
                    if height < previousHeight, let id = focus.wrappedValue {
                        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                .onAppear {
                    if let id = playingCueID ?? initialCueID { proxy.scrollTo(id, anchor: .top) }
                }
                .onChange(of: playingCueID) { _, id in
                    if let id, focus.wrappedValue == nil, followsPlayback, !saving {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: scrollTarget) { _, id in
                    if let id {
                        proxy.scrollTo(id, anchor: .center)
                        scrollTarget = nil
                    }
                }
            }

            footer()
        }
    }

    private func historyButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 40, height: 30)
                .background(PlayerSheetBackground.rowFill(for: theme), in: Capsule())
                .frame(minHeight: AppLayout.interactionHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(secondaryInk)
            .padding(.horizontal, adaptive.visual(16))
    }
}

struct SubtitleEditorCaption<ID: Hashable>: View {
    let index: Int
    let id: ID
    @Binding var text: String
    let focus: FocusState<ID?>.Binding

    var body: some View {
        TextField("字幕正文", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...)
            .focused(focus, equals: id)
            .accessibilityLabel("第 \(index + 1) 条字幕正文")
    }
}

/// 两个字幕编辑入口共享同一行时间、正文与增删操作。
struct SubtitleEditableCueRow<Caption: View>: View {
    @Environment(\.appLayout) private var adaptive
    let index: Int
    let start: Int?
    let end: Int?
    var showsEnd = true
    var highlighted = false
    var isPlayingCue = false
    var selectedBoundaryIsStart: Bool? = nil
    var canSelectUnmarkedStart = false
    var canSelectUnmarkedEnd = false
    var selectCue: (() -> Void)? = nil
    let editTime: (Bool) -> Void
    let insert: () -> Void
    let delete: () -> Void
    @ViewBuilder let caption: () -> Caption
    @Environment(\.appTheme) private var theme
    @Environment(\.playerSecondaryInk) private var secondaryInk
    @Environment(\.playerControlAccent) private var controlAccent

    var body: some View {
        SubtitleCueCard(highlighted: highlighted, compactCorners: true, isPlayingCue: isPlayingCue) {
            HStack(spacing: adaptive.visual(6)) {
                if let selectCue {
                    Button(action: selectCue) {
                        Text("\(index + 1)")
                            .foregroundStyle(controlAccent)
                            .frame(minWidth: 26, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("跳到第 \(index + 1) 句")
                } else {
                    Text("\(index + 1)").monospacedDigit()
                        .foregroundStyle(secondaryInk)
                        .accessibilityLabel(isPlayingCue ? "当前字幕，第 \(index + 1) 条" : "第 \(index + 1) 条")
                }
                timeChip(start, isStart: true)
                if showsEnd {
                    Image(systemName: "arrow.right")
                        .foregroundStyle(secondaryInk)
                        .accessibilityHidden(true)
                    timeChip(end, isStart: false)
                }
                Spacer(minLength: 0)
                if showsEnd, let start, let end {
                    Text("\(Double(end - start) / 1000, specifier: "%.1f") 秒")
                        .foregroundStyle(secondaryInk)
                }
                Button(action: insert) { Image(systemName: "plus.circle") }
                    .accessibilityLabel("在第 \(index + 1) 句后插入")
                Button(action: delete) { Image(systemName: "minus.circle") }
                    .accessibilityLabel("删除第 \(index + 1) 句")
            }
            .buttonStyle(.borderless)
            .tint(controlAccent)
            .font(.caption.monospacedDigit())
        } caption: { caption() }
    }

    private func timeChip(_ time: Int?, isStart: Bool) -> some View {
        let color = isStart ? Color.green : controlAccent
        let selected = selectedBoundaryIsStart == isStart
        return Button { editTime(isStart) } label: {
            Text(time.map { SRTDocument.CueTiming.label($0) } ?? "待标记")
                .foregroundStyle(time == nil ? secondaryInk : theme.palette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, adaptive.visual(6))
                .padding(.vertical, adaptive.visual(4))
                .background(color.opacity(selected ? 0.3 : 0.14), in: RoundedRectangle(cornerRadius: adaptive.visual(5)))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: adaptive.visual(5)).strokeBorder(color)
                    }
                }
        }
        .disabled(time == nil && !(isStart ? canSelectUnmarkedStart : canSelectUnmarkedEnd))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(isStart ? "修正起点" : "修正终点")
        .accessibilityValue(time.map { SRTDocument.CueTiming.label($0) } ?? "待标记")
    }
}
