import Foundation
import AVFoundation
import Observation
import SwiftData

nonisolated struct PlayingTrack: Identifiable, Sendable {
    let id: UUID
    let workID: UUID
    let title: String
    let workTitle: String
    let fileURL: URL
    let coverURL: URL?
}

nonisolated struct PendingPlaybackItem: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case work, track }
    let id: UUID
    let kind: Kind
    let title: String
    var fromCollectionBatch: Bool? = nil
}

/// 整个 App 共用一个播放器；页面只显示状态，不各自创建播放实例。
@MainActor @Observable
final class PlaybackStore: NSObject {
    private(set) var preparingTrackID: UUID?
    private(set) var isBuffering = false
    var playbackSourceName: String { storedTrack?.openListFile == nil ? "本地" : "OpenList" }
    @ObservationIgnored private var remotePreparation: Task<Void, Never>?
    @ObservationIgnored private var remoteRequest = UUID()
    private(set) var fallbackArtworkURL: URL?
    private(set) var currentTrack: PlayingTrack? {
        didSet {
            if oldValue?.workID != currentTrack?.workID {
                fallbackArtworkURL = currentTrack == nil ? nil : BuiltinCatCover.randomURL
            }
        }
    }
    var videoPlayer: AVPlayer? { currentTrack == nil ? nil : audioPlayer?.videoPlayer }
    private(set) var queue: [PlaybackQueueItem] = [] {
        didSet { updateShuffleOrder() }
    }
    private(set) var queueTitle = "当前队列"
    private var laterQueue: [PlaybackQueueItem] = []
    /// 待听顺序独立于当前队列；隐藏只是暂不显示，不清除已保存标记。
    var laterItems: [PlaybackQueueItem] {
        laterQueue.filter { $0.track.laterPosition != nil && WorkVisibility.allows($0.track) }
    }
    private static let pendingPlaybackKey = "playback.pendingOrder"
    private static let pendingWorkLimit = 20
    private var pendingOrder = UserDefaults.standard.data(forKey: "playback.pendingOrder")
        .flatMap { try? JSONDecoder().decode([PendingPlaybackItem].self, from: $0) } ?? []
    private var pendingWorkCovers: [UUID: URL] = [:]
    @ObservationIgnored private var pendingPreparation: Task<Void, Never>?
    @ObservationIgnored private var startingPendingItem = false
    @ObservationIgnored private var playedPendingTracks: Set<UUID> = []

    private var orderedPending: [PendingPlaybackItem] {
        let savedTracks = Set(laterQueue.map(\.id))
        var ids = Set<UUID>()
        var items = pendingOrder.filter { ($0.kind == .work || savedTracks.contains($0.id)) && ids.insert($0.id).inserted }
        for track in laterQueue where ids.insert(track.id).inserted {
            items.append(.init(id: track.id, kind: .track, title: track.title))
        }
        return items
    }

    var pendingItems: [PendingPlaybackItem] {
        let visibleTracks = Dictionary(uniqueKeysWithValues: laterItems.map { ($0.id, $0.title) })
        return orderedPending.compactMap { item in
            if item.kind == .work { return item }
            return visibleTracks[item.id].map { .init(id: item.id, kind: .track, title: $0) }
        }
    }

    var currentQueueItems: [PlaybackQueueItem] {
        let pendingTracks = Set(laterItems.map(\.id))
        return queue.filter { $0.id == currentTrack?.id || !pendingTracks.contains($0.id) }
    }

    var pendingArtwork: [UUID: URL] {
        var result = pendingWorkCovers
        for item in laterItems { result[item.id] = item.cover }
        return result
    }

