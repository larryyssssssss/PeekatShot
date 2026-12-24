import Foundation
import AppKit
import ScreenCaptureKit
import AVFoundation
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import SnapPinCore

/// 选区录屏控制器（P1 流式直写架构）：
/// - ScreenCaptureKit SCStream 直接将每帧 CVPixelBuffer 流式写入临时 .mp4 文件，录制内存恒定 < 80 MB
/// - MP4 与 GIF 先在目标卷完成写入，失败时保留临时原片。
@MainActor
final class RegionRecorderController {
    static let shared = RegionRecorderController()

    private var borderWindow: NSPanel?
    private var controlWindow: NSPanel?
    private var stream: SCStream?
    private var streamWriter: StreamingMP4Writer?
    private var timer: Timer?

    private var isPaused: Bool = false
    private var isExporting: Bool = false
    private var elapsedSeconds: Int = 0
    private var tempMP4URL: URL?

    private var timeLabel: NSTextField?
    private var pauseButton: NSButton?

    private init() {}

    var isRecording: Bool { stream != nil }

    func beginRecording(displayCapture: DisplayCapture, localRect: CGRect) {
        guard !isRecording else { return }
        cleanup(removeTempFile: true)

        let globalFrame = CoordinateConverter.viewLocalToAppKitGlobal(
            localRect: localRect,
            screenAppKitFrame: displayCapture.screenFrame
        )
        showDimOverlayWindow(screenFrame: displayCapture.screenFrame, localRect: localRect)
        showControlBar(beside: globalFrame, screenFrame: displayCapture.screenFrame)
        guard let recordingControls = controlWindow else { return }

        isPaused = false
        isExporting = false
        elapsedSeconds = 0

        let excludedWindowNumbers = Set([borderWindow?.windowNumber, controlWindow?.windowNumber].compactMap { $0 })
        let displayID = displayCapture.displayID
        let scale = displayCapture.scaleFactor

        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard self.controlWindow === recordingControls else { return }
                guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                    self.cleanup(removeTempFile: true)
                    ToastHUD.shared.show(L10n.t("Could not find the display to record", zh: "未找到对应显示器，无法录屏"), symbol: "exclamationmark.triangle.fill", accent: .systemOrange)
                    return
                }
                let excluded = content.windows.filter { excludedWindowNumbers.contains(Int($0.windowID)) }
                let filter = SCContentFilter(display: scDisplay, excludingWindows: excluded)

                let rawW = Int((localRect.width * scale).rounded())
                let rawH = Int((localRect.height * scale).rounded())
                let maxEdge = 1440
                let ratio = (max(rawW, rawH) > maxEdge) ? (Double(maxEdge) / Double(max(rawW, rawH))) : 1.0
                let evenW = max((Int(Double(rawW) * ratio) / 2) * 2, 16)
                let evenH = max((Int(Double(rawH) * ratio) / 2) * 2, 16)

                let config = SCStreamConfiguration()
                config.sourceRect = localRect
                config.width = evenW
                config.height = evenH
                config.minimumFrameInterval = CMTime(value: 1, timescale: 20) // 20 fps 流式硬件编码
                config.showsCursor = true
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.queueDepth = 4

                let tmpURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SnapPin_Stream_\(UUID().uuidString).mp4")
                let writer = try StreamingMP4Writer(outputURL: tmpURL, width: evenW, height: evenH)

                let scStream = SCStream(filter: filter, configuration: config, delegate: nil)
                let queue = DispatchQueue(label: "com.snappin.recorder.stream", qos: .userInitiated)
                try scStream.addStreamOutput(writer, type: .screen, sampleHandlerQueue: queue)
                try await scStream.startCapture()

