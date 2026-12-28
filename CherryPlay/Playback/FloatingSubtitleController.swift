import AVKit
import Observation
import SwiftUI
import UIKit

struct FloatingSubtitleStyle: Equatable {
    enum Width { case wide, compact }

    let width: Width
    var centered = false

    static let wide = Self(width: .wide)
    static let compact = Self(width: .compact)

    var defaultFontSize: CGFloat { width == .compact ? 30 : 34 }

    var frameSize: CGSize {
        CGSize(width: 640, height: width == .wide ? 272 : 160)
    }
}

/// 只绘制字幕；所有播放操作仍交给共用播放器，避免创建第二份音频。
@MainActor @Observable
final class FloatingSubtitleController: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    private(set) var displayLayer = FloatingSubtitleController.makeDisplayLayer()

    private static func makeDisplayLayer() -> AVSampleBufferDisplayLayer {
        let layer = AVSampleBufferDisplayLayer()
        // 字幕借用视频层呈现，但音声播放不应因此阻止系统自动锁屏。
        layer.preventsDisplaySleepDuringVideoPlayback = false
        return layer
    }
    var possible: Bool { pip?.isPictureInPicturePossible == true }
    private(set) var active = false
    private(set) var requested = false
    var enabled: Bool { requested || active }
    var message: String?
    @ObservationIgnored private weak var player: PlaybackStore?
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var possibilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var frameReadinessObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastFrameAt = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timebase: CMTimebase?
    private struct SubtitleFrameText: Equatable {
        var text: String
        var previous: String?
        var next: String?
        let isCurrent: Bool
    }
    @ObservationIgnored private var lastSubtitle: SubtitleFrameText?
    @ObservationIgnored private var lastTrackTitle: String?
    @ObservationIgnored private var lastPosition = -1.0
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var lastReportedPlaying: Bool?
    @ObservationIgnored private var activatedSessionWhilePaused = false
    @ObservationIgnored private var requestedAt: Date?
    @ObservationIgnored private var restore: (() -> Void)?
    private struct CoverSource: Equatable {
        let url: URL
        let revision: UInt64?
    }
    @ObservationIgnored private var coverSource: CoverSource?
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    @ObservationIgnored private var backdrop: CGImage?
    private(set) var layoutStyle: FloatingSubtitleStyle = .wide

    func prepare(player: PlaybackStore, restore: @escaping () -> Void) {
        self.player = player
        self.restore = restore
    }

    /// 仅在用户主动开启时创建视频时钟与画中画，普通音声播放不启用视频链路。
    private func preparePictureInPicture() {
        guard pip == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        displayLayer = Self.makeDisplayLayer()
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        displayLayer.controlTimebase = timebase
        displayLayer.videoGravity = .resizeAspect
        displayLayer.isOpaque = true
        displayLayer.backgroundColor = UIColor(red: 0.12, green: 0.10, blue: 0.13, alpha: 1).cgColor
        pip = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self))
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        possibilityObservation = pip?.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.startIfPossible() }
        }
        if #available(iOS 17.4, *) {
            frameReadinessObservation = displayLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.startIfPossible() }
            }
        }
        let refreshTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.enabled else { return }
                self.update()
            }
        }
        timer = refreshTimer
        RunLoop.main.add(refreshTimer, forMode: .common)
    }

    func setStyle(_ style: FloatingSubtitleStyle?) {
        guard let style else {
            if requested { stop() }
            return
        }
        guard !enabled else { return }
        layoutStyle = style
        guard let player, player.currentTrack != nil else { message = "请先选择带字幕的音轨。"; return }
        preparePictureInPicture()
        guard pip != nil else { message = "当前设备不支持画中画，请在真机上检查。"; return }
        if !player.isPlaying {
            do {
                try player.activateSession()
                activatedSessionWhilePaused = true
            } catch {
                resetPictureInPicture()
                message = "播放会话启用失败。\(Self.errorDetails(error))"
                return
            }
        }
        message = nil
        requested = true
        requestedAt = Date()
        update(forceFrame: true)
    }

    private var firstFrameReady: Bool {
        if #available(iOS 17.4, *) { return displayLayer.isReadyForDisplay }
        return displayLayer.status == .rendering
    }

    private func startIfPossible() {
        guard requested, !starting, !active, displayLayer.superlayer != nil, firstFrameReady,
              let pip, pip.isPictureInPicturePossible else { return }
        starting = true
        pip.startPictureInPicture()
    }

    func stop() {
        requested = false
        requestedAt = nil
        if active {
            pip?.stopPictureInPicture()
        } else {
            resetPictureInPicture()
        }
    }

    private func clearFrame() {
        if let timebase { CMTimebaseSetRate(timebase, rate: 0) }
        displayLayer.flushAndRemoveImage()
        lastSubtitle = nil
        lastPosition = -1
        lastFrameAt = .distantPast
    }

    private func resetPictureInPicture(stopSession: Bool = true) {
        possibilityObservation = nil
        frameReadinessObservation = nil
        pip?.delegate = nil
        if stopSession, let pip, pip.isPictureInPictureActive || starting {
            pip.stopPictureInPicture()
        }
        timer?.invalidate()
        timer = nil
        pip = nil
        active = false
        requested = false
        starting = false
        lastReportedPlaying = nil
        requestedAt = nil
        updateBackdrop(for: nil)
        clearFrame()
        displayLayer.controlTimebase = nil
        timebase = nil
        if activatedSessionWhilePaused, player?.isPlaying != true {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        activatedSessionWhilePaused = false
    }

    func close() {
        resetPictureInPicture()
        player = nil
        restore = nil
    }

    private func updateBackdrop(for source: CoverSource?) {
        guard source != coverSource else { return }
        coverTask?.cancel()
        coverTask = nil
        coverSource = source
        backdrop = nil
        lastSubtitle = nil
        guard let source else { return }
        let style = layoutStyle
        coverTask = Task { [weak self] in
            let image = await Self.makeBackdrop(coverURL: source.url, style: style)
            guard !Task.isCancelled, let self, self.coverSource == source else { return }
            self.backdrop = image
            self.coverTask = nil
            self.update(forceFrame: true)
        }
    }

    static func makeBackdrop(coverURL: URL, style: FloatingSubtitleStyle) async -> CGImage? {
        guard let request = ArtworkThumbnailRequest(url: coverURL, maximumPixels: 768),
              let artwork = await ArtworkThumbnailCache.load(request), !Task.isCancelled else { return nil }
        let frameSize = style.frameSize
        let blurRadius: CGFloat = 8
        let bleed = blurRadius * 6
        let renderer = ImageRenderer(content:
            ZStack {
                Color(red: 0.22, green: 0.20, blue: 0.24)
                Image(decorative: artwork.image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: frameSize.width + bleed, height: frameSize.height + bleed)
                    .clipped()
                    .blur(radius: blurRadius)
                    .opacity(0.72)
                    .frame(width: frameSize.width, height: frameSize.height)
            }
            .frame(width: frameSize.width, height: frameSize.height)
            .clipped()
            .overlay {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .black.opacity(0.34), location: style.width == .wide ? 0.58 : 0.50),
                    .init(color: .black.opacity(0.20), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        )
        renderer.isOpaque = true
        return renderer.cgImage
    }

    func update(forceFrame: Bool = false) {
        guard requested, let player else { return }
        // 未开启悬浮字幕时不向常驻图层送帧；停止音轨后立即清除视频画面与时钟。
        // 必须在后面的“字幕未变化”提前返回之前处理停止。
        guard let track = player.currentTrack else { stop(); return }
        let coverURL = UserDefaults.standard.bool(forKey: ArtworkPrivacy.key) ? nil : track.coverURL
        updateBackdrop(for: coverURL.map {
            CoverSource(url: $0, revision: player.artworkSourceRequest?.mediaRevision)
        })
        if !active, let requestedAt, Date().timeIntervalSince(requestedAt) > 8 {
            let stage: String
            if let error = displayLayer.error {
                stage = "字幕显示层报错。\(Self.errorDetails(error))"
            } else if starting {
                stage = "已请求开启画中画，但系统未返回启动结果。"
            } else if lastSubtitle == nil {
                stage = "未能生成字幕首帧。"
            } else if !firstFrameReady {
                stage = "字幕帧已提交，但显示层未确认首帧就绪。"
            } else {
                stage = "字幕首帧已就绪，但系统未允许开启画中画。"
            }
            failToStart(stage)
            return
        }
        let position = max(0, player.currentTime)
        if let timebase {
            // 暂停时仅让字幕渲染时钟在启动阶段向前走，避免在 AVKit 接管期间反复重设时钟。
            if !starting || player.isPlaying {
                CMTimebaseSetTime(timebase, time: CMTime(seconds: position, preferredTimescale: 600))
            }
            let rate = player.isPlaying ? Double(player.playbackRate) : (active ? 0 : 1)
            if CMTimebaseGetRate(timebase) != rate {
                CMTimebaseSetRate(timebase, rate: rate)
            }
        }
        if lastReportedPlaying != player.isPlaying {
            lastReportedPlaying = player.isPlaying
            pip?.invalidatePlaybackState()
        }
        let cue = player.currentSubtitle
        var subtitle = SubtitleFrameText(text: cue?.text ?? player.subtitleMessage ?? "…", isCurrent: cue != nil)
        if layoutStyle.width == .wide,
           let index = player.subtitles.readingIndex(at: position, currentCueID: cue?.id) {
            let cues = player.subtitles.cues
            subtitle.text = cues[index].text
            if index > 0 { subtitle.previous = cues[index - 1].text }
            if index + 1 < cues.count { subtitle.next = cues[index + 1].text }
        }
        // 定位后清除已排队的旧画面，暂停时也能立即显示新句子。
        if lastPosition >= 0, position < lastPosition || position - lastPosition > 2 {
            displayLayer.flushAndRemoveImage()
            lastSubtitle = nil
        }
        lastPosition = position
        // 画中画切换／恢复可能丢失静态画面，同句也以低频补送，暂停时同样有效。
        let needsRefresh = Date().timeIntervalSince(lastFrameAt) >= 1
        if forceFrame || needsRefresh || subtitle != lastSubtitle || track.title != lastTrackTitle || displayLayer.status == .failed {
            if displayLayer.status == .failed { displayLayer.flush(); lastSubtitle = nil }
            let framePosition = starting && !player.isPlaying ? (timebase.map { CMTimebaseGetTime($0).seconds } ?? position) : position
            if let sample = Self.makeFrame(text: subtitle.text, position: framePosition, glows: subtitle.isCurrent,
                                           backdrop: backdrop, trackTitle: track.title,
                                           style: layoutStyle, previousText: subtitle.previous, nextText: subtitle.next) {
                displayLayer.enqueue(sample)
                lastSubtitle = subtitle
                lastTrackTitle = track.title
                lastFrameAt = Date()
            }
        }
        startIfPossible()
    }

    private func failToStart(_ reason: String) {
        let elapsed = requestedAt.map { Int(Date().timeIntervalSince($0) * 1_000) } ?? 0
        let frame = firstFrameReady ? "就绪" : "未就绪"
        let availability = possible ? "可用" : "不可用"
        let playback = player?.isPlaying == true ? "播放中" : "暂停"
        resetPictureInPicture(stopSession: starting)
        message = "\(reason)\n首帧 \(frame) · 画中画 \(availability) · \(playback) · \(elapsed) ms"
    }

    private static func errorDetails(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription)（\(error.domain) \(error.code)）"
    }

    static func makeFrame(text: String, position: Double, glows: Bool = true,
                          backdrop: CGImage? = nil, trackTitle: String? = nil,
                          style: FloatingSubtitleStyle = .wide,
                          previousText: String? = nil, nextText: String? = nil) -> CMSampleBuffer? {
        let frameSize = style.frameSize
        let width = Int(frameSize.width), height = Int(frameSize.height)
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true,
             kCVPixelBufferCGBitmapContextCompatibilityKey: true,
             // 原生显示层要求未压缩帧使用IOSurface，普通内存帧在设备上可能无法显示。
             kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary,
            &buffer) == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(UIColor(red: 0.12, green: 0.10, blue: 0.13, alpha: 1).cgColor)
        let bounds = CGRect(origin: .zero, size: frameSize)
        if let backdrop {
            context.draw(backdrop, in: bounds)
        } else {
            let colors = [
                UIColor(red: 0.19, green: 0.15, blue: 0.23, alpha: 1).cgColor,
                UIColor(red: 0.10, green: 0.09, blue: 0.14, alpha: 1).cgColor
            ]
            if let gradient = CGGradient(colorsSpace: context.colorSpace, colors: colors as CFArray, locations: nil) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY),
                                           end: CGPoint(x: bounds.maxX, y: 0), options: [])
            } else {
                context.fill(bounds)
            }
        }
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.centered ? .center : .left
        paragraph.lineBreakMode = .byWordWrapping
        var size = style.defaultFontSize
        let inset: CGFloat = 30
        let bottomInset: CGFloat = style.width == .compact ? 12 : 24
        let textWidth = frameSize.width - inset * 2
        let title = trackTitle?.split(whereSeparator: \.isNewline).joined(separator: " ")
        var subtitleTop = bottomInset
        if style.width == .wide, let title, !title.isEmpty {
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(in: CGRect(x: inset, y: 20, width: textWidth, height: 30),
                withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .medium),
                                 .foregroundColor: UIColor.white.withAlphaComponent(0.74),
                                 .paragraphStyle: titleStyle])
            subtitleTop = 58
        }
        let subtitleBottom = frameSize.height - bottomInset
        let area = CGSize(width: textWidth, height: subtitleBottom - subtitleTop)
        var attributes: [NSAttributedString.Key: Any] = [:]
        var measured: CGRect = .zero
        let subtitle = style.width == .compact ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
        var layout = SubtitleLineLayout(text: subtitle)
        repeat {
            let font = UIFont.systemFont(ofSize: size, weight: glows ? .semibold : .medium)
            paragraph.lineSpacing = size * 0.10
            layout = SubtitleLineLayout.fitting(subtitle, font: font, width: area.width)
            attributes = [.font: font, .foregroundColor: UIColor.white.withAlphaComponent(glows ? 1 : 0.72),
                          .paragraphStyle: paragraph, .kern: layout.kerning]
            measured = (layout.text as NSString).boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
            if measured.height <= area.height || size <= 18 { break }
            size -= 2
        } while true
        let textHeight = min(area.height, ceil(measured.height))
        if glows, backdrop == nil {
            let glow = NSShadow()
            glow.shadowColor = UIColor(AppTheme.night.subtitleGlowColor.opacity(AppTheme.night.subtitleGlowOpacity))
            glow.shadowBlurRadius = AppTheme.night.subtitleGlowRadius * 1.5
            attributes[.shadow] = glow
        } else if glows {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.62)
            shadow.shadowBlurRadius = 5
            shadow.shadowOffset = CGSize(width: 0, height: 1)
            attributes[.shadow] = shadow
        }
        var textTop = subtitleTop + (area.height - textHeight) / 2
        if style.width == .wide, previousText != nil || nextText != nil {
            let neighborFont = UIFont.systemFont(ofSize: min(26, max(18, size * 0.72)), weight: .medium)
            let lineHeight = ceil(neighborFont.lineHeight)
            let gap: CGFloat = 8
            let neighborStyle = NSMutableParagraphStyle()
            neighborStyle.alignment = paragraph.alignment
            neighborStyle.lineBreakMode = .byWordWrapping
            let neighborShadow = NSShadow()
            neighborShadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
            neighborShadow.shadowBlurRadius = 4
            let neighborAttributes: [NSAttributedString.Key: Any] = [
                .font: neighborFont, .foregroundColor: UIColor.white.withAlphaComponent(0.52),
                .paragraphStyle: neighborStyle, .shadow: neighborShadow
            ]
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            let measuringSize = CGSize(width: textWidth, height: .greatestFiniteMagnitude)
            let previous = (previousText ?? "") as NSString
            let next = (nextText ?? "") as NSString
            let previousLines = Int(ceil(previous.boundingRect(with: measuringSize, options: options,
                                                              attributes: neighborAttributes, context: nil).height / lineHeight))
            let nextLines = Int(ceil(next.boundingRect(with: measuringSize, options: options,
                                                      attributes: neighborAttributes, context: nil).height / lineHeight))
            let spareHeight = area.height - textHeight
            let canShowBoth = previousLines > 0 && nextLines > 0 && spareHeight >= 2 * (lineHeight + gap)
            let reservedGaps: CGFloat = canShowBoth ? 2 * gap : gap
            let availableLines = Int(max(0, floor((spareHeight - reservedGaps) / lineHeight)))
            let previousCount = canShowBoth
                ? min(previousLines, max(availableLines / 2, availableLines - nextLines))
                : (nextLines == 0 ? min(previousLines, availableLines) : 0)
            let nextCount = min(nextLines, availableLines - previousCount)
            let previousHeight = CGFloat(previousCount) * lineHeight
            let nextHeight = CGFloat(nextCount) * lineHeight
            let previousSpace = previousCount > 0 ? previousHeight + gap : 0
            let nextSpace = nextCount > 0 ? nextHeight + gap : 0
            textTop = min(max(textTop, subtitleTop + previousSpace), subtitleBottom - textHeight - nextSpace)
            if previousCount > 0 {
                previous.draw(with: CGRect(x: inset, y: textTop - previousSpace, width: textWidth, height: previousHeight),
                              options: options.union(.truncatesLastVisibleLine), attributes: neighborAttributes, context: nil)
            }
            if nextCount > 0 {
                next.draw(with: CGRect(x: inset, y: textTop + textHeight + gap, width: textWidth, height: nextHeight),
                          options: options.union(.truncatesLastVisibleLine), attributes: neighborAttributes, context: nil)
            }
        }
        (layout.text as NSString).draw(with: CGRect(x: inset, y: textTop, width: area.width, height: textHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMTime(seconds: position, preferredTimescale: 600), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
            let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing { _ = player?.resume() } else { player?.pause() }
        update()
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        guard let player, player.duration > 0 else { return .invalid }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: player.duration, preferredTimescale: 600))
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { player?.isPlaying != true }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {
        update(forceFrame: true)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion: @escaping () -> Void) {
        if let player { player.seek(to: player.currentTime + interval.seconds) }
        update()
        completion()
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        starting = false
        active = true
        requestedAt = nil
        update(forceFrame: true)
        if !requested { controller.stopPictureInPicture() }
    }
    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        requested = false
        requestedAt = nil
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        guard controller === pip else { return }
        resetPictureInPicture(stopSession: false)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard controller === pip else { return }
        starting = false
        failToStart("系统拒绝启动画中画。\(Self.errorDetails(error))")
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        restore?()
        completion(true)
    }
}
