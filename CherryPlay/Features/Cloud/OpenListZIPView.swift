import AVFoundation
import SwiftUI

/// 浏览服务器上的 ZIP，只暂存用户点播的音轨。
struct OpenListZIPView: View {
    @Environment(\.appLayout) private var adaptive
    let client: OpenListClient
    let archive: OpenListEntry
    var folder: [String] = []
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PlaybackStore.self) private var player
    @State private var entries: [OpenListEntry]?
    @State private var error: String?
    @State private var previewTask: Task<Void, Never>?
    @State private var activeEntry: OpenListEntry?
    @State private var audio: EngineAudioPlayer?
    @State private var temporaryDirectory: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: adaptive.visual(8)) {
                if let error {
                    Text(error).appFormFont(.note).foregroundStyle(theme.palette.secondaryText)
                }
                if let entries {
                    if entries.isEmpty { Text("这个文件夹没有可试听的音轨") }
                    else {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in
                                entryRow(entry)
                                if entry.id != entries.last?.id { Divider().padding(.leading, 48).padding(.trailing, adaptive.visual(10)) }
                            }
                        }
                        .background(theme.editorSurface, in: RoundedRectangle(cornerRadius: adaptive.visual(16)))
                    }
                } else if error == nil {
                    ProgressView("正在读取 ZIP 目录…")
                } else {
                    Button("重新读取") { Task { await load() } }
                }
            }
            .padding(adaptive.visual(20)).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            .playbackContentPadding()
        }
        .background { HomeAtmosphere() }
        .foregroundStyle(theme.palette.primaryText).tint(theme.palette.accent)
        .styledNavigationTitle(folder.last ?? archive.name)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: { RosterToolIcon(symbol: "chevron.left", pageAction: true) }
                    .buttonStyle(.plain).accessibilityLabel("返回")
            }
        }
        .task { if entries == nil { await load() } }
        .onDisappear { stopPreview() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { stopPreview() } }
        .onChange(of: player.isPlaying) { _, playing in if playing { stopPreview() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            if notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ==
                AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { stopPreview() }
            updateVolume()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ==
                AVAudioSession.InterruptionType.began.rawValue { stopPreview() }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: OpenListEntry) -> some View {
        if entry.isDirectory {
            NavigationLink {
                OpenListZIPView(client: client, archive: archive, folder: entry.path)
            } label: {
                row(entry, symbol: "folder", detail: "文件夹")
            }.buttonStyle(.plain)
        } else {
            let active = activeEntry == entry
            Button {
                if active { stopPreview() }
                else { preview(entry) }
            } label: {
                row(entry, symbol: active ? "stop.fill" : "play.fill",
                    detail: active ? (audio == nil ? "正在读取音轨…" : "正在试听") : WorkMediaUsage.sizeLabel(entry.size))
            }
            .buttonStyle(.plain).accessibilityLabel((active ? "停止：" : "试听：") + entry.name)
        }
    }

    private func row(_ entry: OpenListEntry, symbol: String, detail: String) -> some View {
        WorkMediaFileRowContent(name: entry.name, symbol: symbol, detail: detail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, adaptive.visual(10)).padding(.vertical, adaptive.visual(8)).contentShape(Rectangle())
    }

    private func load() async {
        error = nil
        do {
            entries = try await client.listArchive(archive, folder: folder).filter {
                $0.isDirectory || WorkFiles.audioExtensions.contains(($0.name as NSString).pathExtension.lowercased())
            }
        } catch { if !Task.isCancelled { self.error = "无法读取 ZIP 目录。\n" + error.localizedDescription } }
    }

    private func preview(_ entry: OpenListEntry) {
        stopPreview()
        error = nil
        activeEntry = entry
        previewTask = Task {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenListZIPPreview-" + UUID().uuidString, isDirectory: true)
            var retained = false
            defer { if !retained { try? FileManager.default.removeItem(at: directory) } }
            do {
                let target = directory.appendingPathComponent(entry.name)
                try await client.downloadArchiveAudio(entry, in: archive, to: target)
                try Task.checkCancellation()
                let prepared = EngineAudioPlayer()
                try prepared.prepare(url: target)
                player.pause()
                try player.activateSession()
                audio = prepared
                updateVolume()
                prepared.onFinished = { stopPreview() }
                try prepared.play()
                temporaryDirectory = directory
                retained = true
            } catch {
                if !Task.isCancelled {
                    self.error = "无法试听这条音轨。\n" + error.localizedDescription
                    stopPreview()
                }
            }
        }
    }

    private func updateVolume() {
        let protection = UserDefaults.standard.object(forKey: PlaybackStore.speakerProtectionKey) as? Bool ?? true
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        audio?.volume = PlaybackStore.shouldMuteOutput(ports, protectionEnabled: protection) ? 0 : 1
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        if let audio {
            audio.onFinished = nil
            audio.stop()
            self.audio = nil
            if !player.isPlaying { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        temporaryDirectory = nil
        activeEntry = nil
    }
}