                guard self.controlWindow === recordingControls else {
                    try? await scStream.stopCapture()
                    await writer.cancel()
                    try? FileManager.default.removeItem(at: tmpURL)
                    return
                }
                self.tempMP4URL = tmpURL
                self.streamWriter = writer
                self.stream = scStream
                self.startTimer()
                SoundFeedback.play(.pin)
            } catch {
                guard self.controlWindow === recordingControls else { return }
                self.cleanup(removeTempFile: true)
                SoundFeedback.play(.error)
                ToastHUD.shared.show(L10n.t("Could not start recording. \(error.localizedDescription)", zh: "启动录屏失败：\(error.localizedDescription)"), symbol: "exclamationmark.triangle.fill", accent: .systemRed, duration: 2.5)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPaused else { return }
                self.elapsedSeconds += 1
                self.updateTimeLabel()
            }
        }
    }

    private func updateTimeLabel() {
        let m = elapsedSeconds / 60
        let s = elapsedSeconds % 60
        let dot = isPaused ? "⏸" : "●"
        timeLabel?.stringValue = String(format: "%@ %02d:%02d", dot, m, s)
    }

    private func showDimOverlayWindow(screenFrame: CGRect, localRect: CGRect) {
        let panel = NSPanel(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating + 1
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = RecordDimMaskView(
            frame: NSRect(origin: .zero, size: screenFrame.size),
            selectionRect: localRect
        )
        panel.orderFrontRegardless()
        borderWindow = panel
    }

    private func showControlBar(beside rect: CGRect, screenFrame: CGRect) {
        let barW: CGFloat = 376
        let barH: CGFloat = 48

        var x = rect.midX - barW / 2
        x = min(max(x, screenFrame.minX + 12), screenFrame.maxX - barW - 12)
        var y = rect.minY - barH - 12
        if y < screenFrame.minY + 12 {
            y = rect.maxY + 12
        }
        y = min(max(y, screenFrame.minY + 12), screenFrame.maxY - barH - 12)

        let panel = EscapePanel(
            contentRect: NSRect(x: x, y: y, width: barW, height: barH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating + 2
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: barW, height: barH))
        root.material = .hudWindow
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        root.layer?.cornerRadius = 12
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.55).cgColor
        root.appearance = NSAppearance(named: .darkAqua)

        let label = NSTextField(labelWithString: "● 00:00")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .systemRed
        self.timeLabel = label

        let pauseBtn = NSButton(title: L10n.t("Pause", zh: "暂停"), target: self, action: #selector(togglePause))
        pauseBtn.bezelStyle = .rounded
        self.pauseButton = pauseBtn

        let gifBtn = NSButton(title: L10n.t("Export GIF", zh: "导出 GIF"), target: self, action: #selector(exportAsGIF))
        gifBtn.bezelStyle = .rounded

        let mp4Btn = NSButton(title: L10n.t("Export MP4", zh: "导出 MP4"), target: self, action: #selector(exportAsMP4))
        mp4Btn.bezelStyle = .rounded

        let cancelBtn = NSButton(title: L10n.t("Cancel", zh: "取消"), target: self, action: #selector(cancelRecording))
        cancelBtn.bezelStyle = .rounded

        let stack = NSStackView(views: [label, pauseBtn, gifBtn, mp4Btn, cancelBtn])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        panel.contentView = root
        panel.onEscape = { [weak self] in self?.cancelRecording() }
        panel.makeKeyAndOrderFront(nil)
        controlWindow = panel
    }

    @objc private func togglePause() {
        isPaused.toggle()
        streamWriter?.setPaused(isPaused)
        pauseButton?.title = isPaused ? L10n.t("Resume", zh: "继续") : L10n.t("Pause", zh: "暂停")
        updateTimeLabel()
    }

    @objc private func cancelRecording() {
        let activeStream = stream
        let activeWriter = streamWriter
        cleanup(removeTempFile: true)
        Task {
            try? await activeStream?.stopCapture()
            await activeWriter?.cancel()
        }
        ToastHUD.shared.show(L10n.t("Recording canceled", zh: "已取消区域录屏"), symbol: "xmark.circle", accent: .secondaryLabelColor)
    }

    @objc private func exportAsGIF() {
        finishAndExport(isGIF: true)
    }

    @objc private func exportAsMP4() {
        finishAndExport(isGIF: false)
    }

    private func finishAndExport(isGIF: Bool) {
        guard !isExporting, let tmpURL = tempMP4URL else { return }
        isExporting = true
        let activeStream = stream
        let activeWriter = streamWriter
        cleanup(removeTempFile: false)

        Task {
            try? await activeStream?.stopCapture()
            let wroteFrames = await activeWriter?.finish() ?? 0

            guard wroteFrames > 0, FileManager.default.fileExists(atPath: tmpURL.path) else {
                try? FileManager.default.removeItem(at: tmpURL)
                ToastHUD.shared.show(L10n.t("The recording was too short to generate a file", zh: "录制时长过短，未生成文件"), symbol: "exclamationmark.triangle.fill", accent: .systemOrange)
                return
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let ext = isGIF ? "gif" : "mp4"
            let defaultName = "PeekatShot_Record_\(formatter.string(from: Date())).\(ext)"

            let panel = NSSavePanel()
            panel.title = isGIF ? L10n.t("Export GIF", zh: "导出高清 GIF 动图") : L10n.t("Export MP4", zh: "导出高清 MP4 视频")
            panel.nameFieldStringValue = defaultName
            panel.directoryURL = URL(fileURLWithPath: AppSettings.shared.defaultSaveDirectory)
            panel.canCreateDirectories = true
            panel.allowedContentTypes = isGIF ? [.gif] : [.mpeg4Movie]

            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let outURL = panel.url else {
                try? FileManager.default.removeItem(at: tmpURL)
                return
            }

            if isGIF {
                ToastHUD.shared.show(L10n.t("Encoding GIF…", zh: "正在从视频流编码高清 GIF..."), symbol: "film", accent: .systemBlue, duration: 2.0)
            }
            do {
                try await Self.exportRecording(source: tmpURL, destination: outURL, isGIF: isGIF)
                Self.notifyExportSuccess(url: outURL)
            } catch {
                SoundFeedback.play(.error)
                ToastHUD.shared.show(L10n.t("Export failed. The original recording opened in Finder.", zh: "导出失败，已在 Finder 中显示临时原片，请另存"), symbol: "exclamationmark.triangle.fill", accent: .systemRed, duration: 5)
                NSWorkspace.shared.activateFileViewerSelecting([tmpURL])
            }
        }
    }

    nonisolated static func exportRecording(source: URL, destination: URL, isGIF: Bool) async throws {
        guard source.standardizedFileURL != destination.standardizedFileURL else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let fm = FileManager.default
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".SnapPin-\(UUID().uuidString).\(isGIF ? "gif" : "mp4")")
        defer { try? fm.removeItem(at: staged) }
        if isGIF {
            guard await convertMP4ToGIF(mp4URL: source, gifURL: staged, targetFPS: 12) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else {
            try fm.copyItem(at: source, to: staged)
        }
        try Task.checkCancellation()
        // 同目录 rename 原子替换，失败时保留原目标和源视频。
        guard rename(staged.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try? fm.removeItem(at: source)
    }

    nonisolated static func gifTiming(seconds: Double, fps: Int) -> (count: Int, delay: Double) {
        let count = Int(min(max((seconds * Double(fps)).rounded(), 1), 600))
        return (count, seconds / Double(count))
    }

    private static func notifyExportSuccess(url: URL) {
        SoundFeedback.play(.save)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        ToastHUD.shared.show(L10n.t("Exported and copied \(url.lastPathComponent)", zh: "已导出 \(url.lastPathComponent)（文件已复制）"), symbol: "checkmark.circle.fill", accent: .systemGreen, duration: 2.4)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func cleanup(removeTempFile: Bool) {
        timer?.invalidate()
        timer = nil
        stream = nil
        streamWriter = nil
        isPaused = false
        isExporting = false
        if removeTempFile, let tmp = tempMP4URL {
            try? FileManager.default.removeItem(at: tmp)
        }
        tempMP4URL = nil
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        controlWindow?.orderOut(nil)
        controlWindow?.close()
        controlWindow = nil
    }

    nonisolated private static func convertMP4ToGIF(mp4URL: URL, gifURL: URL, targetFPS: Int) async -> Bool {
        let asset = AVURLAsset(url: mp4URL)
        guard let duration = try? await asset.load(.duration) else { return false }
        let totalSeconds = CMTimeGetSeconds(duration)
        guard totalSeconds.isFinite, totalSeconds > 0.05 else { return false }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        generator.maximumSize = CGSize(width: 900, height: 900)

        let (totalFrames, delay) = gifTiming(seconds: totalSeconds, fps: targetFPS)
        guard let dest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, totalFrames, nil) else {
            return false
        }
        let fileProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        var written = 0
        for i in 0..<totalFrames {
            guard !Task.isCancelled else { return false }
            let t = CMTime(seconds: Double(i) * delay, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: t, actualTime: nil) {
                CGImageDestinationAddImage(dest, cg, frameProps as CFDictionary)
                written += 1
            }
        }
        guard written > 0 else { return false }
        return CGImageDestinationFinalize(dest)
    }
}

/// 线程安全流式 MP4 写入器（直接将 SCStream 吐出的 CVPixelBuffer 写入磁盘，内存极低）
private final class StreamingMP4Writer: NSObject, SCStreamOutput, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let lock = NSLock()

    private var hasStartedSession = false
    private var startPTS: CMTime = .invalid
    private var paused = false
    private var finished = false
    private var frameCount = 0

    init(outputURL: URL, width: Int, height: Int) throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(width * height * 6, 2_200_000)
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()

        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        super.init()
    }

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }

        lock.lock()
        defer { lock.unlock() }
        guard !paused, !finished, writer.status == .writing, input.isReadyForMoreMediaData else { return }

        if !hasStartedSession {
            writer.startSession(atSourceTime: .zero)
            startPTS = pts
            hasStartedSession = true
        }
        let relPTS = CMTimeSubtract(pts, startPTS)
        if relPTS >= .zero, adaptor.append(pixelBuffer, withPresentationTime: relPTS) {
            frameCount += 1
        }
    }

    func finish() async -> Int {
        let count: Int = {
            lock.lock()
            defer { lock.unlock() }
            if finished { return frameCount }
            finished = true
            input.markAsFinished()
            return frameCount
        }()
        if count > 0 && writer.status == .writing {
            await writer.finishWriting()
        } else {
            writer.cancelWriting()
        }
        return count
    }

    private func markCancelled() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func cancel() async {
        markCancelled()
        writer.cancelWriting()
    }
}

private final class RecordDimMaskView: NSView {
    override var isFlipped: Bool { true }
    private let selectionRect: CGRect

    init(frame: NSRect, selectionRect: CGRect) {
        self.selectionRect = selectionRect
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 全屏暗色遮罩 + 亮色镂空录制区（已被 SCContentFilter 排除，不会进入成品视频）
        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        dimPath.addRect(selectionRect)
        ctx.addPath(dimPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineDash(phase: 0, lengths: [8, 5])
        ctx.stroke(selectionRect)
        ctx.restoreGState()
    }
}