    private func restorePendingWorkCovers(context: ModelContext) {
        let ids = pendingOrder.filter { $0.kind == .work }.map(\.id)
        guard !ids.isEmpty else { return }
        let request = FetchDescriptor<Work>(predicate: #Predicate {
            ids.contains($0.id) && !$0.isHidden && $0.trashedAt == nil
        })
        guard let works = try? context.fetch(request) else { return }
        for work in works {
            pendingWorkCovers[work.id] = WorkSummaryArchive.read(work.overviewArchive)?.coverImage.flatMap { try? $0.url() }
        }
    }

    private func savePending(_ items: [PendingPlaybackItem]) {
        pendingOrder = items
        if items.isEmpty { UserDefaults.standard.removeObject(forKey: Self.pendingPlaybackKey) }
        else if let encoded = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(encoded, forKey: Self.pendingPlaybackKey)
        }
    }

    func enqueueWork(_ work: Work) -> String? {
        enqueueWorks([work])
    }

    func enqueueWorks(_ works: [Work]) -> String? {
        enqueueWorks(works, startingQueueNamed: nil)
    }

    func playWorkList(_ works: [Work], name: String) -> String? {
        guard !works.isEmpty, modelContext != nil else { return "这个收藏夹没有可播放作品。" }
        return enqueueWorks(Array(works.prefix(6)), startingQueueNamed: name)
    }

    private func enqueueWorks(_ works: [Work], startingQueueNamed queueName: String?) -> String? {
        guard !works.isEmpty else { return nil }
        guard works.allSatisfy({ !$0.isDeleted && !$0.isHidden && $0.trashedAt == nil }) else {
            return works.count == 1 ? "这部作品暂不可加入队列。" : "所选作品中有作品暂不可加入队列。"
        }
        let items = orderedPending
        let selectedIDs = Set(works.map(\.id))
        let remaining = queueName == nil ? items : items.filter {
            $0.kind != .work || ($0.fromCollectionBatch != true && !selectedIDs.contains($0.id))
        }
        let pendingIDs = Set(remaining.filter { $0.kind == .work }.map(\.id))
        guard selectedIDs.count == works.count, pendingIDs.isDisjoint(with: selectedIDs) else {
            return works.count == 1 ? "这部作品已在待播队列。" : "所选作品中有作品已在待播队列。"
        }
        guard pendingIDs.count + works.count <= Self.pendingWorkLimit else { return "待播队列最多加入20部作品。" }
        if queueName != nil { playedPendingTracks.removeAll() }
        else if pendingIDs.isEmpty, let current = currentTrack?.id { playedPendingTracks = [current] }
        let manuallyQueuedIDs = Set(items.filter { $0.kind == .work && $0.fromCollectionBatch != true }.map(\.id))
        let queued = works.map { work in
            pendingWorkCovers[work.id] = WorkSummaryArchive.read(work.overviewArchive)?.coverImage.flatMap { try? $0.url() }
            return PendingPlaybackItem(id: work.id, kind: .work, title: work.displayTitle,
                                       fromCollectionBatch: queueName != nil && !manuallyQueuedIDs.contains(work.id))
        }
        if let queueName {
            pendingPreparation?.cancel()
            pendingPreparation = nil
            for item in items where item.fromCollectionBatch == true && !selectedIDs.contains(item.id) {
                pendingWorkCovers[item.id] = nil
            }
            savePending(queued + remaining)
            advancePending(queued, queueName: queueName)
        } else {
            savePending(remaining + queued)
        }
        updateNowPlaying()
        return nil
    }

    func reorderPending(expectedIDs: [UUID], orderedIDs: [UUID]) {
        let visible = pendingItems
        let visibleIDs = Set(expectedIDs)
        guard visible.map(\.id) == expectedIDs, orderedIDs.count == expectedIDs.count,
              Set(orderedIDs) == visibleIDs else { return }
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        var replacements = orderedIDs.compactMap { byID[$0] }.makeIterator()
        savePending(orderedPending.map { visibleIDs.contains($0.id) ? (replacements.next() ?? $0) : $0 })
    }

    func removePending(_ item: PendingPlaybackItem) {
        if !startingPendingItem, pendingPreparation != nil {
            if preparingTrackID != nil { pause() }
            else { pendingPreparation?.cancel(); pendingPreparation = nil }
        }
        if item.kind == .track {
            _ = removeLater(id: item.id)
        } else {
            savePending(orderedPending.filter { $0.id != item.id })
            pendingWorkCovers[item.id] = nil
            if !pendingOrder.contains(where: { $0.kind == .work }) { playedPendingTracks.removeAll() }
            updateNowPlaying()
        }
    }

    private func advancePending(_ selection: [PendingPlaybackItem]? = nil, queueName: String? = nil) {
        guard pendingPreparation == nil, let context = modelContext else { return }
        let candidates = selection ?? pendingItems
        guard !candidates.isEmpty else { return }
        pendingPreparation = Task {
            defer { if !Task.isCancelled { pendingPreparation = nil } }
            var failed: [String] = []
            for item in candidates {
                guard !Task.isCancelled else { return }
                let started: Bool
                if item.kind == .work {
                    do {
                        let all = try await PickQuickPlayback.queue(for: item.id, context: context)
                        try Task.checkCancellation()
                        guard pendingOrder.contains(where: { $0.id == item.id }) else { continue }
                        let tracks = all.filter { !playedPendingTracks.contains($0.id) }
                        if tracks.isEmpty, !all.isEmpty {
                            startingPendingItem = true
                            removePending(item)
                            startingPendingItem = false
                            continue
                        }
                        guard let first = tracks.first else { failed.append(item.title); continue }
                        startingPendingItem = true
                        started = play(track: first.track, cover: first.cover, subtitle: first.subtitle, queue: tracks, queueName: queueName)
                        startingPendingItem = false
                        if started, first.track.openListFile != nil { await remotePreparation?.value }
                        guard !Task.isCancelled else { return }
                        if started && isPlaying && currentTrack?.id == first.id {
                            startingPendingItem = true
                            removePending(item)
                            startingPendingItem = false
                            if !failed.isEmpty { error = "部分待播项目暂不可用，已保留：" + failed.joined(separator: "、") }
                            return
                        }
                    } catch {
                        if Task.isCancelled { return }
                    }
                } else if let track = laterItems.first(where: { $0.id == item.id }) {
                    startingPendingItem = true
                    started = play(track: track.track, cover: track.cover, subtitle: track.subtitle, queue: [track])
                    startingPendingItem = false
                    if started, track.track.openListFile != nil { await remotePreparation?.value }
                    guard !Task.isCancelled else { return }
                    if started && isPlaying && currentTrack?.id == track.id {
                        if !failed.isEmpty { error = "部分待播项目暂不可用，已保留：" + failed.joined(separator: "、") }
                        return
                    }
                }
                failed.append(item.title)
            }
            if !failed.isEmpty { error = "待播项目暂不可用，已保留：" + failed.joined(separator: "、") }
            if !isPlaying { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    func playPending(_ item: PendingPlaybackItem) { advancePending([item]) }

    @ObservationIgnored private var playingCollection: TrackCollection?
    @ObservationIgnored private var queueWorkID: UUID?
    /// 保留播放来源的成员身份，手动移出待听时不误删原作品/播放列表的队列成员。
    @ObservationIgnored private var sourceQueueIDs: Set<UUID> = []
    var queueIndex: Int? { queue.firstIndex { $0.id == currentTrack?.id } }
    private var excludedQueueIDs: Set<UUID> = []
    private var detachedPreviousID: UUID?
    private var detachedNextID: UUID?
    private var previousQueueIndex: Int? {
        if shufflesQueue { return shuffledQueueIndex(offset: -1) }
        if let index = queueIndex { return index > 0 ? index - 1 : nil }
        return detachedPreviousID.flatMap { id in queue.firstIndex { $0.id == id } }
    }
    private var nextQueueIndex: Int? {
        let waiting = Set(laterItems.map(\.id))
        if shufflesQueue { return shuffledQueueIndex(offset: 1, excluding: waiting) }
        if let index = queueIndex { return queue.indices.dropFirst(index + 1).first { !waiting.contains(queue[$0].id) } }
        return detachedNextID.flatMap { id in queue.firstIndex { $0.id == id && !waiting.contains(id) } }
    }
    var canPlayPrevious: Bool { previousQueueIndex != nil }
    var canPlayNext: Bool { nextQueueIndex != nil || hasPendingItems }
    var hasPendingItems: Bool { pendingOrder.contains { $0.kind == .work } || !laterItems.isEmpty }
    @ObservationIgnored private var placementWorkID: UUID?
    @ObservationIgnored private var placementData: Data?
    @ObservationIgnored private var placements: [String: PlayerArtworkPlacement] = [:]
    func artworkPlacement(for key: String, defaultSource: PlayerArtworkSource = .character) -> PlayerArtworkPlacement {
        guard let work = storedTrack?.work else { return PlayerArtworkPlacement(source: defaultSource) }
        let data = work.playerArtworkPlacements
        if placementWorkID != work.id || placementData != data {
            placementWorkID = work.id; placementData = data
            placements = data.flatMap { try? JSONDecoder().decode([String: PlayerArtworkPlacement].self, from: $0) } ?? [:]
        }
        return work.artworkPlacement(for: key, decoded: placements, defaultSource: defaultSource)
    }

    var artworkSourceRequest: HomeGreetingCatalog.Snapshot? {
        storedTrack?.work.map(HomeGreetingCatalog.Snapshot.init)
    }

    func playerLocalArtworkChoices() async -> [PlayerLocalArtworkChoice] {
        guard let request = artworkSourceRequest else { return [] }
        let loaded = await HomeGreetingCatalog.shared.load([request], includingPeople: false)
        guard !Task.isCancelled, request == artworkSourceRequest,
              let overview = loaded.sources.first?.overview,
              let root = overview.mediaRoot else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let prefix = root.standardizedFileURL.path + "/"
            let urls = Set(overview.artwork + [overview.cover].compactMap { $0 })
            return urls.compactMap { url -> PlayerLocalArtworkChoice? in
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(prefix), !ArchiveAssets.isPrivateImage(url) else { return nil }
                let relative = String(path.dropFirst(prefix.count))
                guard let source = try? BackupArchive.safeURL(relative, in: root),
                      (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
                return PlayerLocalArtworkChoice(path: relative, url: source)
            }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }.value
    }

    /// 使用角色原图，头像裁剪与播放器构图相互独立。
    func playerArtworkCharacters() async -> [PlayerArtworkCharacter] {
        guard let work = storedTrack?.work else { return [] }
        var seen = Set<String>()
        let profiles = work.characterProfiles
            .filter { $0.trashedAt == nil && !$0.permanentlyDeleted && seen.insert($0.catalogID).inserted }
            .sorted { $0.catalogID < $1.catalogID }
        let candidates = profiles.map { profile in
            let url = PickPhoto.read(profile.customPhoto)?.url(in: modelContext)
            return PlayerArtworkCharacter(id: profile.catalogID,
                name: profile.customName ?? profile.automaticIdentityName ?? "角色",
                url: url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
        }
        let workID = work.id
        let request = HomeGreetingCatalog.Snapshot(work)
        let loaded = await HomeGreetingCatalog.shared.load([request])
        guard !Task.isCancelled, !work.isDeleted, currentTrack?.workID == workID, HomeGreetingCatalog.Snapshot(work) == request else { return [] }
        guard loaded.unreadableSources == 0, let source = loaded.sources.first else { return candidates }
        let overview = source.overview
        let sources = loaded.sources
        // 自动角色无需先收藏或编辑名片；使用花名册同一套归并和用户覆盖规则。
        let automatic = loaded.automatic
        // 播放器只准备本作角色，不能因为换轨或未来快速播放而读取整个人物库。
        let linked = work.characterProfiles
        let relevantIDs = Array(Set(linked.map(\.catalogID) + linked.compactMap(\.mergedIntoCatalogID)
            + automatic.flatMap { [$0.id] + $0.legacyIDs }))
        let allProfiles = (try? modelContext?.fetch(FetchDescriptor<PickProfile>(predicate: #Predicate { relevantIDs.contains($0.catalogID) }))) ?? profiles
        let entries = PickProfileStore.entries(automatic: automatic, sources: sources, profiles: allProfiles)
            .filter { $0.workIDs.contains(workID) }
        if !entries.isEmpty {
            return entries.map { entry in
                let image = entry.photoURL ?? entry.cover
                return PlayerArtworkCharacter(id: entry.id, name: entry.name,
                    url: image.flatMap { $0 != overview.cover && FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                        ?? entry.photoURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
            }
        }
        guard automatic.isEmpty, !allProfiles.contains(where: { $0.linkedWorks.contains(where: { $0.id == workID }) }) else { return [] }
        // 没有文字角色资料时仍允许使用作品明确命名的角色图片。
        return overview.artwork.filter {
            $0.deletingPathExtension().lastPathComponent.lowercased().hasPrefix("character_")
            && FileManager.default.fileExists(atPath: $0.path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
            PlayerArtworkCharacter(id: "file:" + url.lastPathComponent,
                name: String(url.deletingPathExtension().lastPathComponent.dropFirst("character_".count)), url: url)
        }
    }

    func saveArtworkPlacement(_ placement: PlayerArtworkPlacement, workID: UUID, key: String) throws {
        guard let work = storedTrack?.work, work.id == workID, let modelContext else {
            throw NSError(domain: "CherryPlay.Artwork", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "播放作品已改变，请重新打开封面调整。"])
        }
        let previous = work.playerArtworkPlacements
        do {
            try work.setArtworkPlacement(placement, for: key)
            try modelContext.save()
        } catch {
            work.playerArtworkPlacements = previous
            throw error
        }
    }
    private(set) var isPlaying = false
    // 与当前播放会话同寿命，退出播放器页面或暂停时保留。
    private(set) var sessionPlayerStyle: PlayerStyle?
    private(set) var sessionFullScreenPlayerStyle: PlayerStyle?

    func selectPlayerStyle(_ style: PlayerStyle) {
        sessionPlayerStyle = style
        if style != .normal { sessionFullScreenPlayerStyle = style }
    }

    private(set) var currentTime = 0.0 { didSet { refreshCurrentSubtitle() } }
    /// 主动定位事件与自然计时分开，字幕列表可立即恢复跟随。
    private(set) var seekRevision: UInt = 0
    private(set) var duration = 0.0
    private(set) var playbackRate: Float = PlaybackDefaultPreferences.rate()
    private(set) var repeatsCurrentTrack = false
    private(set) var repeatsQueue = false
    private(set) var shufflesQueue = false
    private var shuffledQueueIDs: [UUID] = []
    private(set) var subtitles = SRTDocument(text: "") { didSet { refreshCurrentSubtitle() } }
    private static let simplifiedSubtitlesKey = "playback.simplifiedSubtitles"
    private(set) var simplifiesSubtitles = UserDefaults.standard.bool(forKey: "playback.simplifiedSubtitles")
    @ObservationIgnored private var originalSubtitles = SRTDocument(text: "")
    @ObservationIgnored private var simplifiedSubtitles: SRTDocument?
    @ObservationIgnored private var subtitleConversion: Task<Void, Never>?

    func setSimplifiesSubtitles(_ enabled: Bool) {
        guard simplifiesSubtitles != enabled else { return }
        simplifiesSubtitles = enabled
        UserDefaults.standard.set(enabled, forKey: Self.simplifiedSubtitlesKey)
        updateSubtitleDisplay()
    }

    private func setSubtitleSource(_ document: SRTDocument?) {
        originalSubtitles = document ?? SRTDocument(text: "")
        simplifiedSubtitles = nil
        updateSubtitleDisplay()
    }

    private func updateSubtitleDisplay() {
        subtitleConversion?.cancel()
        subtitleConversion = nil
        guard simplifiesSubtitles, !originalSubtitles.cues.isEmpty else {
            subtitles = originalSubtitles
            return
        }
        if let simplifiedSubtitles {
            subtitles = simplifiedSubtitles
            return
        }
        let source = originalSubtitles
        subtitles = source
        subtitleConversion = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try source.simplifiedChinese() }
            let converted = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.subtitleConversion = nil
            if let converted {
                self.simplifiedSubtitles = converted
                self.subtitles = converted
            }
        }
    }

    private(set) var subtitleMessage: String? = "未找到字幕"
    private(set) var currentSubtitle: SubtitleCue?
    private func refreshCurrentSubtitle() {
        let cue = subtitles.currentCue(at: currentTime)
        if currentSubtitle != cue { currentSubtitle = cue }
    }
    static let speakerProtectionKey = "playback.muteDeviceSpeaker"
    private(set) var isSpeakerMuted = false
    private var protectsSpeaker: Bool {
        UserDefaults.standard.object(forKey: Self.speakerProtectionKey) as? Bool ?? true
    }

    /// 无输出时先保持静音；混合输出包含机身扬声器时同样保护。
    static func shouldMuteOutput(_ ports: [AVAudioSession.Port], protectionEnabled: Bool) -> Bool {
        protectionEnabled && (ports.isEmpty || ports.contains(.builtInSpeaker) || ports.contains(.builtInReceiver))
    }

    static let resumePlaybackKey = "playback.resumeByDefault"
    /// 独立于收听历史：明确停止后，跨启动保持播放器收起，直到再次主动播放。
    static let explicitlyStoppedKey = "playback.explicitlyStopped"
    private var resumesByDefault: Bool {
        UserDefaults.standard.object(forKey: Self.resumePlaybackKey) as? Bool ?? true
    }
    static let supportedRates = PlaybackDefaultPreferences.supportedRates
    static let sleepTimerMinutes = [15, 30, 60, 90]
    /// nil 表示未开启；倒计时按实际时间经过，与暂停、切轨和倍速无关。
    private(set) var sleepTimerRemaining: Double?
    private(set) var stopsAtTrackEnd = false
    var error: String?
    private(set) var isRestoring = false
    private(set) var restorationMessage: String?

    @ObservationIgnored private var nowPlaying: NowPlayingController?
    @ObservationIgnored private var lastNowPlayingUpdate = Date.distantPast
    @ObservationIgnored private var audioPlayer: EngineAudioPlayer?
    private var rateSelection = PlaybackRateSelection()
    var isHoldingTemporaryDoubleSpeed: Bool { rateSelection.temporary == 2 }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    private var preparedMediaVersion: WorkMediaVersion?
    @ObservationIgnored private var subtitleFileVersion: MediaFileVersion?
    @ObservationIgnored private var subtitleRemoteFile: OpenListFile?
    @ObservationIgnored private var subtitleURL: URL?
    private(set) var selectedSubtitleFile: URL?
    @ObservationIgnored private var subtitleRequestID = UUID()

    @ObservationIgnored private var modelContext: ModelContext?
    @ObservationIgnored private var stopRevision: UInt = 0
    /// 冷恢复和暂停切轨只准备音频，实际播放或主动定位后才更新收听记录。
    @ObservationIgnored private var hasStartedCurrentTrack = false
    @ObservationIgnored private var storedTrack: Track?
    var currentTrackForCollection: Track? {
        guard let storedTrack, storedTrack.id == currentTrack?.id, WorkVisibility.allows(storedTrack) else { return nil }
        return storedTrack
    }
    @ObservationIgnored private var playbackCounter = PlaybackTimeCounter()
    @ObservationIgnored private var lastSaveTime = Date.distantPast
    @ObservationIgnored private var reportedSaveFailure = false
    @ObservationIgnored private var sleepDeadline: ContinuousClock.Instant?
    @ObservationIgnored private let sleepClock = ContinuousClock()

    override init() {
        super.init()
        applyOutputProtection()
        nowPlaying = NowPlayingController(player: self)
        timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTime() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            // 此观察者指定主队列，直接更新音量，避免再排一个异步播放任务。
            MainActor.assumeIsolated { self?.handleRouteChange(reason: reason) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue {
                Task { @MainActor [weak self] in self?.pause() }
            }
            // 中断结束也保持暂停，由用户主动继续。
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pause()
                self.audioPlayer = nil
                self.updateNowPlaying()
                self.error = "音频服务已重置，请重新点选音轨。"
            }
        })
    }

    isolated deinit {
        timer?.invalidate()
        subtitleTask?.cancel(); remotePreparation?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// 首次打开只准备最近音轨与字幕，不激活音频会话，也不自动发声。
    func restoreLastTrack(context: ModelContext) async {
        modelContext = context
        guard !isRestoring else { return }
        isRestoring = true
        let expectedStopRevision = stopRevision
        restorationMessage = nil
        defer { isRestoring = false }
        restorePendingWorkCovers(context: context)
        let placeholders = restoreLaterMarkers(context: context)
        var restoredDetails: [UUID: PlaybackQueueItem] = [:]
        do {
            if currentTrack == nil, !Task.isCancelled, !UserDefaults.standard.bool(forKey: Self.explicitlyStoppedKey),
               let track = try TrackStore.lastVisibleListenedTrack(in: context), track.openListFile == nil, let work = track.work {
                let presentation = try await TrackStore.loadPresentation(for: work, context: context)
                try Task.checkCancellation()
                // 文件读取期间用户可能已经选择其他音轨，不覆盖新的播放状态。
                if currentTrack == nil, stopRevision == expectedStopRevision, WorkVisibility.allows(track) {
                    let items = PlaybackQueueItem.items(for: work, presentation: presentation)
                    restoredDetails = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let subtitle = presentation.groups.flatMap(\.tracks).first { $0.id == track.id }?.subtitle
                    try prepare(track: track, cover: presentation.overview.cover, subtitle: subtitle, startPlaying: false, mediaVersion: presentation.mediaVersion)
                    replaceQueue(items, title: work.displayTitle)
                }
            }
        } catch is CancellationError { }
        catch {
            // 自动恢复不可用时沿用空播放状态，不生成提示或重试入口；历史位置仍保留。
        }
        // 先恢复播放条；再补齐待听。该次已准备的音轨直接复用，不建立长期播放缓存。
        await restoreLaterTracks(context: context, preparedDetails: restoredDetails, placeholders: placeholders)
    }

    /// 主动选轨遵循全局续播设置；播放器的暂停／恢复保持当前播放位置。
    @discardableResult
    func play(track: Track, cover: URL?, subtitle: URL? = nil, queue newQueue: [PlaybackQueueItem]? = nil, mediaVersion: WorkMediaVersion? = nil,
              queueName: String? = nil) -> Bool {
        if !startingPendingItem { pendingPreparation?.cancel(); pendingPreparation = nil }
        error = nil
        offersInventoryCheck = false
        guard WorkVisibility.allows(track) else { error = "这条音轨已隐藏，请先调整作品或文件夹显示设置。"; return false }
        if resumesByDefault, currentTrack?.id == track.id, audioPlayer != nil {
            // 同一音轨续播不重新准备音频；字幕被补回／替换时独立更新。
            if selectedSubtitleFile != nil {
                if subtitleTask == nil { Task { await refreshSubtitlesIfNeeded() } }
            } else if let remote = OpenListFile.read(track.openListFile), subtitleTask == nil,
               remote != subtitleRemoteFile || subtitles.cues.isEmpty {
                loadSubtitles(url: nil, trackID: track.id)
            } else if let subtitle, subtitleURL != subtitle || (subtitles.cues.isEmpty && subtitleTask == nil) {
                loadSubtitles(url: subtitle, trackID: track.id)
            }
            let started = resume()
            if started, let newQueue, newQueue.contains(where: { $0.id == track.id }) { replaceQueue(newQueue, title: track.work?.displayTitle ?? "当前队列", queueName: queueName) }
            if started { removeFromLater(track) }
            return started
        }
        if track.openListFile != nil {
            return prepareOnline(track: track, cover: cover, newQueue: newQueue, queueName: queueName)
        }
        pause()
        do {
            try prepare(track: track, cover: cover, subtitle: subtitle, startPlaying: true,
                        mediaVersion: mediaVersion ?? newQueue?.first(where: { $0.id == track.id })?.mediaVersion)
            if let newQueue, newQueue.contains(where: { $0.id == track.id }) {
                replaceQueue(newQueue, title: track.work?.displayTitle ?? "当前队列", queueName: queueName)
            } else if !queue.contains(where: { $0.id == track.id }) {
                replaceQueue([PlaybackQueueItem(track: track, title: currentTrack?.title ?? "音轨",
                    groupTitle: "音轨", cover: cover, subtitle: subtitle)], title: track.work?.displayTitle ?? "当前队列")
            }
            savePosition()
            removeFromLater(track)
            return true
        } catch {
            self.error = "无法播放这条音轨。文件可能缺失或格式不受支持。\n\(error.localizedDescription)"
            return false
        }
    }

    private func replaceQueue(_ items: [PlaybackQueueItem], title: String, queueName: String? = nil) {
        let visible = items.filter { WorkVisibility.allows($0.track) }
        let ids = Set(visible.map(\.id))
        excludedQueueIDs = []; detachedPreviousID = nil; detachedNextID = nil
        sourceQueueIDs = ids
        let waiting = laterItems.filter { !ids.contains($0.id) }
        if shufflesQueue { shuffledQueueIDs = currentTrack.map { [$0.id] } ?? [] }
        queue = visible + waiting
        playingCollection = nil
        queueWorkID = queueName == nil ? items.first?.track.work?.id : nil
        queueTitle = queueName ?? title
        updateNowPlaying()
    }

    /// 显隐更改后移除本次队列中不可见项；若当前轨隐藏，先保存再停止。
    func applyVisibility() {
        if let storedTrack, !WorkVisibility.allows(storedTrack) {
            pause()
            subtitleTask?.cancel()
            audioPlayer?.onFinished = nil
            audioPlayer?.onConfigurationChange = nil
            audioPlayer = nil
            selectedSubtitleFile = nil
            self.storedTrack = nil
            currentTrack = nil
            currentTime = 0
            duration = 0
            setSubtitleSource(nil)
            subtitleMessage = "未找到字幕"
        }
        queue = queue.filter { WorkVisibility.allows($0.track) }
        let queuedIDs = Set(queue.map(\.id))
        queue.append(contentsOf: laterItems.filter { !queuedIDs.contains($0.id) && !excludedQueueIDs.contains($0.id) })
        updateNowPlaying()
    }

    func presentedWorkTitle(for track: PlayingTrack, showCode: Bool) -> String {
        guard showCode, let work = storedTrack?.work, work.id == track.workID else { return track.workTitle }
        return WorkSalesIdentityStore.identity(for: work)?.code ?? track.workTitle
    }

    /// 改名只更新文字快照，不重新准备音频或改变队列顺序。
    func refreshWorkTitle(for work: Work) {
        if let track = currentTrack, track.workID == work.id {
            currentTrack = PlayingTrack(id: track.id, workID: track.workID, title: track.title,
                workTitle: work.displayTitle, fileURL: track.fileURL, coverURL: track.coverURL)
        }
        if queueWorkID == work.id { queueTitle = work.displayTitle }
        updateNowPlaying()
    }

    /// 更新逐轨资料快照与锁屏文字，不中断播放。
    func refreshTrackTitle(for record: Track, tags: [String]? = nil) {
        func updated(_ item: PlaybackQueueItem) -> PlaybackQueueItem {
            guard item.id == record.id else { return item }
            return PlaybackQueueItem(track: item.track, title: record.displayTitle,
                groupTitle: item.groupTitle, cover: item.cover, subtitle: item.subtitle,
                mediaVersion: item.mediaVersion, tags: tags ?? item.tags)
        }
        queue = queue.map(updated)
        laterQueue = laterQueue.map(updated)
        if let track = currentTrack, track.id == record.id {
            currentTrack = PlayingTrack(id: track.id, workID: track.workID, title: record.displayTitle,
                workTitle: track.workTitle, fileURL: track.fileURL, coverURL: track.coverURL)
        }
        updateNowPlaying()
    }

    /// 先恢复标记与顺序，不读作品文件；启动中新增的待听自然追加在原记录之后。
    private func restoreLaterMarkers(context: ModelContext) -> [UUID: PlaybackQueueItem] {
        do {
            try Task.checkCancellation()
            let existing = Dictionary(laterQueue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var placeholders: [UUID: PlaybackQueueItem] = [:]
            var archivedCovers: [UUID: URL?] = [:]
            laterQueue = try LaterListeningStore.tracks(in: context).compactMap { track in
                guard !track.isDeleted, let work = track.work, !work.isDeleted else { return nil }
                // 同一作品只解码一次小引用，不在启动时扫描媒体目录。
                if archivedCovers[work.id] == nil {
                    let reference = WorkSummaryArchive.read(work.overviewArchive)?.coverImage
                    archivedCovers.updateValue(reference.flatMap { try? $0.url() }, forKey: work.id)
                }
                let fallback = laterFallback(for: track, cover: archivedCovers[work.id] ?? nil)
                if let item = existing[track.id] {
                    // 上次恢复可能中途取消；仍为文件名占位的项目继续补齐资料。
                    if sameDetails(item, fallback) { placeholders[track.id] = item }
                    return item
                }
                placeholders[track.id] = fallback
                return fallback
            }
            let queuedIDs = Set(queue.map(\.id))
            queue.append(contentsOf: laterItems.filter { !queuedIDs.contains($0.id) && !excludedQueueIDs.contains($0.id) })
            if currentTrack == nil, !queue.isEmpty { queueTitle = "稍后再听" }
            return placeholders
        } catch is CancellationError { return [:] }
        catch {
            self.error = "暂时无法读取稍后再听，已保存的记录仍保留。\n\(error.localizedDescription)"
            return [:]
        }
    }

    private func laterFallback(for track: Track, cover: URL?) -> PlaybackQueueItem {
        let path = track.relativePath as NSString
        let folder = path.deletingLastPathComponent
        return PlaybackQueueItem(track: track, title: (path.lastPathComponent as NSString).deletingPathExtension,
            groupTitle: folder.isEmpty ? "音轨" : folder, cover: cover, subtitle: nil)
    }

    private func sameDetails(_ first: PlaybackQueueItem, _ second: PlaybackQueueItem) -> Bool {
        first.id == second.id && first.title == second.title && first.groupTitle == second.groupTitle
            && first.cover == second.cover && first.subtitle == second.subtitle && first.tags == second.tags
    }

    /// 从持久音轨重新建立展示信息；缺失文件仍保留待听，点播时再提示失败。
    private func restoreLaterTracks(context: ModelContext, preparedDetails: [UUID: PlaybackQueueItem],
                                    placeholders: [UUID: PlaybackQueueItem]) async {
        do {
            try Task.checkCancellation()
            let tracks = try LaterListeningStore.tracks(in: context)
            var details = preparedDetails
            var byWork: [UUID: [Track]] = [:]
            for track in tracks where details[track.id] == nil {
                if let work = track.work, !work.isDeleted { byWork[work.id, default: []].append(track) }
            }
            for selected in byWork.values {
                try Task.checkCancellation()
                guard let work = selected.first?.work, !work.isDeleted else { continue }
                do {
                    let presentation = try await TrackStore.loadPresentation(for: work, context: context, selectedTracks: selected)
                    for item in PlaybackQueueItem.items(for: work, presentation: presentation, selectedTracks: selected) {
                        details[item.id] = item
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { /* 不因封面、字幕或目录读取失败而移除待听记录。 */ }
            }
            try Task.checkCancellation()
            // 读取期间可能已经添加或播放；以最新保存的标记为准，不覆盖用户操作。
            for item in laterQueue where item.track.laterPosition != nil {
                if let placeholder = placeholders[item.id], sameDetails(item, placeholder) { continue }
                details[item.id] = item
            }
            laterQueue = try LaterListeningStore.tracks(in: context).compactMap { track in
                guard !track.isDeleted, let work = track.work, !work.isDeleted else { return nil }
                if let item = details[track.id] { return item }
                return placeholders[track.id] ?? laterFallback(for: track, cover: nil)
            }
            // 原位补齐占位项的展示，不重排用户刚编辑的队列，也不恢复已取消的待听。
            queue = queue.compactMap { item in
                guard let placeholder = placeholders[item.id] else { return item }
                if item.track.laterPosition == nil, !sourceQueueIDs.contains(item.id), currentTrack?.id != item.id { return nil }
                if sameDetails(item, placeholder), let detail = details[item.id] { return detail }
                return item
            }
            let queuedIDs = Set(queue.map(\.id))
            queue.append(contentsOf: laterItems.filter { !queuedIDs.contains($0.id) && !excludedQueueIDs.contains($0.id) })
            if currentTrack == nil, !queue.isEmpty { queueTitle = "稍后再听" }
        } catch is CancellationError { }
        catch { self.error = "暂时无法读取稍后再听，已保存的记录仍保留。\n\(error.localizedDescription)" }
    }

    /// 沿用开始播放后移出待听的规则；只准备音轨和播放失败均不移除。
    private func removeFromLater(_ track: Track) {
        if pendingOrder.contains(where: { $0.kind == .work }) { playedPendingTracks.insert(track.id) }
        guard track.laterPosition != nil else { return }
        do {
            try LaterListeningStore.remove(track)
            laterQueue.removeAll { $0.id == track.id }
            savePending(orderedPending)
        } catch {
            self.error = "播放已开始，但未能更新稍后再听，请稍后重试。\n\(error.localizedDescription)"
        }
    }

    /// 先持久保存再追加队列；保存失败不显示已经添加，也不开始播放。
    @discardableResult func enqueueLater(_ item: PlaybackQueueItem) -> Bool {
        guard WorkVisibility.allows(item.track),
              item.track.laterPosition == nil else { return false }
        do { try LaterListeningStore.add(item.track) }
        catch {
            self.error = "未能保存稍后再听，请重试。\n\(error.localizedDescription)"
            return false
        }
        excludedQueueIDs.remove(item.id)
        // 已在普通队列里的音轨也能标记待听，移到末尾但不复制音轨。
        if item.id != currentTrack?.id {
            queue.removeAll { $0.id == item.id }
            queue.append(item)
        } else if !queue.contains(where: { $0.id == item.id }) {
            queue.append(item)
        }
        laterQueue.removeAll { $0.id == item.id }
        laterQueue.append(item)
        savePending(orderedPending)
        if currentTrack == nil { queueTitle = "稍后再听" }
        updateNowPlaying()
        return true
    }

    private func clearLaterMarker(_ item: PlaybackQueueItem) -> Bool {
        do { try LaterListeningStore.remove(item.track) }
        catch {
            self.error = "未能移出稍后再听，请重试。\n\(error.localizedDescription)"
            return false
        }
        laterQueue.removeAll { $0.id == item.id }
        savePending(orderedPending)
        return true
    }

    func moveCurrentTrackToPending(id: UUID, at index: Int, expectedIDs: [UUID]) {
        var pending = pendingItems.map(\.id)
        guard id != currentTrack?.id, pending == expectedIDs, !pending.contains(id),
              (0...pending.count).contains(index),
              let item = currentQueueItems.first(where: { $0.id == id }) else { return }
        let next = currentQueueItems.drop(while: { $0.id != id }).dropFirst().first?.id
        guard enqueueLater(item) else { return }
        if detachedNextID == id { detachedNextID = next }
        pending.insert(id, at: index)
        reorderPending(expectedIDs: expectedIDs + [id], orderedIDs: pending)
        updateNowPlaying()
    }

    /// 从待播区移入当前快照，保留当前播放进度和其他待播项的顺序。
    @discardableResult func movePendingTrack(id: UUID, intoCurrentAt index: Int, expectedIDs: [UUID]) -> Bool {
        var current = currentQueueItems
        guard id != currentTrack?.id, !expectedIDs.contains(id),
              current.map(\.id) == expectedIDs, (0...current.count).contains(index),
              let item = laterItems.first(where: { $0.id == id }) else { return false }
        current.insert(item, at: index)
        let visible = Set(current.map(\.id))
        let trailing = queue.filter { !visible.contains($0.id) }
        guard clearLaterMarker(item) else { return false }
        sourceQueueIDs.insert(id)
        excludedQueueIDs.remove(id)
        queue = current + trailing
        updateNowPlaying()
        return true
    }

    /// 手动取消待听；保存成功后才更新界面，不删除原音轨，也不打断当前播放。
    @discardableResult func removeLater(id: UUID) -> Bool {
        guard let item = laterQueue.first(where: { $0.id == id }), clearLaterMarker(item) else { return false }
        if !sourceQueueIDs.contains(id), currentTrack?.id != id {
            queue.removeAll { $0.id == id }
        }
        updateNowPlaying()
        return true
    }

    /// 单点音轨立即播放，插在原播放位置之后，保留其余音轨的顺序。
    func playSingleTrack(_ item: PlaybackQueueItem) -> Bool {
        if item.id == currentTrack?.id, queue.contains(where: { $0.id == item.id }) {
            return playQueueItem(id: item.id)
        }
        var items = currentQueueItems.filter { $0.id != item.id }
        let index = items.firstIndex { $0.id == currentTrack?.id }.map { $0 + 1 }
            ?? items.firstIndex { $0.id == detachedNextID }
            ?? 0
        items.insert(item, at: index)
        return play(track: item.track, cover: item.cover, subtitle: item.subtitle,
                    queue: items, queueName: items.count > 1 ? queueTitle : nil)
    }

    @discardableResult func playCollection(_ list: TrackCollection, items: [PlaybackQueueItem], startID: UUID? = nil) -> Bool {
        guard let first = startID.flatMap({ id in items.first { $0.id == id } }) ?? items.first else { return false }
        guard play(track: first.track, cover: first.cover, subtitle: first.subtitle, queue: items) else { return false }
        playingCollection = list
        queueWorkID = nil
        queueTitle = list.name
        savePosition()
        return true
    }

    var offersInventoryCheck = false

    private func missingMediaError() -> NSError {
        offersInventoryCheck = false
        return NSError(domain: "CherryPlay.Media", code: 1, userInfo: [NSLocalizedDescriptionKey: "这条音轨暂不可用。"] )
    }

    private func prepare(track: Track, cover: URL?, subtitle: URL?, startPlaying: Bool, fromBeginning: Bool = false, mediaVersion: WorkMediaVersion? = nil) throws {
        guard let work = track.work, !work.mediaDirectory.isEmpty, !track.relativePath.isEmpty else {
            throw missingMediaError()
        }
        offersInventoryCheck = false
        let root = try WorkFiles.url(for: work.mediaDirectory)
        let archive = WorkMetadataArchive.read(work.overviewArchive)
        let mappings = archive?.audioFilePaths ?? [:]
        let url = try WorkFiles.audioFileURL(path: track.relativePath, id: track.id, mappings: mappings, in: root)
        guard FileManager.default.fileExists(atPath: url.path) else { throw missingMediaError() }
        if let inventory = archive?.mediaAudioDurations {
            let physical = mappings[track.relativePath] ?? (url.path.hasPrefix(root.path + "/") ? String(url.path.dropFirst(root.path.count + 1)) : track.relativePath)
            guard inventory[physical] != nil else { throw missingMediaError() }
        }
        let candidate = EngineAudioPlayer()
        try candidate.prepare(url: url, presentsVideo: WorkFiles.videoExtensions.contains(url.pathExtension.lowercased()))
        // 队列可能保留旧目录字幕URL；已有显式对应时始终从当前真实音频定位字幕。
        let mapped = mappings[track.relativePath] != nil
        let originalSubtitle = archive?.subtitleOriginalPaths?[track.relativePath]
        let currentSubtitle = mapped || originalSubtitle != nil
            ? WorkPresentation.directSubtitle(for: url, originalPath: originalSubtitle ?? track.relativePath) : subtitle
        let version = mapped ? MediaContentChanges.shared.version(for: work.id) : mediaVersion
        try install(candidate, track: track, url: url, cover: cover, subtitle: currentSubtitle,
                    startPlaying: startPlaying, fromBeginning: fromBeginning, mediaVersion: version)
    }

    private func install(_ candidate: EngineAudioPlayer, track: Track, url: URL, cover: URL?, subtitle: URL?,
                         startPlaying: Bool, fromBeginning: Bool, mediaVersion: WorkMediaVersion?) throws {
        guard let work = track.work else { throw missingMediaError() }
        // 准备和激活会话期间先静音，确认实际输出后再决定音量。
        candidate.volume = 0
        let nextRate = rateSelection.rate(defaultRate: PlaybackDefaultPreferences.rate())
        candidate.rate = nextRate
        let saved = track.listeningPosition.isFinite ? track.listeningPosition : 0
        var position = fromBeginning || !resumesByDefault ? 0 : min(max(0, saved), candidate.duration)
        if startPlaying, position >= candidate.duration { position = 0 }
        try candidate.seek(to: position)
        if startPlaying {
            try activateSession()
            candidate.volume = isSpeakerMuted ? 0 : 1
            try candidate.play()
        }
        audioPlayer?.onFinished = nil
        audioPlayer?.onConfigurationChange = nil
        audioPlayer?.stop()
        audioPlayer = candidate
        playbackRate = nextRate
        candidate.onFinished = { [weak self, weak candidate] in
            guard let self, let candidate, self.audioPlayer === candidate else { return }
            self.audioDidFinishPlaying(candidate)
        }
        candidate.onConfigurationChange = { [weak self, weak candidate] in
            guard let self, let candidate, self.audioPlayer === candidate else { return }
            self.pause()
            do { try candidate.resetAfterConfigurationChange() }
            catch { self.error = "音频输出改变后未能准备播放，请重新点选音轨。" }
            self.applyOutputProtection()
            self.updateNowPlaying()
        }
        let isOnline = track.openListFile != nil
        candidate.onFailure = { [weak self, weak candidate] failure in
            guard let self, let candidate, self.audioPlayer === candidate else { return }
            self.pause()
            let message = isOnline ? "在线播放失败，播放已暂停。请检查 Mac 和网络连接后重试。" : "视频读取失败，播放已暂停。"
            self.error = message + "\n" + failure.localizedDescription
        }
        if storedTrack?.id != track.id { selectedSubtitleFile = nil }
        storedTrack = track
        preparedMediaVersion = mediaVersion
        hasStartedCurrentTrack = startPlaying
        if sessionPlayerStyle == nil {
            let initialStyle = UserDefaults.standard.string(forKey: PlaybackDefaultPreferences.playerStyleKey)
                .flatMap(PlayerStyle.init(rawValue:)) ?? .normal
            selectPlayerStyle(initialStyle)
        }
        currentTrack = PlayingTrack(id: track.id, workID: work.id,
            title: (track.relativePath as NSString).lastPathComponent.replacingOccurrences(of: "." + (track.relativePath as NSString).pathExtension, with: "", options: .backwards),
            workTitle: work.displayTitle, fileURL: url, coverURL: cover)
        duration = candidate.duration
        currentTime = position
        isPlaying = startPlaying
        if startPlaying { UserDefaults.standard.removeObject(forKey: Self.explicitlyStoppedKey) }
        if startPlaying { playbackCounter.begin(at: position, rate: playbackRate) }
        else { playbackCounter.stop() }
        applyOutputProtection()
        restorationMessage = nil
        loadSubtitles(url: subtitle, trackID: track.id)
        updateNowPlaying()
    }

    /// 点击播放才登录和取得签名地址。新请求／暂停／停止会取消旧准备，旧结果不能开始发声。
    @discardableResult private func prepareOnline(track: Track, cover: URL?, startPlaying: Bool = true,
        fromBeginning: Bool = false, newQueue: [PlaybackQueueItem]? = nil, queueName: String? = nil) -> Bool {
        guard let remote = OpenListFile.read(track.openListFile), track.openListAvailable,
              WorkVisibility.allows(track) else { error = "远端音轨不可用，请在作品中重新核对来源。"; return false }
        pause(); error = nil
        let identity = UUID(); remoteRequest = identity; preparingTrackID = track.id
        remotePreparation = Task {
            let candidate = EngineAudioPlayer()
            var accepted = false
            defer {
                if !accepted { candidate.stop() }
                if remoteRequest == identity { preparingTrackID = nil; remotePreparation = nil }
            }
            do {
                let connection = try remote.source.connection()
                let url = try await OpenListClient(connection: connection).fileURL(remote.entry)
                try Task.checkCancellation()
                try await withTaskCancellationHandler(operation: {
                    let ext = (remote.entry.name as NSString).pathExtension.lowercased()
                    try await candidate.prepareRemote(url: url, entry: remote.entry, connection: connection,
                                                      presentsVideo: WorkFiles.videoExtensions.contains(ext))
                }, onCancel: { Task { @MainActor in candidate.stop() } })
                try Task.checkCancellation()
                guard remoteRequest == identity, WorkVisibility.allows(track) else { return }
                try install(candidate, track: track, url: url, cover: cover, subtitle: nil,
                    startPlaying: startPlaying, fromBeginning: fromBeginning,
                    mediaVersion: track.work.map { MediaContentChanges.shared.version(for: $0.id) })
                accepted = true
                let durationChanged = track.duration != candidate.duration
                if durationChanged { track.duration = candidate.duration }
                if let newQueue { replaceQueue(newQueue, title: track.work?.displayTitle ?? "当前队列", queueName: queueName) }
                if startPlaying { savePosition(); removeFromLater(track) }
                if durationChanged, let work = track.work {
                    MediaContentChanges.shared.publish(work, kinds: .audio)
                }
            } catch is CancellationError { }
            catch let failure as URLError where failure.code == .cancelled { }
            catch {
                if remoteRequest == identity {
                    self.error = "未能在线播放，原有档案与收听位置保留。\n" + error.localizedDescription
                }
            }
        }
        return true
    }

    func clearPlaybackQueue() throws {
        if let modelContext {
            try LaterListeningStore.clear(in: modelContext)
        } else if !laterQueue.isEmpty {
            throw LaterListeningError.unavailable
        }

        pendingPreparation?.cancel()
        pendingPreparation = nil
        remoteRequest = UUID()
        remotePreparation?.cancel()
        remotePreparation = nil
        preparingTrackID = nil
        isBuffering = false
        laterQueue.removeAll()
        savePending([])
        playedPendingTracks.removeAll()
        pendingWorkCovers.removeAll()
        editQueue(expectedIDs: queue.map(\.id), orderedIDs: [])
        detachedPreviousID = nil
        detachedNextID = nil
        sourceQueueIDs.removeAll()
    }

    /// 只编辑当前快照；不改源列表、待听记录或正在播放的音频。
    @discardableResult func editQueue(expectedIDs: [UUID], orderedIDs: [UUID]) -> Bool {
        guard queue.map(\.id) == expectedIDs,
              Set(orderedIDs).count == orderedIDs.count,
              Set(orderedIDs).isSubset(of: Set(expectedIDs)) else { return false }
        let retained = Set(orderedIDs)
        if let currentIndex = queueIndex, let currentID = currentTrack?.id, !retained.contains(currentID) {
            detachedPreviousID = queue[..<currentIndex].last(where: { retained.contains($0.id) })?.id
            detachedNextID = queue.dropFirst(currentIndex + 1).first(where: { retained.contains($0.id) })?.id
        }
        if queueIndex == nil {
            if let id = detachedNextID, !retained.contains(id), let index = queue.firstIndex(where: { $0.id == id }) {
                detachedNextID = queue.dropFirst(index + 1).first(where: { retained.contains($0.id) })?.id
            }
            if let id = detachedPreviousID, !retained.contains(id), let index = queue.firstIndex(where: { $0.id == id }) {
                detachedPreviousID = queue[..<index].last(where: { retained.contains($0.id) })?.id
            }
        }
        let items = Dictionary(uniqueKeysWithValues: queue.map { ($0.id, $0) })
        excludedQueueIDs.formUnion(Set(expectedIDs).subtracting(retained))
        queue = orderedIDs.compactMap { items[$0] }
        updateNowPlaying()
        return true
    }

    func playPrevious() {
        guard let index = previousQueueIndex else { return }
        _ = selectQueueItem(at: index, startPlaying: isPlaying)
    }

    func playNext() {
        if let index = nextQueueIndex { _ = selectQueueItem(at: index, startPlaying: isPlaying) }
        else { advancePending() }
    }

    @discardableResult
    func playQueueItem(id: UUID) -> Bool {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return false }
        if resumesByDefault, id == currentTrack?.id {
            let started = resume()
            if started { removeFromLater(queue[index].track) }
            return started
        }
        return selectQueueItem(at: index, startPlaying: true)
    }

    /// 上下轨与自然衔接共用一次切换；失败保留旧轨与队列，不跳过文件继续发声。
    private func selectQueueItem(at index: Int, startPlaying: Bool, fromBeginning: Bool = false) -> Bool {
        guard queue.indices.contains(index) else { return false }
        let item = queue[index]
        guard WorkVisibility.allows(item.track) else { applyVisibility(); return false }
        if item.track.openListFile != nil {
            return prepareOnline(track: item.track, cover: item.cover, startPlaying: startPlaying, fromBeginning: fromBeginning)
        }
        pause()
        error = nil
        do {
            try prepare(track: item.track, cover: item.cover, subtitle: item.subtitle,
                        startPlaying: startPlaying, fromBeginning: fromBeginning, mediaVersion: item.mediaVersion)
            if startPlaying { removeFromLater(item.track) }
            savePosition()
            return true
        } catch {
            self.error = "无法切换到「\(item.title)」，播放已暂停。文件可能缺失或格式不受支持。\n\(error.localizedDescription)"
            return false
        }
    }

    func togglePlayback() {
        if isPlaying { pause() } else { _ = resume() }
    }

    func pause() {
        if !startingPendingItem { pendingPreparation?.cancel(); pendingPreparation = nil }
        remoteRequest = UUID(); remotePreparation?.cancel(); remotePreparation = nil; preparingTrackID = nil
        isBuffering = false
        collectPlaybackTime()
        playbackCounter.stop()
        audioPlayer?.pause()
        if isPlaying, let audioPlayer { currentTime = min(audioPlayer.currentTime, duration) }
        isPlaying = false
        savePosition()
        if audioPlayer != nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// 清理当前作品前保存进度并释放播放器持有的媒体；其他作品继续播放。
    func releaseMedia(for workID: UUID, message: String = "媒体已清理") throws {
        guard currentTrack?.workID == workID else { return }
        pause()
        // 若进度保存失败则中止清理，保留可继续播放的原文件与播放器。
        if let modelContext { try modelContext.save() }
        audioPlayer?.stop(); audioPlayer = nil
        subtitleTask?.cancel(); subtitleTask = nil; subtitleURL = nil; subtitleRemoteFile = nil; subtitleRequestID = UUID()
        selectedSubtitleFile = nil
        currentTrack = nil; storedTrack = nil
        currentTime = 0; duration = 0; hasStartedCurrentTrack = false
        setSubtitleSource(nil); subtitleMessage = message
        updateNowPlaying()
    }

    /// 远端同步会删除冗余身份；先结算并释放该作品的远端引用，避免队列访问已删除模型。
    func prepareOpenListSync(for work: Work) throws {
        if let id = preparingTrackID, work.tracks.contains(where: { $0.id == id }) {
            remoteRequest = UUID(); remotePreparation?.cancel(); remotePreparation = nil; preparingTrackID = nil
        }
        if currentTrack?.workID == work.id, storedTrack?.openListFile != nil {
            try releaseMedia(for: work.id, message: "在线目录已更新，请重新选择音轨")
        }
        func belongs(_ item: PlaybackQueueItem) -> Bool { item.track.work?.id == work.id && item.track.openListFile != nil }
        let ids = Set(queue.filter(belongs).map(\.id))
        queue.removeAll(where: belongs); laterQueue.removeAll(where: belongs)
        sourceQueueIDs.subtract(ids)
        updateNowPlaying()
    }

    func finishOpenListSync(context: ModelContext) {
        _ = restoreLaterMarkers(context: context)
    }

    func removeDeletedTrackFromQueue(_ id: UUID) {
        let ids = queue.map(\.id)
        editQueue(expectedIDs: ids, orderedIDs: ids.filter { $0 != id })
        laterQueue.removeAll { $0.id == id }
        sourceQueueIDs.remove(id)
    }

    /// 结束当前播放并跨启动保持播放条收起；持久化进度、统计和队列内容保留。
    func stopPlayback() {
        stopRevision &+= 1
        cancelSleepTimer()
        restorationMessage = nil
        offersInventoryCheck = false
        do {
            if let workID = currentTrack?.workID {
                try releaseMedia(for: workID, message: "未找到字幕")
            } else {
                // 当前轨尚在异步准备时也能明确停止，取消在途在线播放请求。
                pause()
            }
            UserDefaults.standard.set(true, forKey: Self.explicitlyStoppedKey)
            sessionPlayerStyle = nil
            sessionFullScreenPlayerStyle = nil
        } catch {
            self.error = "停止播放时未能保存收听位置，已暂停，请重试。\n\(error.localizedDescription)"
        }
    }
    func prepareLibraryReset() throws {
        stopPlayback()
        if let id = currentTrack?.workID { try releaseMedia(for: id) }
        queue.removeAll(); laterQueue.removeAll(); sourceQueueIDs.removeAll()
        savePending([]); playedPendingTracks.removeAll(); pendingWorkCovers.removeAll()
        modelContext = nil
        updateNowPlaying()
    }

    @discardableResult
    func resume() -> Bool {
        guard let audioPlayer else { return false }
        guard let storedTrack, WorkVisibility.allows(storedTrack) else { applyVisibility(); return false }
        if audioPlayer.hasFailed, storedTrack.openListFile != nil {
            return prepareOnline(track: storedTrack, cover: currentTrack?.coverURL)
        }
        if preparingTrackID != nil {
            remoteRequest = UUID(); remotePreparation?.cancel(); remotePreparation = nil; preparingTrackID = nil
        }
        error = nil
        offersInventoryCheck = false
        if let url = currentTrack?.fileURL, url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            pause()
            error = missingMediaError().localizedDescription
            return false
        }
        collectPlaybackTime()
        let startsPreparedTrack = !hasStartedCurrentTrack
        do {
            audioPlayer.volume = 0
            try activateSession()
            // 尚未开始的冷恢复／暂停切轨，以点击播放时的设置决定起点。
            if !hasStartedCurrentTrack {
                let saved = storedTrack.listeningPosition.isFinite ? storedTrack.listeningPosition : 0
                try audioPlayer.seek(to: resumesByDefault ? min(max(0, saved), duration) : 0)
            }
            if audioPlayer.currentTime >= duration { try audioPlayer.seek(to: 0) }
            try audioPlayer.play()
            UserDefaults.standard.removeObject(forKey: Self.explicitlyStoppedKey)
            hasStartedCurrentTrack = true
            playbackCounter.begin(at: audioPlayer.currentTime, rate: playbackRate)
            isPlaying = true
            refreshTime()
            savePosition()
            if startsPreparedTrack { removeFromLater(storedTrack) }
            return true
        } catch {
            pause()
            self.error = "未能开始播放。\n\(error.localizedDescription)"
            return false
        }
    }

    func seek(to seconds: Double) {
        guard let audioPlayer, seconds.isFinite else { return }
        collectPlaybackTime()
        let target = min(max(0, seconds), duration)
        hasStartedCurrentTrack = true
        do { try audioPlayer.seek(to: target) }
        catch {
            pause()
            self.error = "未能跳转到这个位置，请重新点选音轨。"
            return
        }
        currentTime = target
        seekRevision &+= 1
        if target >= duration { audioPlayer.pause(); isPlaying = false; playbackCounter.stop() }
        else if isPlaying { playbackCounter.begin(at: target, rate: playbackRate) }
        savePosition()
    }


    /// 更换时长从现在重新计时；不开始播放，也不修改队列或收听位置。
    func setSleepTimer(seconds: Double) {
        guard currentTrack != nil, seconds.isFinite, seconds > 0, seconds <= 24 * 60 * 60 else { return }
        stopsAtTrackEnd = false
        sleepDeadline = sleepClock.now.advanced(by: .seconds(seconds))
        sleepTimerRemaining = seconds
    }

    func stopAfterCurrentTrack() {
        guard currentTrack != nil else { return }
        cancelSleepTimer()
        stopsAtTrackEnd = true
    }

    func cancelSleepTimer() {
        stopsAtTrackEnd = false
        sleepDeadline = nil
        sleepTimerRemaining = nil
    }

    /// 使用连续时钟，系统休眠或暂挂后按原截止时间检查，不按计时器触发次数累加。
    func refreshSleepTimer() {
        guard let deadline = sleepDeadline else { return }
        let now = sleepClock.now
        if now >= deadline {
            cancelSleepTimer()
            pause()
        } else {
            let remaining = now.duration(to: deadline).components
            sleepTimerRemaining = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
        }
    }


    func setRepeatMode(single: Bool, list: Bool, shuffle: Bool = false) {
        repeatsCurrentTrack = single
        repeatsQueue = !single && list
        let wasShuffling = shufflesQueue
        shufflesQueue = !repeatsCurrentTrack && !repeatsQueue && shuffle
        if shufflesQueue, !wasShuffling {
            shuffledQueueIDs = currentTrack.map { [$0.id] } ?? []
            updateShuffleOrder()
        } else if !shufflesQueue {
            shuffledQueueIDs = []
        }
    }

    // 随机顺序独立于可编辑的列表，让上一轨和下一轨沿同一顺序移动。
    private func updateShuffleOrder() {
        guard shufflesQueue else { return }
        let ids = queue.map(\.id)
        let members = Set(ids)
        let currentID = currentTrack?.id
        let retained = shuffledQueueIDs.filter { $0 == currentID || members.contains($0) }
        let existing = Set(retained)
        let order = retained + ids.filter { !existing.contains($0) }.shuffled()
        if order != shuffledQueueIDs { shuffledQueueIDs = order }
    }

    private func shuffledQueueIndex(offset: Int, excluding: Set<UUID> = []) -> Int? {
        let position = shuffledQueueIDs.firstIndex { $0 == currentTrack?.id }
        guard position != nil || offset > 0 else { return nil }
        var candidate = (position ?? -1) + offset
        while shuffledQueueIDs.indices.contains(candidate) {
            let id = shuffledQueueIDs[candidate]
            if !excluding.contains(id), let index = queue.firstIndex(where: { $0.id == id }) { return index }
            candidate += offset
        }
        return nil
    }

    func setPlaybackRate(_ rate: Float) {
        guard rateSelection.select(rate) else { return }
        applyPlaybackRate(rate)
    }

    func setTemporaryPlaybackRate(_ rate: Float) {
        guard rateSelection.beginTemporary(rate) else { return }
        applyPlaybackRate(rate)
    }

    func restorePlaybackRate(afterTemporary rate: Float) {
        guard Self.supportedRates.contains(rate) else { return }
        rateSelection.endTemporary()
        applyPlaybackRate(rate)
    }

    private func applyPlaybackRate(_ rate: Float) {
        collectPlaybackTime()
        playbackRate = rate
        audioPlayer?.rate = rate
        if isPlaying, let audioPlayer { playbackCounter.begin(at: audioPlayer.currentTime, rate: rate) }
        updateNowPlaying()
    }

    struct MediaRefreshRequest: Equatable {
        let trackID: UUID?
        let version: WorkMediaVersion
        let prepared: WorkMediaVersion?
    }
    var mediaRefreshRequest: MediaRefreshRequest {
        MediaRefreshRequest(trackID: currentTrack?.id,
            version: currentTrack.map { MediaContentChanges.shared.version(for: $0.workID) } ?? WorkMediaVersion(), prepared: preparedMediaVersion)
    }

    /// 只更新当前轨所需的封面与字幕，不重建音频引擎、不改变播放位置或队列顺序。
    func refreshCurrentMediaIfNeeded() async {
        guard let track = storedTrack, let work = track.work, let context = modelContext,
              currentTrack?.id == track.id else { return }
        let version = MediaContentChanges.shared.version(for: work.id)
        guard preparedMediaVersion != version else { return }
        let unverified = preparedMediaVersion == nil
        let previous = preparedMediaVersion ?? WorkMediaVersion()
        let stop = stopRevision
        do {
            let presentation = try await TrackStore.loadPresentation(for: work, context: context, selectedTracks: [track])
            try Task.checkCancellation()
            guard currentTrack?.id == track.id, stopRevision == stop,
                  MediaContentChanges.shared.version(for: work.id) == version, WorkVisibility.allows(track) else { return }
            let imageChanged = unverified || previous.artwork != version.artwork
            let subtitlesChanged = unverified || previous.subtitles != version.subtitles
            let presentedTrack = presentation.groups.flatMap(\.tracks).first { $0.id == track.id }
            let subtitle = presentedTrack?.subtitle
            if imageChanged, let current = currentTrack {
                currentTrack = PlayingTrack(id: current.id, workID: current.workID, title: current.title,
                    workTitle: current.workTitle, fileURL: current.fileURL, coverURL: presentation.overview.cover)
            }
            func updated(_ item: PlaybackQueueItem) -> PlaybackQueueItem {
                guard item.track.work?.id == work.id else { return item }
                return PlaybackQueueItem(track: item.track, title: item.title, groupTitle: item.groupTitle,
                    cover: imageChanged ? presentation.overview.cover : item.cover,
                    subtitle: subtitlesChanged && item.id == track.id ? subtitle : item.subtitle,
                    mediaVersion: item.id == track.id ? version : item.mediaVersion,
                    tags: (item.id == track.id ? presentedTrack?.tags : nil) ?? item.tags)
            }
            queue = queue.map(updated); laterQueue = laterQueue.map(updated)
            preparedMediaVersion = version
            if subtitlesChanged && selectedSubtitleFile == nil && (track.openListFile == nil || OpenListFile.read(track.openListFile) != subtitleRemoteFile || subtitles.cues.isEmpty) {
                loadSubtitles(url: subtitle, trackID: track.id)
            }
            if imageChanged { updateNowPlaying() }
        } catch is CancellationError { }
        catch { /* 文件状态由库存核对处理，刷新失败保留当前播放和原记录。 */ }
    }

    /// 页面重进比较字幕文件版本；已加载的同路径字幕被替换也能更新。
    func refreshSubtitlesIfNeeded() async {
        refreshTime()
        await refreshCurrentMediaIfNeeded()
        guard subtitleTask == nil, let track = storedTrack, let work = track.work else { return }
        let trackID = track.id
        if let selectedSubtitleFile {
            if let current = MediaFileVersion(selectedSubtitleFile),
               current == subtitleFileVersion, !subtitles.cues.isEmpty { return }
            loadSubtitles(url: selectedSubtitleFile, trackID: trackID)
            return
        }
        if let remote = OpenListFile.read(track.openListFile) {
            if remote == subtitleRemoteFile, !subtitles.cues.isEmpty { return }
            loadSubtitles(url: nil, trackID: trackID)
            return
        }
        if let subtitleURL, let current = MediaFileVersion(subtitleURL) {
            if current == subtitleFileVersion, !subtitles.cues.isEmpty { return }
            loadSubtitles(url: subtitleURL, trackID: trackID)
            return
        }
        guard let modelContext else { return }
        let stop = stopRevision
        do {
            let presentation = try await TrackStore.loadPresentation(for: work, context: modelContext, selectedTracks: [track])
            try Task.checkCancellation()
            guard currentTrack?.id == trackID, stopRevision == stop, subtitleTask == nil, selectedSubtitleFile == nil else { return }
            let url = presentation.groups.flatMap(\.tracks).first { $0.id == trackID }?.subtitle
            loadSubtitles(url: url, trackID: trackID)
        } catch is CancellationError { }
        catch {
            guard currentTrack?.id == trackID, subtitleTask == nil, subtitles.cues.isEmpty else { return }
            subtitleMessage = "字幕暂不可用"
        }
    }

    struct CurrentWorkFiles {
        let subtitles: [URL]
        let documents: [URL]
        let directory: String
    }

    func currentWorkFiles(trackID: UUID) async throws -> CurrentWorkFiles? {
        guard let track = storedTrack, track.id == trackID, let work = track.work,
              let context = modelContext ?? track.modelContext else { return nil }
        let presentation = try await TrackStore.loadPresentation(for: work, context: context, selectedTracks: [track])
        try Task.checkCancellation()
        guard currentTrack?.id == trackID else { return nil }
        let matched = presentation.groups.flatMap(\.tracks).compactMap(\.subtitle)
        let subtitles = Set(presentation.subtitleFiles + matched + [selectedSubtitleFile].compactMap { $0 })
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let documents = WorkDocumentOrganization.read(work.documentOrganization)
            .visible(presentation.documents, root: work.mediaDirectory, archived: presentation.archivedDocumentPaths)
        return CurrentWorkFiles(subtitles: subtitles, documents: documents, directory: work.mediaDirectory)
    }

    nonisolated struct SubtitleEdit: Hashable, Sendable {
        let requestID: UUID
        let track: PlayingTrack
        let version: MediaFileVersion
        let cues: [SubtitleCue]
        let usesStartTimeOnly: Bool
        let startCueID: Int?

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.requestID == rhs.requestID }
        func hash(into hasher: inout Hasher) { hasher.combine(requestID) }
    }

    var subtitleTimingTrack: PlayingTrack? {
        guard let track = currentTrack, track.fileURL.isFileURL,
              let storedTrack, storedTrack.id == track.id, storedTrack.openListFile == nil,
              duration.isFinite, duration > 0 else { return nil }
        return track
    }

    private var subtitleTimingTrackID: UUID?

    func setSubtitleTimingTrack(_ id: UUID?) {
        subtitleTimingTrackID = id == subtitleTimingTrack?.id ? id : nil
    }

    func subtitleTimingPosition(trackID: UUID) -> Int? {
        guard subtitleTimingTrack?.id == trackID else { return nil }
        let position = isPlaying ? audioPlayer?.currentTime ?? currentTime : currentTime
        return SRTDocument.CueTiming.milliseconds(min(max(0, position), duration))
    }

    func saveNewSRT(for track: PlayingTrack, lines: [String], starts: [Int], end: Int) async throws {
        guard let current = subtitleTimingTrack, current.id == track.id, current.fileURL == track.fileURL,
              let limit = SRTDocument.CueTiming.milliseconds(duration), end <= limit else {
            throw SRTDocument.EditError.sourceChanged
        }
        let data = try await Task.detached(priority: .userInitiated) {
            try SRTDocument.makeSRT(lines: lines, starts: starts, end: end)
        }.value
        try await saveSubtitleFile(data, for: track, fileExtension: "srt")
    }

    func saveTranslatedSRT(_ data: Data, for track: PlayingTrack) async throws {
        try await saveSubtitleFile(data, for: track, fileExtension: "机翻简中.srt")
    }

    private func saveSubtitleFile(_ data: Data, for track: PlayingTrack, fileExtension: String) async throws {
        let audio = track.fileURL
        let destination = audio.deletingPathExtension().appendingPathExtension(fileExtension)
        guard subtitleTimingTrack?.id == track.id, subtitleTimingTrack?.fileURL == audio else {
            throw SRTDocument.EditError.sourceChanged
        }
        try await Task.detached(priority: .userInitiated) {
            let opened = audio.startAccessingSecurityScopedResource()
            defer { if opened { audio.stopAccessingSecurityScopedResource() } }
            let coordinator = NSFileCoordinator()
            var error: NSError?
            var result: Result<Void, any Error>?
            coordinator.coordinate(writingItemAt: destination, options: [], error: &error) { target in
                result = Result {
                    let temporary = target.deletingLastPathComponent().appendingPathComponent(".subtitle-" + UUID().uuidString)
                    let files = FileManager.default
                    try data.write(to: temporary, options: .withoutOverwriting)
                    defer { try? files.removeItem(at: temporary) }
                    try files.moveItem(at: temporary, to: target)
                }
            }
            if let error { throw error }
            guard let result else { throw SRTDocument.EditError.sourceChanged }
            try result.get()
        }.value
        await selectSubtitleFile(destination, trackID: track.id)
    }

    var canEditSubtitles: Bool {
        guard subtitleTimingTrack != nil, subtitleFileVersion != nil, let url = subtitleURL, url.isFileURL else {
            return false
        }
        return SRTDocument.editableExtensions.contains(url.pathExtension.lowercased())
    }

    func isCurrentSubtitleEdit(_ edit: SubtitleEdit) -> Bool {
        subtitleTimingTrack?.id == edit.track.id && subtitleTimingTrack?.fileURL == edit.track.fileURL
            && subtitleRequestID == edit.requestID && subtitleFileVersion == edit.version
    }

    func beginSubtitleEdit() -> SubtitleEdit? {
        guard canEditSubtitles, let track = subtitleTimingTrack, let version = subtitleFileVersion, let url = subtitleURL else { return nil }
        if isPlaying { pause() }
        let index = originalSubtitles.readingIndex(at: currentTime, currentCueID: currentSubtitle?.id)
        return SubtitleEdit(requestID: subtitleRequestID, track: track, version: version, cues: originalSubtitles.cues,
                            usesStartTimeOnly: url.pathExtension.lowercased() == "lrc", startCueID: index.map { originalSubtitles.cues[$0].id })
    }

    func saveSubtitles(_ edit: SubtitleEdit, replacements: [Int: String],
                      timings: [Int: SRTDocument.CueTiming], deletions: Set<Int>,
                      insertions: [SRTDocument.CueInsertion]) async throws {
        guard canEditSubtitles, edit.requestID == subtitleRequestID, let url = subtitleURL, edit.version == subtitleFileVersion else {
            throw SRTDocument.EditError.sourceChanged
        }
        guard !replacements.isEmpty || !timings.isEmpty || !deletions.isEmpty || !insertions.isEmpty else { return }
        let version = edit.version
        let (document, writtenVersion) = try await Task.detached(priority: .userInitiated) {
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let coordinator = NSFileCoordinator()
            var error: NSError?
            var result: Result<(SRTDocument, MediaFileVersion?), any Error>?
            coordinator.coordinate(writingItemAt: url, options: [], error: &error) { location in
                result = Result {
                    guard MediaFileVersion(location) == version else { throw SRTDocument.EditError.sourceChanged }
                    guard version.bytes <= 10 * 1024 * 1024 else { throw SRTDocument.EditError.unsupported }
                    let (data, document) = try SRTDocument.applyingEdits(
                        to: Data(contentsOf: location), format: url.pathExtension.lowercased(),
                        originalCues: edit.cues, replacements: replacements, timings: timings,
                        deletions: deletions, insertions: insertions
                    )
                    guard MediaFileVersion(location) == version else { throw SRTDocument.EditError.sourceChanged }
                    try data.write(to: location, options: .atomic)
                    return (document, MediaFileVersion(location))
                }
            }
            if let error { throw error }
            guard let result else { throw SRTDocument.EditError.sourceChanged }
            return try result.get()
        }.value
        guard edit.requestID == subtitleRequestID else { return }
        subtitleFileVersion = writtenVersion
        subtitleMessage = document.cues.isEmpty ? "字幕暂无内容" : nil
        setSubtitleSource(document)
    }

    func selectSubtitleFile(_ url: URL?, trackID: UUID) async {
        guard currentTrack?.id == trackID, selectedSubtitleFile != url else { return }
        if let url {
            selectedSubtitleFile = url
            loadSubtitles(url: url, trackID: trackID)
        } else {
            selectedSubtitleFile = nil
            loadSubtitles(url: nil, trackID: trackID)
            if subtitleTask == nil { await refreshSubtitlesIfNeeded() }
        }
    }

    private func loadSubtitles(url: URL?, trackID: UUID) {
        let url = selectedSubtitleFile ?? url
        subtitleTask?.cancel()
        subtitleTask = nil
        subtitleURL = url
        subtitleFileVersion = nil
        let requestID = UUID()
        subtitleRequestID = requestID
        setSubtitleSource(nil)
        subtitleRemoteFile = selectedSubtitleFile == nil && storedTrack?.id == trackID ? OpenListFile.read(storedTrack?.openListFile) : nil
        if let remote = subtitleRemoteFile {
            subtitleMessage = "正在读取字幕…"
            subtitleTask = Task { [weak self] in
                do {
                    let connection = try remote.source.connection()
                    let content = try await OpenListClient(connection: connection).subtitleContent(for: remote)
                    let document = content?.document
                    guard !Task.isCancelled, let self, self.currentTrack?.id == trackID, self.subtitleRequestID == requestID else { return }
                    if let entry = content?.entry, entry != remote.subtitle,
                       let track = self.storedTrack, OpenListFile.read(track.openListFile) == remote,
                       let context = self.modelContext ?? track.modelContext {
                        var resolved = remote; resolved.subtitle = entry
                        let previous = track.openListFile
                        do {
                            track.openListFile = try JSONEncoder().encode(resolved)
                            try context.save()
                            self.subtitleRemoteFile = resolved
                            if let work = track.work { MediaContentChanges.shared.publish(work, kinds: .subtitles) }
                        } catch { track.openListFile = previous }
                    }
                    self.setSubtitleSource(document)
                    self.subtitleMessage = document == nil ? "未找到字幕" : (document?.cues.isEmpty == false ? nil : "字幕暂不可用")
                    self.subtitleTask = nil
                } catch {
                    guard !Task.isCancelled, let self, self.currentTrack?.id == trackID, self.subtitleRequestID == requestID else { return }
                    self.subtitleMessage = "字幕暂不可用"; self.subtitleTask = nil
                }
            }
            return
        }
        guard let url else { subtitleMessage = "未找到字幕"; return }
        subtitleMessage = "正在读取字幕…"
        subtitleTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                let before = MediaFileVersion(url)
                let document = try? SRTDocument.load(url: url)
                return before == MediaFileVersion(url) ? (document, before) : (nil, nil)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, self.currentTrack?.id == trackID,
                  self.subtitleRequestID == requestID else { return }
            self.setSubtitleSource(loaded.0)
            self.subtitleFileVersion = loaded.0 == nil ? nil : loaded.1
            self.subtitleMessage = loaded.0.map { $0.cues.isEmpty ? "字幕暂无内容" : nil } ?? "字幕暂不可用"
            self.subtitleTask = nil
        }
    }

    /// 只调整本 App 播放器音量，不修改系统音量；设置改变不自动开始播放。
    func applyOutputProtection() {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        let muted = Self.shouldMuteOutput(ports, protectionEnabled: protectsSpeaker)
        if isSpeakerMuted != muted { isSpeakerMuted = muted }
        let volume: Float = muted ? 0 : 1
        if audioPlayer?.volume != volume { audioPlayer?.volume = volume }
    }

    private func handleRouteChange(reason: UInt?) {
        applyOutputProtection()
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            // 不论静音保护是否开启，拔线或蓝牙断开都保存位置并暂停。
            pause()
        }
    }

    func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        applyOutputProtection()
    }

    /// 进入后台也继续播放；先同步进度、保护、睡眠计时与系统播放信息。
    func handleSceneChange() {
        refreshTime()
        applyOutputProtection()
        savePosition()
    }

    func updateNowPlaying() {
        audioPlayer?.tracePlaybackClock()
        nowPlaying?.update(hasStarted: hasStartedCurrentTrack, isAvailable: audioPlayer != nil)
        lastNowPlayingUpdate = Date()
    }

    private func refreshTime() {
        refreshSleepTimer()
        guard let audioPlayer else { return }
        applyOutputProtection()
        isBuffering = isPlaying && audioPlayer.isBuffering
        // 自然结束后保留终点，避免结束后时间归零使页面看起来像已重播。
        if isPlaying {
            currentTime = min(audioPlayer.currentTime, duration)
            if Date().timeIntervalSince(lastSaveTime) >= 5 { savePosition() }
            if Date().timeIntervalSince(lastNowPlayingUpdate) >= 1 { updateNowPlaying() }
        }
    }

    private func collectPlaybackTime(endedSuccessfully: Bool = false) {
        guard isPlaying, let storedTrack, !storedTrack.isDeleted, let audioPlayer else { return }
        guard endedSuccessfully || audioPlayer.isRendering else { playbackCounter.begin(at: audioPlayer.currentTime, rate: playbackRate); return }
        let position = endedSuccessfully ? duration : audioPlayer.currentTime
        let increment = playbackCounter.consume(at: position)
        let current = storedTrack.playbackSeconds.isFinite ? max(0, storedTrack.playbackSeconds) : 0
        if increment > 0 {
            storedTrack.playbackSeconds = current + increment
            storedTrack.listeningDays = ListeningHistory.adding(increment, endingAt: Date(), to: storedTrack.listeningDays)
        }
    }

    /// 明确保存而不只依赖 SwiftData 自动保存；失败不回滚其他用户整理数据。
    private func savePosition() {
        // 时钟仍每0.25秒刷新；统计只在原保存周期或主动播放操作边界结算。
        collectPlaybackTime()
        defer { updateNowPlaying() }
        guard hasStartedCurrentTrack, let modelContext, let storedTrack, currentTime.isFinite else { return }
        storedTrack.listeningPosition = min(max(0, currentTime), duration)
        storedTrack.lastListenedAt = Date()
        if let list = playingCollection, !list.isDeleted,
           list.items.contains(where: { $0.track?.id == storedTrack.id }) { list.lastListenedAt = Date() }
        lastSaveTime = Date()
        do {
            try modelContext.save()
            reportedSaveFailure = false
        } catch {
            if !reportedSaveFailure {
                self.error = "收听位置未能保存，下次打开可能恢复到较早的位置。\n\(error.localizedDescription)"
                reportedSaveFailure = true
            }
        }
    }

    private func audioDidFinishPlaying(_ current: EngineAudioPlayer) {
        collectPlaybackTime(endedSuccessfully: true)
        playbackCounter.stop()
        applyVisibility()
        guard audioPlayer === current else { return }
        refreshSleepTimer()
        let stopAtEnd = stopsAtTrackEnd
        if stopAtEnd { cancelSleepTimer() }
        let shouldAdvance = isPlaying && !stopAtEnd && (subtitleTimingTrackID == nil || subtitleTimingTrackID != currentTrack?.id)
        isPlaying = false
        currentTime = duration
        savePosition()
        if shouldAdvance, repeatsCurrentTrack {
            _ = resume()
        } else if shouldAdvance, let index = nextQueueIndex {
            _ = selectQueueItem(at: index, startPlaying: true, fromBeginning: true)
        } else if shouldAdvance, repeatsQueue, let first = currentQueueItems.first,
                  let index = queue.firstIndex(where: { $0.id == first.id }) {
            _ = selectQueueItem(at: index, startPlaying: true, fromBeginning: true)
        } else if shouldAdvance, hasPendingItems {
            advancePending()
        } else {
            current.pause()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

}
